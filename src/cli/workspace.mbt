// Read-only multi-repository workspace commands (ADR-067).
//
// This file is entry-layer orchestration only: it locates/reads the untrusted
// workspace manifest and member artifacts through the injected file system,
// calls the pure aggregation rules re-exported by api:session (core/workspace),
// drives the existing per-member `Session::search`, and formats output.
// Nothing is written to any member artifact and no workspace state file or
// joint wiki is ever produced. Zero model, zero network, deterministic.

///|
fn workspace_normalize_root(root : String) -> String {
  let replaced = root.replace_all(old="\\", new="/")
  let mut r = replaced
  while r.length() > 1 && r.at(r.length() - 1).to_int() == 47 {
    r = r[:r.length() - 1].to_owned()
  }
  if r.length() == 0 {
    "."
  } else {
    r
  }
}

///|
fn workspace_parent_dir(path : String) -> String {
  let norm = path.replace_all(old="\\", new="/")
  let mut last = -1
  let mut i = 0
  while i < norm.length() {
    if norm.at(i).to_int() == 47 {
      last = i
    }
    i = i + 1
  }
  if last < 0 {
    "."
  } else if last == 0 {
    "/"
  } else {
    norm[0:last].to_owned()
  }
}

///|
fn workspace_join(root : String, rel : String) -> String {
  let r = workspace_normalize_root(root)
  if r == "." || r.length() == 0 {
    rel
  } else if rel == "." {
    r
  } else {
    r + "/" + rel
  }
}

///|
/// Join id lists for human-readable summaries.
fn workspace_join_ids(items : Array[String]) -> String {
  if items.length() == 0 {
    return "(none)"
  }
  let mut out = ""
  let mut first = true
  for item in items {
    if !first {
      out = out + ", "
    }
    first = false
    out = out + item
  }
  out
}

///|
fn workspace_print_warnings(warnings : Array[String], io : Stdio) -> Unit {
  for warning in warnings {
    io.err("warning: workspace: " + warning)
  }
}

///|
/// Locate and parse a workspace manifest. `requested` is either a directory
/// containing `.moonwiki-workspace.toml` or a manifest file path; returns
/// `(workspace_root, manifest)`. Errors map to exit 2 at the caller.
fn[FS : FileSystem] workspace_load_manifest(
  fs : FS,
  requested : String,
) -> Result[(String, @session.WorkspaceManifest), String] {
  if requested.length() == 0 {
    return Err("--workspace must not be empty")
  }
  for c in requested {
    let code = c.to_int()
    if code < 32 || code == 127 {
      return Err("workspace path contains control characters")
    }
  }
  if is_remote(requested) {
    return Err(
      "workspace only supports local paths; remote member/workspace URLs are not supported",
    )
  }
  let dir_manifest = requested + "/" + @session.workspace_manifest_file
  if fs.exists(dir_manifest) {
    let text = match fs.read_file(dir_manifest) {
      Ok(t) => t
      Err(_) => return Err("cannot read workspace manifest at " + dir_manifest)
    }
    match @session.parse_workspace_manifest(text) {
      Ok(manifest) => Ok((workspace_normalize_root(requested), manifest))
      Err(e) => Err("invalid workspace manifest: " + e)
    }
  } else {
    match fs.read_file(requested) {
      Ok(text) =>
        match @session.parse_workspace_manifest(text) {
          Ok(manifest) => Ok((workspace_parent_dir(requested), manifest))
          Err(e) => Err("invalid workspace manifest: " + e)
        }
      Err(NotFound) =>
        Err(
          "workspace manifest not found: expected " +
          @session.workspace_manifest_file +
          " in workspace directory '" +
          requested +
          "' or a manifest file path",
        )
      Err(_) =>
        Err(
          "workspace manifest not found or not readable at '" +
          requested +
          "' (expected a directory containing " +
          @session.workspace_manifest_file +
          " or a manifest file path)",
        )
    }
  }
}

///|
/// Load a member's own untrusted `.moonwiki.toml` (same safe narrowing as
/// single-repo read-only commands). Member config warnings are collected with
/// a member-id prefix (never echoed values; the shared parser reports key
/// names only).
fn[FS : FileSystem] workspace_member_config(
  fs : FS,
  member_id : String,
  member_root : String,
  warnings : Array[String],
) -> RepoConfig {
  let cfg = load_project_config_at(fs, member_root + "/" + PROJECT_CONFIG_PATH)
  for warning in cfg.warnings {
    warnings.push("member " + member_id + ": config: " + warning)
  }
  cfg
}

