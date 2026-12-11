// Entry-zone accessors + pure helpers (additive to api:session@v2, task-10).
//
// `cli` must not import `core/**` or `app/**` (dependency audit), yet it has to
// materialize the wiki/artifact files and validate Mermaid. These additive
// free functions expose exactly the primitives the entry layer needs:
//   * plan order as strings (navigation order comes from the plan, never from
//     DAG completion order — architecture §6.1);
//   * the contract `report.json` blob produced by `core:reporting` (the cli
//     writes it verbatim instead of re-inventing the schema);
//   * snapshot commit / eligible paths (source-link allowlist);
//   * options mutators for budget / scope / source-link policy (the cli flags
//     are primitives; the core value types stay constructible only through api);
//   * Mermaid fence validation (the frozen `validate` use case only checks
//     links/references, so the entry layer adds the product-spec §8.3 check);
//   * a credential masking helper used by cli logging.
//
// The re-exported usecases DTOs are type aliases, not local types, so MoonBit
// forbids defining methods on them; every helper here is therefore a plain
// function taking the value explicitly.
//
// None of these functions reads the clock, the network or the environment.

// ---------------------------------------------------------------------------
// Report accessors
// ---------------------------------------------------------------------------

///|
/// Planned package ids in plan order, restricted to pages the plan included.
///
/// Navigation and page numbering follow this order (architecture §6.1: output
/// order is decided by the plan, not by model/DAG completion order).
pub fn plan_page_ids(report : GenerateReport) -> Array[String] {
  let out : Array[String] = []
  for page in report.plan.pages() {
    if page.included() {
      out.push(page.package_root().to_string())
    }
  }
  out
}

///|
/// The snapshot commit of a generate run (`None` for a local directory, never a
/// fabricated commit).
pub fn generate_snapshot_commit(report : GenerateReport) -> String? {
  report.snapshot.commit()
}

///|
/// The contract `report.json` blob (product-spec §8.5 / architecture §5.6),
/// rendered by `core:reporting`. `None` for a dry run (no report is produced).
pub fn report_json(report : GenerateReport) -> String? {
  match report.report {
    Some(rendered) => Some(rendered.to_json())
    None => None
  }
}

///|
/// Eligible repository paths in deterministic snapshot order. Used by the cli
/// as the `validate` source-link allowlist.
pub fn eligible_paths_of_index(report : IndexReport) -> Array[String] {
  let out : Array[String] = []
  for entry in report.snapshot.entries() {
    if entry.eligible() {
      out.push(entry.path().to_string())
    }
  }
  out
}

///|
/// The snapshot commit of an index rebuild (`None` for a local directory).
pub fn index_snapshot_commit(report : IndexReport) -> String? {
  report.snapshot.commit()
}

// ---------------------------------------------------------------------------
// GenerateOptions mutators (primitives -> core policy values)
// ---------------------------------------------------------------------------

///|
/// Replace the budget caps from cli primitives.
///
/// `max_tokens` is a hard total-token cap; `max_cost_cents` is the cost cap in
/// integer cents. A `0` value means "no cap" (the frozen
/// `app:runner@v1 BudgetCaps` semantics).
pub fn with_budget(
  options : GenerateOptions,
  max_tokens : Int64,
  max_cost_cents : Int64,
) -> GenerateOptions {
  { ..options, budget: @runner.BudgetCaps::make(max_tokens, max_cost_cents), }
}

///|
/// Apply the `--scope` spec to the options.
///
/// Accepted spellings (product-spec §6.2):
///   * `auto` / `all` / `changed` — the reachable graph is planned in full
///     (`changed` degrades to `auto`: M2 has no git-diff scope input, and the
///     product must not guess);
///   * `packages:<p1,p2,...>` — explicit include list of package roots;
///   * `exclude:<p1,p2,...>` — explicit exclude list of package roots.
///
/// Globs inside `packages:` are not expanded in M2 (documented deviation); the
/// pattern is passed through as an exact package root and simply matches
/// nothing when it is not one.
pub fn with_scope(
  options : GenerateOptions,
  spec : String,
) -> Result[GenerateOptions, SessionError] {
  if spec == "" || spec == "auto" || spec == "all" || spec == "changed" {
    return Ok({ ..options, scope: @plan.ScopePolicy::Auto, })
  }
  if spec.has_prefix("packages:") {
    let list = split_list(spec[9:].to_owned())
    return Ok({ ..options, scope: @plan.ScopePolicy::IncludeList(list), })
  }
  if spec.has_prefix("exclude:") {
    let list = split_list(spec[8:].to_owned())
    return Ok({ ..options, scope: @plan.ScopePolicy::ExcludeList(list), })
  }
  Err(InvalidInput("invalid --scope value: " + spec))
}

