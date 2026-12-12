// Artifact materialization for `mw generate` / `mw index rebuild` (task-10,
// routed through the durable publish transaction by task-14).
//
// The frozen `app:usecases` contract returns page bodies + report DTOs and does
// no I/O by design, so the entry layer owns the artifact contents. This module
// only *builds* what the pipeline produced -- it performs no I/O itself:
//   * one Markdown file per accepted page (plan order, deterministic names);
//   * `SUMMARY.md` navigation over the accepted pages in plan order;
//   * `wiki.md` single-file output (`--single-file`) with a table of contents,
//     every accepted page body and therefore every citation + Mermaid fence;
//   * `report.json` exactly as `core:reporting` serialized it;
//   * `.moonwiki/state.json` -- the schema-v1 workspace state (task-2), the
//     terminal marker of a generation publish (architecture section 7.1): every
//     page/navigation/report/index artifact is applied before it, so a reader
//     never sees a state that acknowledges files which are not there yet;
//   * `.moonwiki/index/chunks.jsonl` + `manifest.json` from the BM25 export.
//
// The resulting `@session.PublishArtifact` group is handed to the `FileSystem`
// publish seam: the production implementation publishes it through
// `@session.commit_generation_artifacts` (staging -> prepared -> committed ->
// apply, terminal marker last), the in-memory fake writes it directly. One
// single group is used for the whole run, so the wiki artifacts, the state
// marker and the BM25 index are committed or rolled back together.
//
// No business rule lives here: ordering comes from the plan (never from DAG
// completion order), page identity comes from the generated page, and the
// report blob is written verbatim.

///|
/// Workspace-relative directory holding per-page PageIr sidecars. `mw validate`
/// reads them so reference checks can run against the same IR the page was
/// rendered from (audit P0-1/P0-2). Repository-relative, like `.moonwiki/state.json`.
let workspace_ir_dir : String = ".moonwiki/ir"

///|
/// One accepted page in navigation order.
struct NavEntry {
  title : String
  file : String
  markdown : String
}

///|
/// Extract the first level-1 ATX heading as the page title; fall back to the
/// page id when the model emitted no heading (never invent a title).
fn page_title(markdown : String, page_id : String) -> String {
  for raw in markdown.split("\n") {
    let line = raw.trim()
    if line.has_prefix("# ") {
      let title = line[2:].trim().to_owned()
      if title.length() > 0 {
        return title
      }
    }
  }
  if page_id.length() == 0 {
    "Overview"
  } else {
    page_id
  }
}

///|
/// Deterministic, portable file slug for a plan page id.
///
/// The repository root page id becomes `overview`; path separators, dots and
/// other non-alphanumeric characters collapse into single dashes. The name is
/// stable for the same plan and contains no path separators, so a page file can
/// never escape the output directory.
fn page_slug(page_id : String) -> String {
  if page_id.length() == 0 {
    return "overview"
  }
  let mut out = ""
  let mut pending_dash = false
  for c in page_id {
    let code = c.to_int()
    let is_digit = code >= 48 && code <= 57
    let is_upper = code >= 65 && code <= 90
    let is_lower = code >= 97 && code <= 122
    if is_digit || is_upper || is_lower {
      if pending_dash && out.length() > 0 {
        out = out + "-"
      }
      pending_dash = false
      out = out + c.to_string()
    } else {
      pending_dash = out.length() > 0
    }
  }
  if out.length() == 0 {
    "page"
  } else {
    out
  }
}

///|
/// Zero-pad a page ordinal to two digits (`0` -> `00`).
fn page_ordinal(index : Int32) -> String {
  if index < 10 {
    "0" + index.to_string()
  } else {
    index.to_string()
  }
}

///|
/// Collect the accepted pages in plan order, one artifact per page file.
///
/// `--force` is accepted for forward compatibility; generation always writes
/// its own output directory, and manual-edit preservation only applies to
/// `update` (out of scope for this batch).
fn artifact_pages(
  out_dir : String,
  report : @session.GenerateReport,
) -> (Array[@session.PublishArtifact], Array[NavEntry]) {
  let artifacts : Array[@session.PublishArtifact] = []
  let entries : Array[NavEntry] = []
  let order = @session.plan_page_ids(report)
  for page_id in order {
    let mut found = false
    for page in report.pages {
      if !found && page.success && page.package_root == page_id {
        found = true
        let base = page_ordinal(entries.length()) + "-" + page_slug(page_id)
        let file = base + ".md"
        let path = out_dir + "/" + file
        artifacts.push(@session.PublishArtifact::{
          relative: path,
          content: page.markdown,
        })
        // Audit P0-1/P0-2: persist the strict PageIr next to the page so
        // `mw validate` can re-run reference checks without the model.
        match page.ir_json {
          Some(ir_json) =>
            artifacts.push(@session.PublishArtifact::{
              relative: workspace_ir_dir + "/" + base + ".json",
              content: ir_json,
            })
          None => ()
        }
        entries.push(NavEntry::{
          title: page_title(page.markdown, page_id),
          file,
          markdown: page.markdown,
        })
      }
    }
  }
  (artifacts, entries)
}

///|
/// Render `SUMMARY.md`: navigation over the accepted pages in plan order.
fn render_summary(entries : Array[NavEntry]) -> String {
  let mut out = "# Summary\n\n"
  for entry in entries {
    out = out + "- [" + entry.title + "](" + entry.file + ")\n"
  }
  out
}