///|
/// Whether a member repository config declares any inventory narrowing
/// (include/exclude, semantic filters or max files/bytes). When true the
/// prebuilt-index fast path (which does not evaluate the inventory policy) is
/// bypassed so the member's narrowing genuinely applies (ADR-067).
fn workspace_config_narrows(cfg : RepoConfig) -> Bool {
  if cfg.include_globs.length() > 0 || cfg.exclude_globs.length() > 0 {
    return true
  }
  if cfg.exclude_tests == Some(true) ||
    cfg.exclude_fixtures == Some(true) ||
    cfg.exclude_archives == Some(true) {
    return true
  }
  cfg.max_files > 0 || cfg.max_size_mib > 0
}

///|
fn workspace_policy_from_config(
  cfg : RepoConfig,
  member_id : String,
  warnings : Array[String],
) -> Result[@spi.InventoryPolicy, String] {
  let (includes, excludes, max_files_raw, max_bytes_raw) = repo_config_inventory_parts(
    cfg,
  )
  let (max_files, max_bytes) = if max_bytes_raw < 0 {
    (DEFAULT_MAX_FILES, 1_073_741_824)
  } else {
    let (clamped_files, clamped_bytes, clamp_warnings) = @session.narrow_inventory_limits(
      max_files_raw,
      max_bytes_raw.to_int64(),
      DEFAULT_MAX_FILES,
      DEFAULT_MAX_BYTES,
    )
    for warning in clamp_warnings {
      warnings.push("member " + member_id + ": config: " + warning)
    }
    let bytes_i32 = if clamped_bytes > 2_147_483_647L {
      2_147_483_647
    } else {
      clamped_bytes.to_int()
    }
    (clamped_files, bytes_i32)
  }
  match build_policy_value(includes, excludes, max_files, max_bytes) {
    Ok(policy) => Ok(policy)
    Err(c) => Err(mcp_outcome_message(c))
  }
}

///|
priv struct WorkspaceSearchExecution {
  hits : Array[@session.WorkspaceSearchHit]
  members : Array[String]
  missing_members : Array[String]
  failed_members : Array[String]
  degraded_members : Array[String]
  warnings : Array[String]
  partial : Bool
}

///|
/// Execute a cross-member search: each member is searched independently via
/// the existing single-repo search path (its own prebuilt index and its own
/// narrowing policy); a missing member directory/index/wiki only warns and
/// marks the result partial. The pure merge/sort/limit rule lives in
/// core/workspace via `@session.merge_workspace_hits`.
fn[G : @spi.GitAccess, M, E, FS : FileSystem] workspace_search_execute(
  fs : FS,
  session : @session.Session[G, M, E],
  ws_root : String,
  manifest : @session.WorkspaceManifest,
  query : String,
  limit : Int32,
) -> WorkspaceSearchExecution {
  let warnings : Array[String] = []
  for warning in manifest.warnings {
    warnings.push(warning)
  }
  let groups : Array[@session.WorkspaceMemberHits] = []
  let members : Array[String] = []
  let missing : Array[String] = []
  let failed : Array[String] = []
  let degraded : Array[String] = []
  let mut partial = false
  for m in manifest.members {
    let member_root = workspace_join(ws_root, m.path)
    if !fs.exists(member_root) {
      missing.push(m.id)
      partial = true
      warnings.push("member " + m.id + ": directory not found at " + m.path)
      continue
    }
    let cfg = workspace_member_config(fs, m.id, member_root, warnings)
    let narrows = workspace_config_narrows(cfg)
    let policy = match workspace_policy_from_config(cfg, m.id, warnings) {
      Ok(p) => p
      Err(msg) => {
        failed.push(m.id)
        partial = true
        warnings.push("member " + m.id + ": " + msg)
        continue
      }
    }
    let prebuilt = if narrows {
      []
    } else {
      read_prebuilt_index_files(fs, member_root + "/" + m.index)
    }
    let mut is_degraded = false
    if !narrows && prebuilt.length() != 3 {
      is_degraded = true
      partial = true
      warnings.push(
        "member " +
        m.id +
        ": prebuilt index missing or incomplete at " +
        workspace_join(m.path, m.index) +
        "; falling back to source",
      )
    }
    if !fs.exists(member_root + "/" + m.out) {
      partial = true
      warnings.push(
        "member " +
        m.id +
        ": wiki output not found at " +
        workspace_join(m.path, m.out),
      )
    }
    let source = match source_of(Some(member_root), "") {
      Ok(s) => s
      Err(c) => {
        failed.push(m.id)
        partial = true
        warnings.push(
          "member " + m.id + ": search failed: " + mcp_outcome_message(c),
        )
        continue
      }
    }
    let opts = @session.SearchOptions::{
      run_id: "moonwiki-workspace-search",
      source,
      inventory_policy: policy,
      query,
      limit,
      prebuilt_index_files: if narrows {
        None
      } else {
        Some(prebuilt)
      },
    }
    match session.search(opts, make_control()) {
      Ok(report) => {
        if report.partial {
          partial = true
        }
        if !narrows && report.index_source == "memory" {
          partial = true
          is_degraded = true
        }
        for warning in report.warnings {
          warnings.push("member " + m.id + ": " + warning)
        }
        if is_degraded {
          degraded.push(m.id)
        }
        let hits : Array[@session.WorkspaceSearchHit] = []
        for h in report.hits {
          hits.push(@session.WorkspaceSearchHit::{
            member_id: m.id,
            id: h.id,
            path: h.path,
            start_line: h.start_line,
            end_line: h.end_line,
            score: h.score,
            heading_path: h.heading_path,
            snippet: h.snippet,
            text: h.text,
            content_hash: h.content_hash,
          })
        }
        groups.push(@session.WorkspaceMemberHits::{ member_id: m.id, hits, })
        members.push(m.id)
      }
      Err(e) => {
        failed.push(m.id)
        partial = true
        warnings.push("member " + m.id + ": search failed: " + e.message())
      }
    }
  }
  let hits = @session.merge_workspace_hits(groups, limit)
  WorkspaceSearchExecution::{
    hits,
    members,
    missing_members: missing,
    failed_members: failed,
    degraded_members: degraded,
    warnings,
    partial,
  }
}

