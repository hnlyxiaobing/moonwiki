// Artifact materialization for `mw generate` / `mw index rebuild` (task-10).
//
// The frozen `app:usecases` contract returns page bodies + report DTOs and does
// no I/O by design, so the entry layer owns the filesystem writes. This module
// only *presents* what the pipeline produced:
//   * one Markdown file per accepted page (plan order, deterministic names);
//   * `SUMMARY.md` navigation over the accepted pages in plan order;
//   * `wiki.md` single-file output (`--single-file`) with a table of contents,
//     every accepted page body and therefore every citation + Mermaid fence;
//   * `report.json` exactly as `core:reporting` serialized it;
//   * `.moonwiki/index/chunks.jsonl` + `manifest.json` from the BM25 export.
//
// No business rule lives here: ordering comes from the plan (never from DAG
// completion order), page identity comes from the generated page, and the
// report blob is written verbatim. All writes go through the injectable
// `FileSystem` seam so the e2e tests stay offline and deterministic.

///|
/// One accepted page in navigation order.
struct NavEntry {
  title : String
  file : String
  markdown : String
}

///|
/// Map an entry-layer fs error to the internal exit code (8): a failed artifact
/// write means the run could not publish its output, which is not a user
/// argument problem.
fn artifact_io_error(e : FsError) -> CliOutcome {
  match e {
    NotFound => Internal("artifact path not found")
    IoError => Internal("artifact io error")
    InvalidPath => Internal("invalid artifact path")
  }
}

///|
fn[FS : FileSystem] write_artifact(
  fs : FS,
  path : String,
  content : String,
) -> Result[Unit, CliOutcome] {
  match fs.write_file(path, content) {
    Ok(_) => Ok(())
    Err(e) => Err(artifact_io_error(e))
  }
}

///|
fn[FS : FileSystem] ensure_artifact_dir(
  fs : FS,
  path : String,
) -> Result[Unit, CliOutcome] {
  match fs.mkdir_p(path) {
    Ok(_) => Ok(())
    Err(e) => Err(artifact_io_error(e))
  }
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
/// The repository root becomes `overview`; path separators, dots and other
/// non-alphanumeric characters collapse into single dashes. The name is stable
/// for the same plan and contains no path separators, so a page file can never
/// escape the output directory.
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
/// Collect the accepted pages in plan order, writing one file each.
///
/// `--force` is accepted for forward compatibility; generation always writes
/// its own output directory, and manual-edit preservation only applies to
/// `update` (out of scope for this batch).
fn[FS : FileSystem] write_pages(
  fs : FS,
  out_dir : String,
  report : @session.GenerateReport,
) -> Result[Array[NavEntry], CliOutcome] {
  let entries : Array[NavEntry] = []
  let order = @session.plan_page_ids(report)
  for page_id in order {
    let mut found = false
    for page in report.pages {
      if !found && page.success && page.package_root == page_id {
        found = true
        let file = page_ordinal(entries.length()) +
          "-" +
          page_slug(page_id) +
          ".md"
        let path = out_dir + "/" + file
        match write_artifact(fs, path, page.markdown) {
          Ok(_) => ()
          Err(c) => return Err(c)
        }
        entries.push(NavEntry::{
          title: page_title(page.markdown, page_id),
          file,
          markdown: page.markdown,
        })
      }
    }
  }
  Ok(entries)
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
/// Write the generate artifacts into `out_dir`.
///
/// `report.json` is the exact `core:reporting` blob; a dry run has no report
/// and writes nothing (the caller skips this function for dry runs anyway).
fn[FS : FileSystem] write_generate_artifacts(
  fs : FS,
  out_dir : String,
  single_file : Bool,
  report : @session.GenerateReport,
) -> Result[Unit, CliOutcome] {
  match ensure_artifact_dir(fs, out_dir) {
    Ok(_) => ()
    Err(c) => return Err(c)
  }
  let entries = match write_pages(fs, out_dir, report) {
    Ok(e) => e
    Err(c) => return Err(c)
  }
  match write_artifact(fs, out_dir + "/SUMMARY.md", render_summary(entries)) {
    Ok(_) => ()
    Err(c) => return Err(c)
  }
  if single_file {
    match
      write_artifact(fs, out_dir + "/wiki.md", render_single_file(entries)) {
      Ok(_) => ()
      Err(c) => return Err(c)
    }
  }
  match @session.report_json(report) {
    Some(json) =>
      match write_artifact(fs, out_dir + "/report.json", json) {
        Ok(_) => ()
        Err(c) => return Err(c)
      }
    None => ()
  }
  Ok(())
}

///|
/// Write the BM25 index artifacts (`chunks.jsonl` + `manifest.json`).
fn[FS : FileSystem] write_index_artifacts(
  fs : FS,
  index_dir : String,
  exported : @session.IndexExport,
) -> Result[Unit, CliOutcome] {
  match ensure_artifact_dir(fs, index_dir) {
    Ok(_) => ()
    Err(c) => return Err(c)
  }
  match write_artifact(fs, index_dir + "/chunks.jsonl", exported.chunks_jsonl) {
    Ok(_) => ()
    Err(c) => return Err(c)
  }
  match
    write_artifact(fs, index_dir + "/manifest.json", exported.manifest_json) {
    Ok(_) => ()
    Err(c) => return Err(c)
  }
  Ok(())
}