///|
/// Split a comma-separated package list, dropping empty entries.
fn split_list(text : String) -> Array[String] {
  let out : Array[String] = []
  for part in text.split(",") {
    let item = part.trim().to_owned()
    if item.length() > 0 {
      out.push(item)
    }
  }
  out
}

///|
/// Apply the `--source-links` policy to the options.
///
/// `relative` (default) / `remote` / `none` per product-spec §6.2. `remote`
/// additionally requires a resolved commit + an absolute remote base; the core
/// validator rejects a remote policy without them, and that rejection surfaces
/// as a configuration error (exit 2).
pub fn with_source_links(
  options : GenerateOptions,
  spec : String,
  commit : String?,
  remote_base : String?,
) -> Result[GenerateOptions, SessionError] {
  if spec == "" {
    return Ok(options)
  }
  let mode = match @document.SourceLinkMode::parse(spec) {
    Ok(m) => m
    Err(e) => return Err(InvalidInput(e.message()))
  }
  // Fail fast on an unusable policy instead of failing per page later.
  let validation = match commit {
    Some(commit_value) =>
      match remote_base {
        Some(base_value) =>
          @document.LinkResolver::make(
            mode,
            commit=commit_value,
            remote_base=base_value,
          )
        None => @document.LinkResolver::make(mode, commit=commit_value)
      }
    None =>
      match remote_base {
        Some(base_value) =>
          @document.LinkResolver::make(mode, remote_base=base_value)
        None => @document.LinkResolver::make(mode)
      }
  }
  match validation {
    Ok(_) => ()
    Err(e) => return Err(InvalidInput(e.message()))
  }
  Ok({
    ..options,
    source_link_mode: mode,
    source_link_commit: commit,
    source_link_remote_base: remote_base,
  })
}

// ---------------------------------------------------------------------------
// Mermaid fence validation (product-spec §8.3)
// ---------------------------------------------------------------------------

///|
/// Validate every ```mermaid fenced block in a Markdown page.
///
/// Returns one stable error string per rejected/unterminated block (empty when
/// the page is clean). Only the five v0.1 diagram kinds are accepted; `click`,
/// directive blocks, callback/href tokens and raw HTML are rejected by
/// `core:document`, so a bad chart can never be published.
pub fn mermaid_fence_errors(markdown : String) -> Array[String] {
  let errors : Array[String] = []
  let mut in_fence = false
  let mut buf = ""
  let mut start_line : Int32 = 0
  let mut line_no : Int32 = 0
  for raw in markdown.split("\n") {
    line_no = line_no + 1
    let line = raw.trim()
    if !in_fence {
      if line.has_prefix("```mermaid") {
        in_fence = true
        buf = ""
        start_line = line_no
      }
    } else if line.has_prefix("```") {
      match @document.parse_mermaid(buf) {
        Ok(_) => ()
        Err(e) =>
          errors.push(
            "mermaid block at line " +
            start_line.to_string() +
            ": " +
            e.message(),
          )
      }
      in_fence = false
      buf = ""
    } else {
      buf = buf + raw.to_owned() + "\n"
    }
  }
  if in_fence {
    errors.push("unterminated mermaid block at line " + start_line.to_string())
  }
  errors
}

// ---------------------------------------------------------------------------
// Credential masking (log-safe diagnostics)
// ---------------------------------------------------------------------------

///|
/// Mask a credential for log output: only the last four characters are kept.
///
/// Short secrets are fully hidden so the mask can never reconstruct them. This
/// is defence in depth for explicit diagnostics; the normal paths never log a
/// credential at all (the value only enters in-memory adapter configuration).
pub fn mask_secret(secret : String) -> String {
  let n = secret.length()
  if n <= 4 {
    return "***"
  }
  let mut tail = ""
  let mut i = 0
  for c in secret {
    if i >= n - 4 {
      tail = tail + c.to_string()
    }
    i = i + 1
  }
  "***" + tail
}