///|
/// Stable-ordered cross-member `hit_details` array shared by `mw workspace
/// search --json` and the workspace MCP `search` tool. Fields mirror the
/// single-repo hit object and add `member` first.
fn workspace_hit_details_json(
  hits : Array[@session.WorkspaceSearchHit],
) -> String {
  let mut out = "["
  let mut first = true
  for h in hits {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      json_object([
        ("member", json_string(h.member_id)),
        ("id", json_string(h.id)),
        ("path", json_string(h.path)),
        ("start_line", h.start_line.to_string()),
        ("end_line", h.end_line.to_string()),
        ("score", h.score.to_string()),
        ("heading_path", json_string_array(h.heading_path)),
        ("snippet", json_string(h.snippet)),
        ("text", json_string(h.text)),
        ("content_hash", json_string(h.content_hash)),
      ])
  }
  out + "]"
}

///|
fn workspace_search_finished_json(
  exec : WorkspaceSearchExecution,
  query : String,
  limit : Int32,
) -> String {
  json_object([
    ("kind", json_string("run_finished")),
    ("run_id", json_string("moonwiki-workspace")),
    ("command", json_string("workspace search")),
    ("query", json_string(query)),
    ("hits", exec.hits.length().to_string()),
    ("limit", limit.to_string()),
    ("partial", json_bool(exec.partial)),
    ("members", json_string_array(exec.members)),
    ("missing_members", json_string_array(exec.missing_members)),
    ("failed_members", json_string_array(exec.failed_members)),
    ("degraded_members", json_string_array(exec.degraded_members)),
    ("hit_details", workspace_hit_details_json(exec.hits)),
    ("warnings", json_string_array(exec.warnings)),
  ])
}

///|
/// Drive `workspace search` against an injected session + file system. Zero
/// model, zero network, read-only for every member artifact.
pub fn[G : @spi.GitAccess, M, E, FS : FileSystem] run_workspace_search(
  f : WorkspaceSearchFlags,
  fs : FS,
  session : @session.Session[G, M, E],
  io : Stdio,
) -> CliOutcome {
  if f.limit < 1 || f.limit > 50 {
    let c = ArgError("--limit must be an integer in [1, 50]")
    report_outcome(c, io)
    return c
  }
  if f.query.length() == 0 || f.query.trim().to_owned().length() == 0 {
    let c = ArgError("workspace search requires a non-empty query")
    report_outcome(c, io)
    return c
  }
  let requested = match f.workspace {
    Some(s) => s
    None => "."
  }
  let (ws_root, manifest) = match workspace_load_manifest(fs, requested) {
    Ok(v) => v
    Err(msg) => {
      let c = ArgError(msg)
      report_outcome(c, io)
      return c
    }
  }
  let exec = workspace_search_execute(
    fs,
    session,
    ws_root,
    manifest,
    f.query,
    f.limit,
  )
  if f.json {
    io.out(workspace_search_finished_json(exec, f.query, f.limit))
  } else {
    io.out("query: " + f.query)
    io.out(
      "members: " +
      workspace_join_ids(exec.members) +
      " (missing: " +
      workspace_join_ids(exec.missing_members) +
      ", failed: " +
      workspace_join_ids(exec.failed_members) +
      ")",
    )
    io.out(
      "hits: " +
      exec.hits.length().to_string() +
      " (limit: " +
      f.limit.to_string() +
      ")",
    )
    for h in exec.hits {
      io.out(
        "[" +
        h.member_id +
        "] " +
        h.path +
        ":" +
        h.start_line.to_string() +
        "-" +
        h.end_line.to_string() +
        " score=" +
        h.score.to_string(),
      )
      io.out("  " + h.text)
    }
  }
  workspace_print_warnings(exec.warnings, io)
  if !f.json && exec.partial {
    io.err("warning: workspace search is partial")
  }
  Ok
}

