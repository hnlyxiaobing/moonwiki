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
priv struct NavEntry {
  title : String
  file : String
  markdown : String
  tree_id : String
  parent_id : String?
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
/// Stable path segments of a plan tree id (`modules/packages/a` ->
/// `["modules", "packages", "a"]`). Every segment is slug-sanitized so a plan
/// value can never escape the output directory.
fn tree_segments(tree_id : String) -> Array[String] {
  let segments : Array[String] = []
  for raw in tree_id.split("/") {
    let trimmed = raw.trim()
    if trimmed.length() > 0 {
      segments.push(page_slug(trimmed.to_owned()))
    }
  }
  if segments.length() == 0 {
    segments.push("overview")
  }
  segments
}

///|
/// Nested output path (relative to `out_dir`) for a tree page:
/// `<tree_id>/<leaf>.md` (`overview/overview.md`,
/// `modules/packages/a/a.md`).
fn tree_page_file(tree_id : String) -> String {
  let segments = tree_segments(tree_id)
  let mut dir = ""
  for i, segment in segments {
    if i > 0 {
      dir = dir + "/"
    }
    dir = dir + segment
  }
  let leaf = segments[segments.length() - 1]
  dir + "/" + leaf + ".md"
}

///|
/// PageIr sidecar path (repository-relative) mirroring the nested tree path.
fn tree_page_ir_file(tree_id : String) -> String {
  let rel = tree_page_file(tree_id)
  let base = rel[0:rel.length() - 3].to_owned()
  workspace_ir_dir + "/" + base + ".json"
}

///|
/// Marker identifying generated same-name directory index pages (L1-4).
let directory_index_marker : String = "<!-- moonwiki:directory-index -->"

///|
/// Whether Markdown content is a generated directory index page.
pub fn is_directory_index_content(content : String) -> Bool {
  content.has_prefix(directory_index_marker)
}

///|
/// Directory portion of a relative file path (`a/b/c.md` -> `a/b`).
fn artifact_dir_of(file : String) -> String {
  let mut last = -1
  let mut i = 0
  while i < file.length() {
    if file.at(i) == '/' {
      last = i
    }
    i = i + 1
  }
  if last <= 0 {
    ""
  } else {
    file[0:last].to_owned()
  }
}

///|
fn artifact_parent_dir(dir : String) -> String {
  artifact_dir_of(dir)
}

///|
fn artifact_relative_path(from_dir : String, target : String) -> String {
  if from_dir.length() == 0 {
    return target
  }
  let prefix = from_dir + "/"
  if target.has_prefix(prefix) {
    target[prefix.length():target.length()].to_owned()
  } else {
    target
  }
}

///|
/// Render a deterministic same-name directory index page listing the child
/// directories (and their index/page files) directly under one output folder.
fn render_directory_index(
  dir : String,
  children : Array[(String, String)],
) -> String {
  let mut leaf = dir
  let mut slash = -1
  let mut i = 0
  while i < dir.length() {
    if dir.at(i) == '/' {
      slash = i
    }
    i = i + 1
  }
  if slash >= 0 {
    leaf = dir[slash + 1:dir.length()].to_owned()
  }
  let mut out = directory_index_marker +
    "\n\n# " +
    leaf +
    "\n\n" +
    "Pages in this directory:\n\n"
  for pair in children {
    out = out + "- [" + pair.0 + "](" + pair.1 + ")\n"
  }
  out
}

///|
/// Build same-name index pages for intermediate output directories that have
/// no page of their own (`modules/modules.md`, `modules/packages/packages.md`).
/// Directories already occupied by a page file are not duplicated.
fn directory_index_artifacts(
  out_dir : String,
  entries : Array[NavEntry],
) -> Array[@session.PublishArtifact] {
  // Known directories: actual page directories first (plan order), then
  // intermediate prefixes sorted by path.
  let dir_paths : Array[String] = []
  let dir_files : Array[String] = []
  let dir_titles : Array[String] = []
  let dir_is_page : Array[Bool] = []
  let find_dir = fn(path : String) -> Int32 {
    let mut i = 0
    while i < dir_paths.length() {
      if dir_paths[i] == path {
        return i
      }
      i = i + 1
    }
    -1
  }
  for entry in entries {
    let dir = artifact_dir_of(entry.file)
    if dir.length() == 0 {
      continue
    }
    if find_dir(dir) < 0 {
      dir_paths.push(dir)
      dir_files.push(entry.file)
      dir_titles.push(entry.title)
      dir_is_page.push(true)
    }
  }
  for entry in entries {
    let dir = artifact_dir_of(entry.file)
    if dir.length() == 0 {
      continue
    }
    let segments = dir.split("/")
    let mut prefix = ""
    let mut idx = 0
    for segment in segments {
      if idx > 0 {
        prefix = prefix + "/"
      }
      prefix = prefix + segment.to_owned()
      if find_dir(prefix) < 0 {
        let leaf = prefix[prefix.length() - segment.length():prefix.length()].to_owned()
        let index_file = prefix + "/" + page_slug(leaf) + ".md"
        dir_paths.push(prefix)
        dir_files.push(index_file)
        dir_titles.push(leaf)
        dir_is_page.push(false)
      }
      idx = idx + 1
    }
  }
  let artifacts : Array[@session.PublishArtifact] = []
  // Deterministic path order for intermediate index artifacts.
  let order : Array[Int32] = []
  let mut j = 0
  while j < dir_paths.length() {
    if !dir_is_page[j] {
      order.push(j)
    }
    j = j + 1
  }
  order.sort_by(fn(a : Int32, b : Int32) -> Int32 {
    let sa = dir_paths[a]
    let sb = dir_paths[b]
    if sa < sb {
      -1
    } else if sa > sb {
      1
    } else {
      0
    }
  })
  for idx in order {
    let dir = dir_paths[idx]
    let children : Array[(String, String)] = []
    let mut c = 0
    while c < dir_paths.length() {
      let cand = dir_paths[c]
      if cand != dir && artifact_parent_dir(cand) == dir {
        children.push(
          (dir_titles[c], artifact_relative_path(dir, dir_files[c])),
        )
      }
      c = c + 1
    }
    children.sort_by(fn(a : (String, String), b : (String, String)) -> Int32 {
      if a.1 < b.1 {
        -1
      } else if a.1 > b.1 {
        1
      } else if a.0 < b.0 {
        -1
      } else if a.0 > b.0 {
        1
      } else {
        0
      }
    })
    artifacts.push(@session.PublishArtifact::{
      relative: out_dir + "/" + dir_files[idx],
      content: render_directory_index(dir, children),
    })
  }
  artifacts
}

///|
/// Collect the accepted pages in plan order, one artifact per page file.
///
/// Paths follow the plan document tree (L1-4): `<tree_id>/<leaf>.md`. The
/// canonical page id (schema-v1 state) stays stable and is matched against the
/// generated page; only the on-disk layout is path-style. The PageIr sidecar
/// mirrors the same nesting under `.moonwiki/ir/`.
fn artifact_pages(
  out_dir : String,
  report : @session.GenerateReport,
) -> (Array[@session.PublishArtifact], Array[NavEntry]) {
  let artifacts : Array[@session.PublishArtifact] = []
  let entries : Array[NavEntry] = []
  let tree = @session.generate_plan_tree(report)
  for item in tree {
    if !item.included() {
      continue
    }
    let page_id = item.page_id()
    let tree_id = item.tree_id()
    let mut found = false
    for page in report.pages {
      if !found && page.success && page.page_id == page_id {
        found = true
        let file = tree_page_file(tree_id)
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
              relative: tree_page_ir_file(tree_id),
              content: ir_json,
            })
          None => ()
        }
        entries.push(NavEntry::{
          title: page_title(page.markdown, page_id),
          file,
          markdown: page.markdown,
          tree_id,
          parent_id: item.parent_id(),
        })
      }
    }
  }
  (artifacts, entries)
}

