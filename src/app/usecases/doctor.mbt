// `doctor` use case: consistency diagnostics (architecture §6.3).
//
// Builds the current canonical snapshot + graph and runs
// `core:change.compute_changes` against the previously generated snapshot +
// page states to surface drift (invalidated pages) and missing pages (previous
// page whose package no longer exists in the current graph). The manifest /
// fingerprint comparison is the authority — git diff is never used as a
// substitute (§6.2 rule 1). Zero model, zero network.

///|
/// Run a consistency diagnostic comparing the previous generation against the
/// current snapshot.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] doctor(
  services : Services[G, M, E, P],
  options : DoctorOptions,
  cancel : C,
) -> Result[DoctorReport, UseCaseError] {
  if options.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  match check_cancel(cancel) {
    Err(e) => return Err(e)
    _ => ()
  }
  emit_progress(
    services.progress,
    run_event("doctor.start", options.run_id, 0, "snapshot"),
  )
  // 1. Current snapshot.
  let handle = match
    services.git.prepare(options.source, options.inventory_policy, cancel) {
    Ok(h) => h
    Err(e) => return Err(from_spi(e))
  }
  let raw = match collect_raw_files(services.git, handle, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let snapshot = match
    canonical_snapshot_for_services(
      services,
      handle,
      options.source,
      options.inventory_policy,
      raw,
    ) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  // 2. Graph from the current snapshot.
  let manifests = match
    collect_manifest_texts(services.git, handle, snapshot, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let graph = match build_graph(snapshot, manifests) {
    Ok(g) => g
    Err(e) => return Err(e)
  }
  // 3. compute_changes is the incremental authority.
  let change_report = match
    @change.compute_changes(
      options.previous_snapshot,
      snapshot,
      graph,
      options.previous_pages,
    ) {
    Ok(r) => r
    Err(e) => return Err(from_change(e))
  }
  // 4. Drifted = invalidated page ids.
  let drifted : Array[String] = []
  for inv in change_report.invalidations() {
    drifted.push(inv.page_id())
  }
  // 5. Missing = a previously generated page whose package root is no longer in
  //    the current graph (removed), or whose page id is not a parseable package
  //    path (unknown).
  let missing : Array[String] = []
  for ps in options.previous_pages {
    let page_id = ps.page_id()
    match @graph.PackagePath::parse(page_id) {
      Err(_) => missing.push(page_id)
      Ok(pp) =>
        match graph.find_node(pp) {
          None => missing.push(page_id)
          Some(_) => ()
        }
    }
  }
  let is_consistent = change_report.no_change() && missing.length() == 0
  let warnings : Array[String] = []
  for inv in change_report.invalidations() {
    warnings.push("drift: " + inv.page_id())
  }
  for m in missing {
    warnings.push("missing: " + m)
  }
  emit_progress(
    services.progress,
    run_event(
      "doctor.done",
      options.run_id,
      1,
      "consistent=" + is_consistent.to_string(),
    ),
  )
  Ok(DoctorReport::{
    run_id: options.run_id,
    snapshot,
    change_report,
    drifted_pages: drifted,
    missing_pages: missing,
    is_consistent,
    warnings,
  })
}

// ===========================================================================
// task-7: environment diagnosis for \`mw doctor\` (product-spec §6.1)
//
// The entry layer collects primitive facts (git worktree presence, parsed
// project config scan, price-table summary, named credential env-var presence,
// workspace writability probe, platform/cwd) and this pure function turns them
// into ordered checks with actionable messages and a deterministic failure
// count. No I/O, no environment read, no clock and no credential VALUE ever
// enters this layer: token checks carry only the variable NAME.
// ===========================================================================

///|
fn diagnostic_check(
  name : String,
  status : String,
  message : String,
) -> DiagnosticCheck {
  DiagnosticCheck::{ name, status, message, }
}

///|
fn diagnostic_join_comma(items : Array[String]) -> String {
  let mut out = ""
  let mut first = true
  for item in items {
    if !first {
      out = out + ","
    }
    first = false
    out = out + item
  }
  out
}

///|
/// Evaluate the environment diagnosis from primitive facts. Check order is fixed
/// (git -> project config -> config trust -> pricing -> credentials -> workspace
/// -> platform -> model config) so the output is deterministic for a given
/// machine state.
///
/// Status semantics:
///   * \`fail\` -> the environment cannot run a real generation (cli exit 2);
///   * \`warn\` -> usable but incomplete (optional config / pricing / token absent);
///   * \`ok\`   -> the check passed.
pub fn diagnose_environment(input : DiagnosticInput) -> DiagnosticReport {
  let checks : Array[DiagnosticCheck] = []
  if input.git_repository {
    checks.push(
      diagnostic_check(
        "git_repository", "ok", "inside a git repository (the entry zone cannot execute git; presence only)",
      ),
    )
  } else {
    checks.push(
      diagnostic_check(
        "git_repository", "fail", "not a git repository: run from the repository root (or pass a repository source to mw generate)",
      ),
    )
  }
  if input.project_config_present {
    if input.project_config_ok {
      checks.push(
        diagnostic_check(
          "project_config", "ok", ".moonwiki.toml parsed; only whitelisted safe preferences are honoured",
        ),
      )
    } else {
      checks.push(
        diagnostic_check(
          "project_config", "fail", ".moonwiki.toml has invalid values; fix them (mw config list shows the effective config)",
        ),
      )
    }
  } else {
    checks.push(
      diagnostic_check(
        "project_config", "warn", "no .moonwiki.toml (optional; run mw init to scaffold a safe template)",
      ),
    )
  }
  if input.project_config_ignored.length() > 0 {
    checks.push(
      diagnostic_check(
        "config_trust",
        "warn",
        "ignored " +
        input.project_config_ignored.length().to_string() +
        " untrusted repository config key(s) (values never read): " +
        diagnostic_join_comma(input.project_config_ignored),
      ),
    )
  } else {
    checks.push(
      diagnostic_check(
        "config_trust", "ok", "no untrusted keys in the repository config (trust domain enforced)",
      ),
    )
  }
  if input.pricing_present {
    if input.pricing_models.length() > 0 {
      let updated = if input.pricing_updated_at.length() == 0 {
        "unspecified"
      } else {
        input.pricing_updated_at
      }
      checks.push(
        diagnostic_check(
          "pricing",
          "ok",
          "pricing table loaded (models: " +
          diagnostic_join_comma(input.pricing_models) +
          "; updated_at: " +
          updated +
          ")",
        ),
      )
    } else {
      checks.push(
        diagnostic_check(
          "pricing", "warn", "pricing table has no model rows; add one with mw config pricing set <model> <input_usd_per_million> <output_usd_per_million>",
        ),
      )
    }
  } else {
    checks.push(
      diagnostic_check(
        "pricing", "warn", "no .moonwiki/pricing.toml (needed only for --max-cost; run mw config pricing init)",
      ),
    )
  }
  if input.token_envs_present.length() > 0 {
    checks.push(
      diagnostic_check(
        "credentials",
        "ok",
        "provider credential env var(s) present: " +
        diagnostic_join_comma(input.token_envs_present) +
        " (values are never read or printed)",
      ),
    )
  } else {
    checks.push(
      diagnostic_check(
        "credentials", "warn", "no known provider credential env var detected; name one with --token-env <ENV> for a real run",
      ),
    )
  }
  if input.workspace_writable {
    checks.push(
      diagnostic_check(
        "workspace", "ok", "workspace is writable (tool directory probe succeeded)",
      ),
    )
  } else {
    checks.push(
      diagnostic_check(
        "workspace", "fail", "workspace is not writable: check permissions / free disk space and the current directory",
      ),
    )
  }
  if input.platform.length() > 0 {
    checks.push(
      diagnostic_check(
        "platform",
        "ok",
        "platform=" + input.platform + " cwd=" + input.cwd,
      ),
    )
  } else {
    checks.push(
      diagnostic_check("platform", "warn", "platform could not be determined"),
    )
  }
  checks.push(
    diagnostic_check(
      "model_config", "ok", "model/provider/base_url/token-env-name come from CLI flags or the user-level trusted config (~/.moonwiki/config.toml); the repo .moonwiki.toml never supplies them",
    ),
  )
  let mut failures = 0
  let mut warnings = 0
  for check in checks {
    if check.status == "fail" {
      failures = failures + 1
    } else if check.status == "warn" {
      warnings = warnings + 1
    }
  }
  DiagnosticReport::{ checks, failures, warnings, }
}