///|
pub fn run_workspace_search_defaulted(
  f : WorkspaceSearchFlags,
  io : Stdio,
) -> Int32 {
  let session = @session.Session::open_default(
    "gpt-4o-mini", "openai-compatible", "zh",
  )
  let fs = real_file_system()
  let outcome = run_workspace_search(f, fs, session, io)
  close_session(session)
  exit_code_of(outcome)
}

///|
priv struct WorkspaceCoverageExecution {
  summary : @session.WorkspaceCoverageSummary?
  error : String?
  warnings : Array[String]
}

///|
/// Read every member's `<out>/coverage.json`. Missing directories, missing
/// files and corrupt artifacts are excluded from the sums and listed in
/// missing_members with a warning; they never abort the other members.
fn[FS : FileSystem] workspace_coverage_execute(
  fs : FS,
  ws_root : String,
  manifest : @session.WorkspaceManifest,
) -> WorkspaceCoverageExecution {
  let warnings : Array[String] = []
  for warning in manifest.warnings {
    warnings.push(warning)
  }
  let missing : Array[String] = []
  let included : Array[@session.MemberCoverage] = []
  for m in manifest.members {
    let member_root = workspace_join(ws_root, m.path)
    if !fs.exists(member_root) {
      missing.push(m.id)
      warnings.push("member " + m.id + ": directory not found at " + m.path)
      continue
    }
    let rel = workspace_join(m.path, m.out + "/coverage.json")
    match fs.read_file(member_root + "/" + m.out + "/coverage.json") {
      Ok(text) =>
        match @session.parse_workspace_member_coverage(m.id, text) {
          Ok(cov) => included.push(cov)
          Err(msg) => {
            missing.push(m.id)
            warnings.push(msg)
          }
        }
      Err(NotFound) => {
        missing.push(m.id)
        warnings.push("member " + m.id + ": coverage.json not found at " + rel)
      }
      Err(_) => {
        missing.push(m.id)
        warnings.push(
          "member " + m.id + ": coverage.json is not readable at " + rel,
        )
      }
    }
  }
  match @session.aggregate_workspace_coverage(included, missing) {
    Ok(summary) => {
      for warning in summary.warnings {
        warnings.push(warning)
      }
      WorkspaceCoverageExecution::{
        summary: Some(summary),
        error: None,
        warnings,
      }
    }
    Err(msg) =>
      WorkspaceCoverageExecution::{ summary: None, error: Some(msg), warnings, }
  }
}

///|
/// Deterministic JSON for aggregated coverage. Keeps the frozen coverage.json
/// field names/semantics, lists included/missing members explicitly and states
/// the ADR-042 denominator rule; `graph_analyzed_code_ratio_bps` is emitted
/// only with `eligible_code` and is never computed over
/// `eligible_supported_code`.
fn workspace_coverage_json(
  summary : @session.WorkspaceCoverageSummary,
  warnings : Array[String],
) -> String {
  let pairs : Array[(String, String)] = [
    ("kind", json_string("workspace_coverage")),
    ("schema_version", "1"),
    ("included_members", json_string_array(summary.included_members)),
    ("missing_members", json_string_array(summary.missing_members)),
    ("eligible", summary.eligible.to_string()),
    ("analyzed", summary.analyzed.to_string()),
    ("skipped", summary.skipped.to_string()),
    ("uncovered", summary.uncovered.to_string()),
    ("indexed", summary.indexed.to_string()),
    ("documented", summary.documented.to_string()),
    ("graph_analyzed", summary.graph_analyzed.to_string()),
    ("analyzed_ratio_bps", summary.analyzed_ratio_bps.to_string()),
    ("indexed_ratio_bps", summary.indexed_ratio_bps.to_string()),
    ("documented_ratio_bps", summary.documented_ratio_bps.to_string()),
    ("graph_analyzed_ratio_bps", summary.graph_analyzed_ratio_bps.to_string()),
  ]
  match summary.eligible_code {
    Some(code) => {
      pairs.push(("eligible_code", code.to_string()))
      match summary.graph_analyzed_code_ratio_bps {
        Some(ratio) =>
          pairs.push(("graph_analyzed_code_ratio_bps", ratio.to_string()))
        None => ()
      }
    }
    None => ()
  }
  match summary.eligible_supported_code {
    Some(supported) =>
      pairs.push(("eligible_supported_code", supported.to_string()))
    None => ()
  }
  pairs.push(
    (
      "denominator",
      json_string(
        "graph_analyzed_code_ratio_bps = graph_analyzed / eligible_code (ADR-042); eligible_supported_code is informational and never the target denominator",
      ),
    ),
  )
  pairs.push(("aggregation", json_string(summary.aggregation_note)))
  pairs.push(("warnings", json_string_array(warnings)))
  json_object(pairs)
}