///|
/// Nested output path of a canonical page id in a plan tree, if planned.
fn plan_tree_file_for_page_id(
  tree : Array[@session.PlanTreeEntry],
  page_id : String,
) -> String? {
  for node in tree {
    if node.page_id() == page_id {
      return Some(tree_page_file(node.tree_id()))
    }
  }
  None
}

///|
/// Index of a published navigation entry with the given tree id, if any.
fn nav_index_of(entries : Array[NavEntry], tree_id : String) -> Int32? {
  let mut i = 0
  while i < entries.length() {
    if entries[i].tree_id == tree_id {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
/// Index of the nearest published ancestor of `entry_index`, walking the plan
/// tree when an intermediate page is absent from the accepted set.
fn nav_parent_index(
  entries : Array[NavEntry],
  tree : Array[@session.PlanTreeEntry],
  entry_index : Int32,
) -> Int32? {
  let mut parent = entries[entry_index].parent_id
  let mut hops = 0
  let limit = tree.length() + entries.length() + 2
  while hops < limit {
    match parent {
      None => return None
      Some(parent_tree_id) =>
        match nav_index_of(entries, parent_tree_id) {
          Some(index) =>
            if index == entry_index {
              return None
            } else {
              return Some(index)
            }
          None => {
            let mut next_parent : String? = None
            let mut found = false
            for node in tree {
              if node.tree_id() == parent_tree_id {
                found = true
                next_parent = node.parent_id()
                break
              }
            }
            if !found {
              return None
            }
            parent = next_parent
          }
        }
    }
    hops = hops + 1
  }
  None
}

///|
fn collect_summary_lines(
  entries : Array[NavEntry],
  tree : Array[@session.PlanTreeEntry],
  parent : Int32?,
  depth : Int32,
  lines : Array[String],
  visited : Array[Bool],
) -> Unit {
  let mut i = 0
  while i < entries.length() {
    if !visited[i] {
      let actual = nav_parent_index(entries, tree, i)
      let matches = match (parent, actual) {
        (None, None) => true
        (Some(a), Some(b)) => a == b
        _ => false
      }
      if matches {
        visited[i] = true
        let mut indent = ""
        let mut d = 0
        while d < depth {
          indent = indent + "  "
          d = d + 1
        }
        lines.push(
          indent + "- [" + entries[i].title + "](" + entries[i].file + ")",
        )
        collect_summary_lines(entries, tree, Some(i), depth + 1, lines, visited)
      }
    }
    i = i + 1
  }
}

///|
/// Render `SUMMARY.md`: nested navigation reflecting the document tree
/// (L1-4/L2-7), over accepted pages only and in plan order. Pages whose
/// parent was not published attach to the nearest published ancestor (or the
/// root), so every accepted page stays reachable.
fn render_summary(
  entries : Array[NavEntry],
  tree : Array[@session.PlanTreeEntry],
) -> String {
  let lines : Array[String] = []
  let visited : Array[Bool] = []
  let mut i = 0
  while i < entries.length() {
    visited.push(false)
    i = i + 1
  }
  collect_summary_lines(entries, tree, None, 0, lines, visited)
  let mut out = "# Summary\n\n"
  for line in lines {
    out = out + line + "\n"
  }
  out
}

///|
/// Render the single-file `wiki.md`: table of contents + every accepted page.
///
/// The TOC lists every page title in plan order; the full page bodies keep
/// every citation and every Mermaid fence unchanged (product-spec §6.2).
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
  legacy_layout_detected : Bool,
) -> Array[@session.PublishArtifact] {
  let (artifacts, entries) = artifact_pages(out_dir, report)
  let tree = @session.generate_plan_tree(report)
  for artifact in directory_index_artifacts(out_dir, entries) {
    artifacts.push(artifact)
  }
  artifacts.push(@session.PublishArtifact::{
    relative: out_dir + "/SUMMARY.md",
    content: render_summary(entries, tree),
  })
  if single_file {
    artifacts.push(@session.PublishArtifact::{
      relative: out_dir + "/wiki.md",
      content: render_single_file(entries),
    })
  }
  match
    @session.report_json_with_legacy_layout(report, legacy_layout_detected) {
    Some(json) =>
      artifacts.push(@session.PublishArtifact::{
        relative: out_dir + "/report.json",
        content: json,
      })
    None => ()
  }
  // ADR-023: persist the accepted/reused editorial plan when present. The
  // schema-v1 state remains the terminal marker and is always applied last.
  match @session.generate_editorial_plan_json(report) {
    Some(content) =>
      artifacts.push(@session.PublishArtifact::{
        relative: ".moonwiki/plan.json",
        content,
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
/// Build the BM25 index artifact group (`chunks.jsonl`, the prebuilt
/// `bm25/*` store files from ADR-020 and the terminal `manifest.json`).
///
/// Every caller (`generate`, `update`, `index rebuild`) appends this group to
/// its publish transaction, so the public chunk records, the prebuilt store and
/// the manifest marker are committed or rolled back together.
fn index_artifacts(
  index_dir : String,
  exported : @session.IndexExport,
) -> Array[@session.PublishArtifact] {
  let artifacts : Array[@session.PublishArtifact] = [
    @session.PublishArtifact::{
      relative: index_dir + "/chunks.jsonl",
      content: exported.chunks_jsonl,
    },
  ]
  for pair in exported.bm25_files {
    let (relative, content) = pair
    artifacts.push(@session.PublishArtifact::{
      relative: index_dir + "/" + relative,
      content,
    })
  }
  artifacts.push(@session.PublishArtifact::{
    relative: index_dir + "/manifest.json",
    content: exported.manifest_json,
  })
  artifacts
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
  let tree = @session.incremental_plan_tree(report)
  for page_id in report.included {
    let mut tree_id = page_id
    let mut parent_id : String? = None
    for node in tree {
      if node.page_id() == page_id {
        tree_id = node.tree_id()
        parent_id = node.parent_id()
        break
      }
    }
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
        let file = tree_page_file(tree_id)
        artifacts.push(@session.PublishArtifact::{
          relative: out_dir + "/" + file,
          content: markdown,
        })
        // Audit P0-1/P0-2: persist the regenerated PageIr as a sidecar.
        match page_ir {
          Some(ir_json) =>
            artifacts.push(@session.PublishArtifact::{
              relative: tree_page_ir_file(tree_id),
              content: ir_json,
            })
          None => ()
        }
        entries.push(NavEntry::{
          title: page_title(markdown, page_id),
          file,
          markdown,
          tree_id,
          parent_id,
        })
      }
    }
  }
  for artifact in directory_index_artifacts(out_dir, entries) {
    artifacts.push(artifact)
  }
  artifacts.push(@session.PublishArtifact::{
    relative: out_dir + "/SUMMARY.md",
    content: render_summary(entries, tree),
  })
  artifacts
}