///|
/// Render the single-file `wiki.md`: table of contents + every accepted page.
///
/// The TOC lists every page title; the full page bodies keep every citation
/// and every Mermaid fence unchanged (product-spec §6.2).
fn render_single_file(entries : Array[NavEntry]) -> String {
  let mut out = "# MoonWiki\n\n"
  out = out + "## Contents\n\n"
  for entry in entries {
    out = out + "- " + entry.title + "\n"
  }
  out = out + "\n"
  for entry in entries {
    out = out + "\n---\n\n" + entry.markdown + "\n"
  }
  out
}

///|
/// Build the generate artifact group for one run.
///
/// `report.json` is the exact `core:reporting` blob (a dry run has no report
/// and writes nothing; the caller skips this function for dry runs anyway).
/// `state_json` is the canonical workspace state the caller built from the same
/// report; it is appended last because it is the publish terminal marker.
fn generate_artifacts(
  out_dir : String,
  single_file : Bool,
  report : @session.GenerateReport,
  state_json : String,
) -> Array[@session.PublishArtifact] {
  let (artifacts, entries) = artifact_pages(out_dir, report)
  artifacts.push(@session.PublishArtifact::{
    relative: out_dir + "/SUMMARY.md",
    content: render_summary(entries),
  })
  if single_file {
    artifacts.push(@session.PublishArtifact::{
      relative: out_dir + "/wiki.md",
      content: render_single_file(entries),
    })
  }
  match @session.report_json(report) {
    Some(json) =>
      artifacts.push(@session.PublishArtifact::{
        relative: out_dir + "/report.json",
        content: json,
      })
    None => ()
  }
  // The schema-v1 workspace state is the terminal marker (architecture section
  // 7.1): the durable transaction applies it after every other artifact.
  artifacts.push(@session.PublishArtifact::{
    relative: @session.workspace_state_relative,
    content: state_json,
  })
  artifacts
}

///|
/// The terminal marker of a generate publish: `.moonwiki/state.json`
/// (architecture section 7.1).
///
/// The state is the run's durable record and acknowledges every page,
/// navigation, report and index artifact; the publish transaction always applies
/// it last. `report.json` and the index `manifest.json` are still produced as
/// ordinary artifacts.
fn generate_publish_marker() -> String {
  @session.workspace_state_relative
}

///|
/// Build the BM25 index artifact group (`chunks.jsonl` + `manifest.json`).
fn index_artifacts(
  index_dir : String,
  exported : @session.IndexExport,
) -> Array[@session.PublishArtifact] {
  [
    @session.PublishArtifact::{
      relative: index_dir + "/chunks.jsonl",
      content: exported.chunks_jsonl,
    },
    @session.PublishArtifact::{
      relative: index_dir + "/manifest.json",
      content: exported.manifest_json,
    },
  ]
}

///|
/// The terminal marker of an index publish: `manifest.json` is the index commit
/// marker (architecture §7.2), so it is applied after `chunks.jsonl`.
fn index_publish_marker(index_dir : String) -> String {
  index_dir + "/manifest.json"
}

// ---------------------------------------------------------------------------
// Incremental update artifacts (task-5)
// ---------------------------------------------------------------------------

///|
/// Build the page + navigation artifact group of one incremental update.
///
/// Pages follow the report's plan order (`report.included`): a regenerated page
/// carries its new body, a preserved (or manual-edit-preserved) page reuses the
/// body already published on disk. A page with no body (failed regeneration and
/// no previous artifact) is not published and stays out of the navigation, so
/// `SUMMARY.md` never links a missing page (architecture section 6.1, partial
/// publication). `report.json`, the BM25 index and the schema-v1 state are
/// appended by the caller (the state is the terminal marker, applied last).
fn update_artifacts(
  out_dir : String,
  report : @session.IncrementalUpdateReport,
  preserved_markdown : Array[(String, String)],
) -> Array[@session.PublishArtifact] {
  let artifacts : Array[@session.PublishArtifact] = []
  let entries : Array[NavEntry] = []
  for page_id in report.included {
    let mut body : String? = None
    for page in report.regenerated {
      if page.success && page.page_id == page_id {
        body = Some(page.markdown)
      }
    }
    // Track the regenerated page IR (if any) so the sidecar can be written;
    // a preserved page was not regenerated, so it carries no fresh IR.
    let mut page_ir : String? = None
    for page in report.regenerated {
      if page.success && page.page_id == page_id {
        page_ir = page.ir_json
      }
    }
    if body == None {
      for (id, markdown) in preserved_markdown {
        if id == page_id {
          body = Some(markdown)
        }
      }
    }
    match body {
      None => ()
      Some(markdown) => {
        let base = page_ordinal(entries.length()) + "-" + page_slug(page_id)
        let file = base + ".md"
        artifacts.push(@session.PublishArtifact::{
          relative: out_dir + "/" + file,
          content: markdown,
        })
        // Audit P0-1/P0-2: persist the regenerated PageIr as a sidecar.
        match page_ir {
          Some(ir_json) =>
            artifacts.push(@session.PublishArtifact::{
              relative: workspace_ir_dir + "/" + base + ".json",
              content: ir_json,
            })
          None => ()
        }
        entries.push(NavEntry::{
          title: page_title(markdown, page_id),
          file,
          markdown,
        })
      }
    }
  }
  artifacts.push(@session.PublishArtifact::{
    relative: out_dir + "/SUMMARY.md",
    content: render_summary(entries),
  })
  artifacts
}