///|
/// Drive `workspace coverage` against an injected file system. Read-only,
/// zero model, zero network.
pub fn[FS : FileSystem] run_workspace_coverage(
  f : WorkspaceCoverageFlags,
  fs : FS,
  io : Stdio,
) -> CliOutcome {
  let requested = match f.workspace {
    Some(s) => s
    None => "."
  }
  let (ws_root, manifest) = match workspace_load_manifest(fs, requested) {
    Ok(v) => v
    Err(msg) => {
      let c = ArgError(msg)
      report_outcome(c, io)
      return c
    }
  }
  let exec = workspace_coverage_execute(fs, ws_root, manifest)
  workspace_print_warnings(exec.warnings, io)
  let summary = match exec.summary {
    Some(s) => s
    None => {
      let msg = match exec.error {
        Some(e) => e
        None => "workspace coverage aggregation failed"
      }
      let c = ArgError(msg)
      report_outcome(c, io)
      return c
    }
  }
  if summary.included_members.length() == 0 {
    let c = ArgError(
      "no workspace member coverage artifacts could be aggregated (missing: " +
      workspace_join_ids(summary.missing_members) +
      ")",
    )
    report_outcome(c, io)
    return c
  }
  if f.json {
    io.out(workspace_coverage_json(summary, exec.warnings))
  } else {
    io.out("included_members: " + workspace_join_ids(summary.included_members))
    io.out("missing_members: " + workspace_join_ids(summary.missing_members))
    io.out("eligible: " + summary.eligible.to_string())
    io.out(
      "analyzed: " +
      summary.analyzed.to_string() +
      " (ratio_bps: " +
      summary.analyzed_ratio_bps.to_string() +
      ")",
    )
    io.out("skipped: " + summary.skipped.to_string())
    io.out("uncovered: " + summary.uncovered.to_string())
    io.out(
      "indexed: " +
      summary.indexed.to_string() +
      " (ratio_bps: " +
      summary.indexed_ratio_bps.to_string() +
      ")",
    )
    io.out(
      "documented: " +
      summary.documented.to_string() +
      " (ratio_bps: " +
      summary.documented_ratio_bps.to_string() +
      ")",
    )
    io.out(
      "graph_analyzed: " +
      summary.graph_analyzed.to_string() +
      " (ratio_bps: " +
      summary.graph_analyzed_ratio_bps.to_string() +
      ")",
    )
    match summary.eligible_code {
      Some(code) => {
        io.out("eligible_code: " + code.to_string())
        match summary.graph_analyzed_code_ratio_bps {
          Some(ratio) =>
            io.out("graph_analyzed_code_ratio_bps: " + ratio.to_string())
          None => ()
        }
      }
      None => ()
    }
    match summary.eligible_supported_code {
      Some(supported) =>
        io.out(
          "eligible_supported_code: " +
          supported.to_string() +
          " (informational; not the target denominator)",
        )
      None => ()
    }
    io.out(
      "denominator: graph_analyzed_code_ratio_bps = graph_analyzed / eligible_code (ADR-042); eligible_supported_code is informational and never the target denominator",
    )
    io.out("aggregation: " + summary.aggregation_note)
  }
  Ok
}

///|
pub fn run_workspace_coverage_defaulted(
  f : WorkspaceCoverageFlags,
  io : Stdio,
) -> Int32 {
  exit_code_of(run_workspace_coverage(f, real_file_system(), io))
}
