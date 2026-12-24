// Persisting command runners for `mw generate` / `mw index rebuild` (task-10,
// wired through the durable publish transaction by task-14).
//
// `run_generate` in commands.mbt drives the Session facade only (kept unchanged
// for the existing L0 tests). These `*_persist` runners add the entry-layer
// obligations on top:
//   * recover an interrupted publish transaction of the workspace BEFORE any
//     artifact is written (warnings surfaced on stderr, exit-code mapping
//     unchanged);
//   * read and validate the previous `.moonwiki/state.json` before any work
//     (a corrupt state stops the command with the explicit rebuild path and is
//     never silently overwritten);
//   * build the wiki pages, navigation, single-file output, `report.json`, the
//     schema-v1 workspace state `.moonwiki/state.json` (task-2) and the BM25
//     index (`chunks.jsonl` + `manifest.json`, AC-6) as one artifact group;
//   * publish that group transactionally through the `FileSystem` seam, so the
//     production path uses the durable transaction (terminal marker last, no
//     half files, crash-recoverable) while the offline `FakeFileSystem` path
//     stays byte-identical and deterministic;
//   * keep the run outcome (exit code) classification exactly as before.
//
// The e2e tests inject a `Session` over a scripted `GitAccess` / recording model
// plus the in-memory `FakeFileSystem`, so everything here is offline and
// deterministic (fixed run id, fixed generated_at, no clock, no network).

///|
/// Emit the generate/update-terminal output for a persisted run: the NDJSON
/// `run_finished` summary in `--json` mode, the human summary otherwise.
///
/// Warnings are emitted exactly once here, through the shared filtered
/// emitter (plan SF-04: the caller never prints warnings again). The
/// `run_finished.warnings` list is the same filtered list so the JSON
/// channel and stderr stay consistent. `elapsed_ms` is presentation-only.
fn emit_generate_output(
  f : GenerateFlags,
  report : @session.GenerateReport,
  outcome : CliOutcome,
  io : Stdio,
  elapsed_ms : Int64?,
) -> Unit {
  let visible = visible_warnings(report.warnings, f.verbose)
  if f.json {
    let mut accepted : Int32 = 0
    let mut failed : Int32 = 0
    for page in report.pages {
      if page.success {
        accepted = accepted + 1
      } else {
        failed = failed + 1
      }
    }
    io.out(
      generate_finished_json_with_scope(
        report.run_id,
        "generate",
        exit_code_of(outcome),
        accepted,
        failed,
        report.chunks_built,
        report.partial,
        report.committed_tokens,
        report.committed_cost_cents,
        report.plan.pages.length(),
        report.plan.included_count,
        visible,
        @session.plan_scope_contracted(report.plan),
        @session.plan_listed_packages(report.plan),
      ),
    )
  } else {
    print_generate_summary(report, io, elapsed_ms, f.out, f.dry_run)
  }
  print_warnings(report.warnings, f.verbose, io)
  if f.verbose {
    emit_sensitive_verbose_line(@session.generate_sensitive_scan(report), io)
  }
}

// ---------------------------------------------------------------------------
// Recovery / publish seams (task-14)
// ---------------------------------------------------------------------------

///|
/// Recover an interrupted publish of `root` before any artifact write.
///
/// The api recovery entry acquires the workspace lock (an active writer makes
/// this fail instead of interleaving), inspects the journal and executes the
/// shared recovery policy. Recovered-situation and full-rebuild diagnostics are
/// warnings on stderr; a failure to recover stops the command (it is not safe
/// to publish into an unknown state) and keeps the existing exit-code mapping
/// (`SessionFailed` -> the `SessionError` table).
fn[FS : FileSystem] recover_workspace_seam(
  fs : FS,
  root : String,
  io : Stdio,
) -> Result[Unit, CliOutcome] {
  match fs.recover_publish(root) {
    Ok(view) => {
      for warning in view.warnings {
        io.err("warning: " + warning)
      }
      Ok(())
    }
    Err(e) => {
      io.err("error: " + e.message())
      Err(SessionFailed(e))
    }
  }
}

///|
/// Read the persisted workspace state before a run writes anything.
///
/// A corrupt/unreadable state is a configuration error carrying the explicit
/// rebuild path: the command stops before spending any model budget and never
/// silently overwrites the file (the api read entry owns the decision and the
/// wording). `None` means a fresh workspace.
fn[FS : FileSystem] read_previous_state_seam(
  fs : FS,
  root : String,
  io : Stdio,
) -> Result[@session.WorkspaceState?, CliOutcome] {
  match fs.read_workspace_state(root) {
    Ok(state) => Ok(state)
    Err(e) => {
      let outcome = SessionFailed(e)
      report_outcome(outcome, io)
      Err(outcome)
    }
  }
}

///|
/// Workspace-relative persisted editorial plan path (ADR-023).
const EDITORIAL_PLAN_FILE : String = ".moonwiki/plan.json"

///|
/// Resolve the persisted plan path against the workspace root.
fn editorial_plan_path(root : String) -> String {
  if root.length() == 0 || root == "." {
    EDITORIAL_PLAN_FILE
  } else if root.has_suffix("/") {
    root + EDITORIAL_PLAN_FILE
  } else {
    root + "/" + EDITORIAL_PLAN_FILE
  }
}

///|
/// Attach a persisted `.moonwiki/plan.json` as the reuse candidate when the
/// run requested `--planning llm` and not `--replan`. A missing file is
/// normal; a corrupt/unusable file is a warning and is ignored so the planner
/// re-plans (never silently trusts a malformed file).
fn[FS : FileSystem] attach_previous_plan(
  fs : FS,
  workspace_root : String,
  planning : String,
  replan : Bool,
  opts : @session.GenerateOptions,
  io : Stdio,
) -> @session.GenerateOptions {
  if planning != "llm" || replan {
    return opts
  }
  let path = editorial_plan_path(workspace_root)
  if !fs.exists(path) {
    return opts
  }
  match fs.read_file(path) {
    Ok(text) =>
      match @session.parse_editorial_plan_json(text) {
        Ok(plan) => @session.with_previous_editorial_plan(opts, plan)
        Err(reason) => {
          io.err(
            "warning: ignored unusable .moonwiki/plan.json (" +
            reason +
            "); the editorial planner will re-plan",
          )
          opts
        }
      }
    Err(_) => {
      io.err(
        "warning: cannot read .moonwiki/plan.json; the editorial planner will re-plan",
      )
      opts
    }
  }
}

///|
/// Publish one artifact group through the durable transaction.
///
/// A deferred cleanup or an automatic pre-publish recovery is surfaced as a
/// warning; a publish failure is reported on stderr and maps through the
/// existing `SessionFailed` exit-code table (internal, exit 8).
fn[FS : FileSystem] publish_artifacts_seam(
  fs : FS,
  root : String,
  run_id : String,
  artifacts : Array[@session.PublishArtifact],
  state_relative : String,
  io : Stdio,
) -> Result[Unit, CliOutcome] {
  // Defensive entry-layer invariant: a publish group is built by the artifact
  // materializer and always contains the terminal marker. Publishing nothing
  // would silently claim success, so it is an internal error (exit 8) instead.
  if artifacts.length() == 0 {
    let outcome = Internal("no artifacts to publish")
    report_outcome(outcome, io)
    return Err(outcome)
  }
  // ADR-033 Phase 1 P0: skip writing artifacts whose bytes are already exactly
  // on disk (unchanged pages/coverage/report) while always keeping the state
  // terminal marker and all hash/manual-edit/--force semantics upstream.
  let pending : Array[@session.PublishArtifact] = []
  for artifact in artifacts {
    if artifact.relative == state_relative {
      pending.push(artifact)
      continue
    }
    let unchanged = match fs.read_file(op_fs_path(root, artifact.relative)) {
      Ok(existing) => existing == artifact.content
      Err(_) => false
    }
    if !unchanged {
      pending.push(artifact)
    }
  }
  match fs.publish_artifacts(root, run_id, pending, state_relative) {
    Ok(receipt) => {
      for warning in receipt.warnings {
        io.err("warning: " + warning)
      }
      Ok(())
    }
    Err(e) => {
      let outcome = SessionFailed(e)
      report_outcome(outcome, io)
      Err(outcome)
    }
  }
}

// ---------------------------------------------------------------------------
// Report provenance seam (product-spec §10.2)
// ---------------------------------------------------------------------------

///|
/// Attach the user price-table provenance the assembly layer already used to
/// resolve `price_per_1k`, so `report.json` names the table and its update
/// time (product-spec §10.2: "报告中会注明价格表来源与更新时间").
///
/// The table is read again through the injected FileSystem because the report
/// contract is assembled in app:usecases (which performs no I/O) and the
/// resolved flags carry only the numeric price. The rule mirrors the assembly
/// layer exactly: provenance is recorded only when a price row for the run's
/// model exists, because a table without that row never prices the run and must
/// not be claimed in the report. Read warnings are not re-printed here (the
/// assembly layer already reported them once).
fn[FS : FileSystem] with_pricing_provenance(
  fs : FS,
  options : @session.GenerateOptions,
) -> @session.GenerateOptions {
  let load = load_pricing_table(fs, PRICING_CONFIG_PATH)
  match load.table {
    None => options
    Some(table) =>
      match @session.pricing_price_per_1k(table, options.model_name) {
        None => options
        Some(_) =>
          @session.GenerateOptions::{
            ..options,
            pricing_source: Some(table.source),
            pricing_updated_at: Some(table.updated_at),
          }
      }
  }
}

// ---------------------------------------------------------------------------
// generate
// ---------------------------------------------------------------------------

///|
/// Credential-free display form of a source for the startup status line: a
/// remote URL drops any userinfo segment (`scheme://user:pass@host/path` ->
/// `scheme://host/path`); a local path is shown as given. The credential
/// itself never enters argv/logs, and the status line must not reintroduce it.
fn display_source(root : String) -> String {
  let scheme_pos = find_substring(root, "://")
  match scheme_pos {
    None => root
    Some(pos) => {
      let auth_start = pos + 3
      let mut slash = auth_start
      let mut at = -1
      let mut i = auth_start
      while i < root.length() {
        let c = root.at(i).to_int()
        if c == 47 && at < 0 {
          // first '/' ends the authority without an '@'
          slash = i
          break
        }
        if c == 64 {
          at = i
        }
        i = i + 1
      }
      if at >= 0 && (slash >= root.length() || slash > at) {
        // userinfo present in the authority: show scheme + "..." + rest
        // without echoing the credential segment.
        slice_string(root, 0, auth_start) +
        slice_string(root, at + 1, root.length())
      } else {
        root
      }
    }
  }
}

///|
/// Credential-free display form of a source value object (the canonical
/// locator the api layer validated).
fn display_source_of(source : @spi.Source) -> String {
  match source.url() {
    Some(url) => display_source(url)
    None =>
      match source.local_path() {
        Some(path) => path
        None => "."
      }
  }
}

///|
/// Emit the startup status line (plan G1: before any blocking I/O) and the
/// CLI-owned stage milestone lines. All no-ops when the human channel is
/// disabled (`--json` implies off; `--no-progress` explicit).
fn progress_enabled(f : GenerateFlags) -> Bool {
  !f.json && !f.no_progress
}

///|
/// Drive `generate` and materialize its artifacts (wiki pages, `SUMMARY.md`,
/// optional `wiki.md`, `report.json`, BM25 index files) in the current working
/// directory, which is the workspace root.
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_generate_persist(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  fs : FS,
  io : Stdio,
  rc : @session.RunControl[P, C],
) -> CliOutcome {
  run_generate_persist_at(f, session, fs, io, rc, ".")
}

///|
/// [`run_generate_persist`] with an explicit workspace root (the directory the
/// artifact-relative paths and the publish transaction are resolved against).
/// The production cli uses the current working directory; tests use a
/// temporary directory so the real durable transaction can be exercised offline.
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_generate_persist_at(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  fs : FS,
  io : Stdio,
  rc : @session.RunControl[P, C],
  workspace_root : String,
) -> CliOutcome {
  run_generate_persist_at_clocked(f, session, fs, io, rc, workspace_root, None)
}

///|
/// [`run_generate_persist_at`] with an injected presentation clock. The clock
/// feeds the human status milestone lines and the terminal summary's
/// `elapsed` line only; nothing clock-derived is ever persisted (app/core
/// stay deterministic).
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_generate_persist_at_clocked(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  fs : FS,
  io : Stdio,
  rc : @session.RunControl[P, C],
  workspace_root : String,
  clock : RunClock?,
) -> CliOutcome {
  // ADR-015: `--scope changed` is a real incremental scope, never a silent
  // `auto` fallback. Route the invocation through the same state-v1
  // incremental engine as `mw update`, refusing incompatible output layouts
  // before any session work or artifact write.
  if is_generate_scope_changed(f) {
    match scope_changed_generate_precheck(f, None) {
      Some(c) => {
        report_outcome(c, io)
        return c
      }
      None => ()
    }
    return run_update_persist_at_clocked(
      update_flags_of_generate(f),
      session,
      fs,
      io,
      rc,
      workspace_root,
      clock,
    )
  }
  let started_ms : Int64? = match clock {
    Some(c) => Some((c.now_ms)())
    None => None
  }
  let elapsed_now = fn() -> Int64? {
    match (clock, started_ms) {
      (Some(c), Some(started)) => Some((c.now_ms)() - started)
      _ => None
    }
  }
  let status_line = fn(label : String) {
    if progress_enabled(f) {
      match elapsed_now() {
        Some(ms) => io.status(label + " (elapsed " + format_elapsed(ms) + ")")
        None => io.status(label)
      }
    }
  }
  // SPEC-6 ruling: M2 ships BM25 only. `--embed` is rejected deterministically
  // (exit 2) instead of silently producing a bm25 index under a vector flag.
  if f.embed {
    let c = ArgError(
      "--embed is a v0.2 feature (unverified); M2 ships the BM25 index only",
    )
    report_outcome(c, io)
    return c
  }
  warn_page_cap_and_scope(f, io)
  let opts = match
    build_generate_options(f, "moonwiki-cli", DETERMINISTIC_GENERATED_AT) {
    Ok(o) => o
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  // Startup feedback (plan G1): the first human status line goes out before
  // any blocking I/O (workspace recovery, state read, remote clone, model
  // call). The source display is credential-free.
  let startup_model = resolve_model(opts.model_name)
  let effective_timeout_ms = match effective_generate_timeout_ms(f) {
    Ok(ms) => ms
    Err(_) => @session.default_response_timeout_ms()
  }
  emit_model_timeout_preflight_warning(startup_model, effective_timeout_ms, io)
  if progress_enabled(f) {
    io.status(
      "mw generate: starting (source=" +
      display_source_of(opts.source) +
      ", out=" +
      f.out +
      ", model=" +
      startup_model +
      ", " +
      model_timeout_status_fields(startup_model, effective_timeout_ms) +
      ", run_id=" +
      opts.run_id +
      ")",
    )
  }
  // Product-spec §10.2: `report.json` names the price table that priced the
  // run. A dry run performs no model call and writes nothing, so it skips the
  // extra trusted read.
  let opts = if f.dry_run { opts } else { with_pricing_provenance(fs, opts) }
  let opts = attach_previous_plan(
    fs,
    workspace_root,
    f.planning,
    f.replan,
    opts,
    io,
  )
  let run_id = opts.run_id
  let source = opts.source
  let inventory_policy = opts.inventory_policy
  // ADR-016: detect (never delete/migrate) a legacy flat layout in the output
  // directory and surface a visible warning; the flag is recorded in
  // report.json / coverage.json.
  let mut legacy_detected = false
  if !f.dry_run {
    match legacy_layout_warning(fs, f.out, workspace_root) {
      Some(warning) => {
        io.err("warning: " + warning)
        legacy_detected = true
      }
      None => ()
    }
  }
  // A dry run promises "no writes": it neither publishes nor repairs, and it
  // has no use for the previous state baseline.
  let mut previous_state : @session.WorkspaceState? = None
  if !f.dry_run {
    status_line("[workspace] preparing workspace")
    match recover_workspace_seam(fs, workspace_root, io) {
      Ok(_) => ()
      Err(c) => return c
    }
    // Read the baseline before spending budget: a corrupt state stops here with
    // the explicit rebuild path instead of being silently overwritten later.
    match read_previous_state_seam(fs, workspace_root, io) {
      Ok(state) => previous_state = state
      Err(c) => return c
    }
  }
  // ADR-010 §G: a state written under a retired protocol token (for example
  // `page-json@1` or `markdown-fallback@1`) must never be carried forward
  // silently. Without --force, manual edits would be preserved under the old
  // contract: that is a configuration error reported before any model call or
  // artifact write. Otherwise generate already regenerates every page; the
  // warning makes the protocol upgrade explicit.
  match previous_state {
    Some(previous) =>
      if previous.prompt_version != @session.workspace_state_prompt_version {
        let published = published_page_index(fs, f.out, workspace_root)
        let manual = state_manual_edit_pages(
          fs, previous, published, workspace_root,
        )
        match
          state_protocol_gate(previous.prompt_version, manual, f.force, io) {
          Ok(_) => ()
          Err(c) => return c
        }
      }
    None => ()
  }
  match session.generate(opts, rc) {
    Ok(report) => {
      let mut accepted : Int32 = 0
      for page in report.pages {
        if page.success {
          accepted = accepted + 1
        }
      }
      let mut outcome = classify_generate_outcome_with_policy(
        report.partial,
        report.warnings,
        report.plan.pages.length(),
        report.plan.included_count,
        f.allow_partial,
        requested_max_pages(f) is Ok(0),
        f.dry_run,
      )
      // A real (non-dry) run where every planned page failed on the model is an
      // unretryable model failure (product-spec 搂6.4 exit 7), not a "successful
      // partial" run: the frozen use case keeps failed pages as placeholders to
      // preserve finished work, so the entry layer maps the all-failed case.
      // Only an otherwise-Ok outcome is upgraded; scope/budget outcomes keep
      // their own exit codes (4/5).
      match outcome {
        Ok =>
          if !f.dry_run && accepted == 0 && report.plan.included_count > 0 {
            // The app layer appends per-page failure reasons AFTER the plan
            // warnings, so the LAST warning carries the actionable model
            // cause (the first may be the informational "<6 pages" note).
            let detail = if report.warnings.length() > 0 {
              report.warnings[report.warnings.length() - 1]
            } else {
              "all model attempts failed"
            }
            outcome = SessionFailed(
              @session.SessionError::UseCase(
                @session.UseCaseError::Spi(@spi.SpiError::Provider(detail)),
              ),
            )
          }
        _ => ()
      }
      let mut artifact_failure : CliOutcome? = None
      if !f.dry_run {
        status_line("[publish] writing artifacts")
        // Build the schema-v1 workspace state from the same report the artifacts
        // come from. A builder failure is internal (the report is a frozen
        // contract) and must stop the publish instead of writing a state that
        // cannot be justified.
        let state_result = match
          @session.citation_policy_from_options(
            opts,
            @session.generate_snapshot_commit(report),
          ) {
          Ok(policy) =>
            @session.generate_workspace_state(
              report,
              opts.model_name,
              opts.provider,
              opts.language,
              previous_state,
              citation_policy=policy,
              generator=opts.generator,
            )
          Err(e) =>
            Err(
              @session.WorkspaceStateError::InvalidField(
                "citation policy: " + e.message(),
              ),
            )
        }
        match state_result {
          Ok(state) => {
            // --force semantics, aligned with update: when a previous state
            // exists, a page whose on-disk body no longer matches
            // last_generated_hash is a manual edit. Without --force it is
            // preserved (with a warning) instead of being overwritten.
            let preserved : Array[(String, String)] = []
            match previous_state {
              Some(previous) =>
                if !f.force {
                  let published = published_page_index(
                    fs,
                    f.out,
                    workspace_root,
                  )
                  for page in previous.pages {
                    let disk_hash = published_page_hash(
                      fs,
                      published,
                      page.page_id,
                      workspace_root,
                    )
                    match disk_hash {
                      Some(hash) =>
                        match page.last_generated_hash {
                          Some(expected) =>
                            if hash != expected {
                              match
                                published_page_body(
                                  fs,
                                  published,
                                  page.page_id,
                                  workspace_root,
                                ) {
                                Some(body) =>
                                  preserved.push((page.page_id, body))
                                None => ()
                              }
                            }
                          None => ()
                        }
                      None => ()
                    }
                  }
                }
              None => ()
            }
            let artifacts = generate_artifacts(
              f.out,
              f.single_file,
              report,
              state.to_json(),
              legacy_detected,
            )
            // Replace generated bodies with the preserved manual edits.
            // The target path follows the new nested tree layout, so an old
            // flat workspace still migrates manual edits into the nested file.
            let plan_tree = @session.generate_plan_tree(report)
            for pair in preserved {
              let (page_id, body) = pair
              match plan_tree_file_for_page_id(plan_tree, page_id) {
                Some(file) => {
                  let path = f.out + "/" + file
                  let mut replaced = false
                  let mut i = 0
                  while i < artifacts.length() {
                    if artifacts[i].relative == path {
                      artifacts[i] = @session.PublishArtifact::{
                        relative: artifacts[i].relative,
                        content: body,
                      }
                      replaced = true
                    }
                    i = i + 1
                  }
                  if replaced {
                    io.err(
                      "warning: preserved manual edit for page " +
                      page_id +
                      " (pass --force to overwrite)",
                    )
                  }
                }
                None => ()
              }
            }
            // coverage.md / coverage.json / .moonwiki/scope.json are rendered
            // from the same Coverage + ScopeManifest values (architecture
            // §5.6). A rendering failure stops before any publish.
            let coverage_bundle = match
              @session.coverage_artifacts(
                opts,
                report,
                legacy_layout_detected=legacy_detected,
              ) {
              Ok(bundle) => bundle
              Err(e) => {
                let failure = Internal(
                  "cannot render coverage artifacts: " + e.message(),
                )
                report_outcome(failure, io)
                return failure
              }
            }
            artifacts.push(@session.PublishArtifact::{
              relative: f.out + "/coverage.md",
              content: @session.coverage_artifacts_markdown(coverage_bundle),
            })
            artifacts.push(@session.PublishArtifact::{
              relative: f.out + "/coverage.json",
              content: @session.coverage_artifacts_json(coverage_bundle),
            })
            artifacts.push(@session.PublishArtifact::{
              relative: ".moonwiki/scope.json",
              content: @session.coverage_artifacts_scope_json(coverage_bundle),
            })
            // The state is the publish terminal marker (architecture 7.1).
            let marker = generate_publish_marker()
            // BM25 index side product (AC-6). A failure to export is surfaced as
            // a warning; the generate outcome is not silently upgraded to
            // success.
            let index_options = @session.IndexOptions::{
              run_id,
              source,
              inventory_policy,
            }
            match
              session.export_index_reusing(
                index_options,
                report.index_materialization,
                rc,
              ) {
              Ok(exported) => {
                let index_artifacts_group = index_artifacts(
                  f.index_dir,
                  exported,
                )
                for artifact in index_artifacts_group {
                  artifacts.push(artifact)
                }
              }
              Err(e) =>
                io.err("warning: BM25 index export failed: " + e.message())
            }
            match
              publish_artifacts_seam(
                fs, workspace_root, run_id, artifacts, marker, io,
              ) {
              Ok(_) => ()
              Err(c) => artifact_failure = Some(c)
            }
          }
          Err(e) => {
            let failure = Internal(
              "cannot build the workspace state from the run report: " +
              e.message(),
            )
            report_outcome(failure, io)
            artifact_failure = Some(failure)
          }
        }
      }
      emit_generate_output(f, report, outcome, io, elapsed_now())
      match artifact_failure {
        Some(c) => c
        None => outcome
      }
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}

// ---------------------------------------------------------------------------
// index rebuild
// ---------------------------------------------------------------------------

///|
/// Drive `index rebuild` and materialize `.moonwiki/index/{chunks.jsonl,
/// manifest.json}` through the BM25 export facade (AC-6). Zero model calls.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_rebuild_index_persist(
  f : IndexFlags,
  session : @session.Session[G, M, E],
  fs : FS,
  io : Stdio,
  rc : @session.RunControl[P, C],
) -> CliOutcome {
  run_rebuild_index_persist_at(f, session, fs, io, rc, ".")
}

///|
/// [`run_rebuild_index_persist`] with an explicit workspace root (same seam as
/// [`run_generate_persist_at`]).
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_rebuild_index_persist_at(
  f : IndexFlags,
  session : @session.Session[G, M, E],
  fs : FS,
  io : Stdio,
  rc : @session.RunControl[P, C],
  workspace_root : String,
) -> CliOutcome {
  if f.embed {
    let c = ArgError(
      "--embed is a v0.2 feature (unverified); M2 ships the BM25 index only",
    )
    report_outcome(c, io)
    return c
  }
  let source = match source_of(f.source, f.subdir) {
    Ok(s) => s
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let policy = match build_repo_inventory_policy(fs, io) {
    Ok(p) => p
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let options = @session.IndexOptions::{
    run_id: "moonwiki-index",
    source,
    inventory_policy: policy,
  }
  match recover_workspace_seam(fs, workspace_root, io) {
    Ok(_) => ()
    Err(c) => return c
  }
  match session.export_index(options, rc) {
    Ok(exported) => {
      let artifacts = index_artifacts(f.index_dir, exported)
      match
        publish_artifacts_seam(
          fs,
          workspace_root,
          exported.run_id,
          artifacts,
          index_publish_marker(f.index_dir),
          io,
        ) {
        Ok(_) => ()
        Err(c) => return c
      }
      if f.json {
        io.out(
          index_finished_json(
            exported.run_id,
            exported.chunk_count,
            exported.files_indexed,
            exported.files_eligible,
            exported.partial,
          ),
        )
      } else {
        io.out("run_id: " + exported.run_id)
        io.out("chunk_count: " + exported.chunk_count.to_string())
        io.out(
          "files_indexed: " +
          exported.files_indexed.to_string() +
          " / " +
          exported.files_eligible.to_string(),
        )
        io.out("index_mode: bm25")
        if exported.partial {
          io.err("warning: index rebuild was partial (some files skipped)")
        }
      }
      Ok
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}

// ---------------------------------------------------------------------------
// update (incremental, AC-4)
// ---------------------------------------------------------------------------

///|
/// One published wiki page candidate found in the output directory.
///
/// The incremental path locates an already-published page by its deterministic
/// slug suffix (the ordinal prefix depends on the current plan order), so a page
/// whose order shifted is still recognised. An ambiguous match (two files with
/// the same slug suffix) yields no candidate: the page is then regenerated
/// instead of guessing which file is the real artifact.
fn[FS : FileSystem] published_page_index(
  fs : FS,
  out_dir : String,
  workspace_root : String,
) -> Array[(String, String)] {
  let fs_dir = op_fs_path(workspace_root, out_dir)
  let files = list_files_recursive(fs, fs_dir)
  let out : Array[(String, String)] = []
  for (rel, _content) in files {
    // The label stays out-dir-relative so it matches the nested artifact
    // target (for example `modules/packages/a/a.md`).
    out.push((rel, out_dir + "/" + rel))
  }
  out
}

///|
/// New-layout relative path suffix for a canonical page id: the tree layout
/// nests pages under `modules/`/`architecture/`, so only the package path
/// tail (`<page_id>/<leaf>.md`) is derivable from the stable canonical id.
fn canonical_page_path_suffix(page_id : String) -> String {
  if page_id.length() == 0 || page_id == "overview" {
    return "overview/overview.md"
  }
  let segments : Array[String] = []
  for raw in page_id.split("/") {
    let trimmed = raw.trim()
    if trimmed.length() > 0 {
      segments.push(page_slug(trimmed.to_owned()))
    }
  }
  if segments.length() == 0 {
    return "overview/overview.md"
  }
  let mut prefix = ""
  for i, segment in segments {
    if i > 0 {
      prefix = prefix + "/"
    }
    prefix = prefix + segment
  }
  prefix + "/" + segments[segments.length() - 1] + ".md"
}

///|
/// The unique published file path of one page, or None when it is missing or
/// ambiguous. New nested layout paths win over legacy flat `NN-<slug>.md`
/// files, so a workspace that still has old flat artifacts migrates cleanly.
fn published_page_path(
  index : Array[(String, String)],
  page_id : String,
) -> String? {
  let expected = canonical_page_path_suffix(page_id)
  let legacy_suffix = "-" + page_slug(page_id) + ".md"
  let nested : Array[String] = []
  let legacy : Array[String] = []
  for (name, path) in index {
    if name == expected || name.has_suffix("/" + expected) {
      nested.push(path)
    } else if name.has_suffix(legacy_suffix) {
      legacy.push(path)
    }
  }
  if nested.length() == 1 {
    return Some(nested[0])
  }
  if nested.length() > 1 {
    return None
  }
  if legacy.length() == 1 {
    return Some(legacy[0])
  }
  None
}

///|
/// The content digest of the page artifact currently on disk (manual-edit
/// detection base). None when the artifact is missing or ambiguous.
fn[FS : FileSystem] published_page_hash(
  fs : FS,
  index : Array[(String, String)],
  page_id : String,
  workspace_root : String,
) -> String? {
  match published_page_path(index, page_id) {
    None => None
    Some(path) =>
      match FileSystem::read_file(fs, op_fs_path(workspace_root, path)) {
        Ok(content) => Some(@session.page_content_digest(content))
        Err(_) => None
      }
  }
}

///|
/// The body of the page artifact currently on disk. None when missing.
fn[FS : FileSystem] published_page_body(
  fs : FS,
  index : Array[(String, String)],
  page_id : String,
  workspace_root : String,
) -> String? {
  match published_page_path(index, page_id) {
    None => None
    Some(path) =>
      match FileSystem::read_file(fs, op_fs_path(workspace_root, path)) {
        Ok(content) => Some(content)
        Err(_) => None
      }
  }
}

///|
/// Whether Markdown content carries MoonWiki frontmatter markers
/// (`generated_at:` / `sources:`) inside a leading frontmatter block.
fn has_moonwiki_frontmatter(content : String) -> Bool {
  let lines = content.split("\n").collect()
  if lines.length() == 0 || lines[0].trim().to_owned() != "---" {
    return false
  }
  let mut i = 1
  while i < lines.length() {
    let line = lines[i].trim().to_owned()
    if line == "---" {
      break
    }
    if line.has_prefix("generated_at:") || line.has_prefix("sources:") {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Top-level legacy flat-layout content pages found directly under `out_dir`
/// (ADR-016). Auxiliary artifacts (`SUMMARY.md`, `coverage.md`, `wiki.md`,
/// directory index pages) and non-Markdown files are excluded. The files are
/// never deleted or migrated; the caller only warns.
fn[FS : FileSystem] legacy_flat_layout_files(
  fs : FS,
  out_dir : String,
  workspace_root : String,
) -> Array[String] {
  let found : Array[String] = []
  let dir = op_fs_path(workspace_root, out_dir)
  let names = match fs.list_dir(dir) {
    Ok(ns) => ns
    Err(_) => return found
  }
  for name in names {
    if !name.has_suffix(".md") {
      continue
    }
    if name == "SUMMARY.md" || name == "coverage.md" || name == "wiki.md" {
      continue
    }
    let content = match fs.read_file(dir + "/" + name) {
      Ok(text) => text
      Err(_) => continue
    }
    if is_directory_index_content(content) {
      continue
    }
    if name == "overview.md" ||
      name == "architecture.md" ||
      has_moonwiki_frontmatter(content) {
      found.push(name)
    }
  }
  found.sort_by(fn(a : String, b : String) -> Int32 { a.compare(b) })
  found
}

///|
/// Detect a legacy flat `wiki/` layout and return the user-visible warning
/// (or `None` when clean). Never deletes or migrates anything.
fn[FS : FileSystem] legacy_layout_warning(
  fs : FS,
  out_dir : String,
  workspace_root : String,
) -> String? {
  let files = legacy_flat_layout_files(fs, out_dir, workspace_root)
  if files.length() == 0 {
    None
  } else {
    Some(
      "legacy flat wiki layout detected at " +
      out_dir +
      " (" +
      files.length().to_string() +
      " top-level content Markdown file(s)); legacy files are left untouched and not migrated - back them up and remove them, or generate into a new --out directory",
    )
  }
}

///|
/// Manual-edit page ids among a persisted state's pages: a page whose current
/// on-disk artifact digest differs from its recorded `last_generated_hash`
/// (the same manual-edit base the preservation logic uses). A page without a
/// recorded hash or without an on-disk artifact is not a manual edit.
fn[FS : FileSystem] state_manual_edit_pages(
  fs : FS,
  state : @session.WorkspaceState,
  published : Array[(String, String)],
  workspace_root : String,
) -> Array[String] {
  let out : Array[String] = []
  for page in state.pages {
    match page.last_generated_hash {
      Some(expected) =>
        match published_page_hash(fs, published, page.page_id, workspace_root) {
          Some(hash) => if hash != expected { out.push(page.page_id) }
          None => ()
        }
      None => ()
    }
  }
  out
}

///|
/// ADR-010 §G state-protocol gate for the persisting generate/update paths.
///
/// A previous workspace state whose `prompt_version` differs from
/// `@session.workspace_state_prompt_version` (for example `page-json@1` or
/// `markdown-fallback@1`) was produced before the citation-render contract
/// and must never be carried forward silently:
///   * manual edits that would otherwise be preserved under the retired
///     protocol are a configuration error (exit 2) unless `--force` is
///     passed, reported before any model call or artifact write;
///   * otherwise every page is regenerated under the current protocol and a
///     warning names the old and new tokens.
fn state_protocol_gate(
  retired_prompt_version : String,
  manual_edit_pages : Array[String],
  force : Bool,
  io : Stdio,
) -> Result[Unit, CliOutcome] {
  let current = @session.workspace_state_prompt_version
  if manual_edit_pages.length() > 0 && !force {
    let mut names = ""
    for page_id in manual_edit_pages {
      if names.length() > 0 {
        names = names + ", "
      }
      names = names + page_id
    }
    let outcome = ArgError(
      "workspace state protocol " +
      retired_prompt_version +
      " is retired (current protocol: " +
      current +
      "); manual edit(s) cannot be preserved under the current citation-render protocol for page(s): " +
      names +
      ". Pass --force to regenerate every page under the current protocol (manual edits will be overwritten).",
    )
    report_outcome(outcome, io)
    return Err(outcome)
  }
  io.err(
    "warning: workspace state protocol " +
    retired_prompt_version +
    " is retired; regenerating all pages under " +
    current,
  )
  Ok(())
}

///|
/// Print the human summary of one incremental update run. Orphan warnings are
/// printed here because the app layer records them only as report data; the
/// other warnings (including manual-edit preservation) come from the report's
/// warning list and are emitted by the caller exactly once through the
/// filtered emitter (plan SF-04: no double printing).
fn print_incremental_update_summary(
  report : @session.IncrementalUpdateReport,
  io : Stdio,
  elapsed_ms : Int64?,
) -> Unit {
  io.out("run_id: " + report.run_id)
  io.out("no_change: " + report.no_change.to_string())
  io.out("regenerated: " + report.regenerated_count().to_string())
  io.out("preserved: " + report.preserved.length().to_string())
  io.out("needs_review: " + report.manual_preserved.length().to_string())
  io.out("orphans: " + report.orphans.length().to_string())
  io.out("chunks_built: " + report.chunks_built.to_string())
  io.out("partial: " + report.partial.to_string())
  if report.committed_tokens > 0L {
    io.out(
      "tokens: " +
      report.committed_tokens.to_string() +
      " cost_cents: " +
      report.committed_cost_cents.to_string(),
    )
  }
  match elapsed_ms {
    Some(ms) => io.out("elapsed: " + format_elapsed(ms))
    None => ()
  }
  io.out("output: wiki")
  if report.regenerated_count() > 0 || report.preserved.length() > 0 {
    if report.failed.length() > 0 {
      io.out("next: inspect wiki/report.json for failed page reasons")
    } else {
      io.out("next: open wiki/SUMMARY.md")
    }
  }
  for orphan in report.orphans {
    io.err("warning: page no longer planned (file left untouched): " + orphan)
  }
}

///|
/// Drive `update` with the incremental, state-v1 driven engine and materialize
/// its artifacts through the durable publish transaction (state last).
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_update_persist(
  f : UpdateFlags,
  session : @session.Session[G, M, E],
  fs : FS,
  io : Stdio,
  rc : @session.RunControl[P, C],
) -> CliOutcome {
  run_update_persist_at(f, session, fs, io, rc, ".")
}

///|
/// [`run_update_persist`] with an explicit workspace root (the directory the
/// artifact-relative paths, the state file and the publish transaction are
/// resolved against). The production cli uses the current working directory;
/// tests use a temporary directory.
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_update_persist_at(
  f : UpdateFlags,
  session : @session.Session[G, M, E],
  fs : FS,
  io : Stdio,
  rc : @session.RunControl[P, C],
  workspace_root : String,
) -> CliOutcome {
  run_update_persist_at_clocked(f, session, fs, io, rc, workspace_root, None)
}

///|
/// [`run_update_persist_at`] with an injected presentation clock (same
/// semantics as [`run_generate_persist_at_clocked`]).
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_update_persist_at_clocked(
  f : UpdateFlags,
  session : @session.Session[G, M, E],
  fs : FS,
  io : Stdio,
  rc : @session.RunControl[P, C],
  workspace_root : String,
  clock : RunClock?,
) -> CliOutcome {
  let started_ms : Int64? = match clock {
    Some(c) => Some((c.now_ms)())
    None => None
  }
  let elapsed_now = fn() -> Int64? {
    match (clock, started_ms) {
      (Some(c), Some(started)) => Some((c.now_ms)() - started)
      _ => None
    }
  }
  let gen_flags = generate_flags_of_update(f)
  let scope_changed = f.scope == Some("changed")
  let status_line = fn(label : String) {
    if progress_enabled(gen_flags) {
      match elapsed_now() {
        Some(ms) => io.status(label + " (elapsed " + format_elapsed(ms) + ")")
        None => io.status(label)
      }
    }
  }
  warn_page_cap_and_scope(gen_flags, io)
  let base = match
    build_generate_options(
      generate_flags_of_update(f),
      "moonwiki-cli",
      DETERMINISTIC_GENERATED_AT,
    ) {
    Ok(o) => o
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let base = attach_previous_plan(
    fs,
    workspace_root,
    gen_flags.planning,
    gen_flags.replan,
    base,
    io,
  )
  // Startup feedback (plan G1): before any blocking I/O (recovery, state
  // read, remote clone, model call).
  let update_startup_model = resolve_model(base.model_name)
  let update_timeout_ms = match effective_update_timeout_ms(f) {
    Ok(ms) => ms
    Err(_) => @session.default_response_timeout_ms()
  }
  if !f.dry_run || scope_changed {
    emit_model_timeout_preflight_warning(
      update_startup_model, update_timeout_ms, io,
    )
  }
  if progress_enabled(gen_flags) {
    match f.source {
      Some(root) =>
        io.status(
          "mw update: starting (source=" +
          display_source(root) +
          ", out=wiki, model=" +
          update_startup_model +
          ", " +
          model_timeout_status_fields(update_startup_model, update_timeout_ms) +
          ", run_id=" +
          base.run_id +
          ")",
        )
      None => ()
    }
  }
  // A dry run promises "no writes": it keeps the historical zero-write,
  // zero-model behaviour and never advances the state. `--scope changed` is
  // the exception for the state gate: ADR-015 requires the same trusted-state
  // / dependency-mapping checks on a dry run, so it runs the incremental
  // preparation path without publishing anything.
  if f.dry_run && !scope_changed {
    return run_update(f, session, io, rc)
  }
  // Product-spec §10.2: the incremental update report names the price table
  // that priced it (same seam as generate). A dry run writes nothing.
  let base = if f.dry_run { base } else { with_pricing_provenance(fs, base) }
  let out_dir = "wiki"
  // ADR-016: legacy flat layout is detected and warned about, never deleted.
  let mut legacy_detected = false
  if !f.dry_run {
    match legacy_layout_warning(fs, out_dir, workspace_root) {
      Some(warning) => {
        io.err("warning: " + warning)
        legacy_detected = true
      }
      None => ()
    }
    status_line("[workspace] preparing workspace")
    match recover_workspace_seam(fs, workspace_root, io) {
      Ok(_) => ()
      Err(c) => return c
    }
  }
  // A corrupt / future-major state stops here with the explicit rebuild path
  // (exit 2) and is never silently overwritten.
  let previous_state = match read_previous_state_seam(fs, workspace_root, io) {
    Ok(state) => state
    Err(c) => return c
  }
  if scope_changed {
    // ADR-015: `--scope changed` is a real incremental scope; a missing state
    // is an explicit error (exit 2), never a silent full rebuild.
    match previous_state {
      None => {
        let c = ArgError(
          "--scope changed requires a trusted existing workspace state (.moonwiki/state.json); run mw generate without --scope changed first",
        )
        report_outcome(c, io)
        return c
      }
      Some(_) => ()
    }
  } else {
    match previous_state {
      None =>
        io.err(
          "warning: no workspace state under " +
          workspace_root +
          "; performing a full rebuild (every planned page is generated)",
        )
      Some(_) => ()
    }
  }
  let published = published_page_index(fs, out_dir, workspace_root)
  // The manual-edit base is the artifact currently on disk, so it must be read
  // before the run (the run may overwrite it).
  let current_hashes : Array[(String, String?)] = []
  let mut retired_protocol = false
  match previous_state {
    Some(state) => {
      for page in state.pages {
        current_hashes.push(
          (
            page.page_id,
            published_page_hash(fs, published, page.page_id, workspace_root),
          ),
        )
      }
      // ADR-010 §G: a state written under a retired protocol token must never
      // be used as an incremental baseline. Manual edits cannot be preserved
      // under the retired protocol without --force (exit 2, before any model
      // call or artifact write); otherwise every planned page is regenerated
      // under the current protocol via fresh options while previous_state
      // still feeds the last_complete_commit provenance. ADR-015: under
      // `--scope changed` a retired state is not a trustworthy mapping base.
      if state.prompt_version != @session.workspace_state_prompt_version {
        if scope_changed {
          let c = ArgError(
            "--scope changed cannot reliably map previous state dependencies (workspace state protocol " +
            state.prompt_version +
            " is retired); run mw generate --force to rebuild the workspace",
          )
          report_outcome(c, io)
          return c
        }
        let manual = state_manual_edit_pages(
          fs, state, published, workspace_root,
        )
        match state_protocol_gate(state.prompt_version, manual, f.force, io) {
          Ok(_) => retired_protocol = true
          Err(c) => return c
        }
      }
    }
    None => ()
  }
  let opts = match previous_state {
    Some(state) =>
      if retired_protocol {
        @session.fresh_incremental_update_options(base, f.force)
      } else {
        @session.incremental_update_options(
          base,
          state,
          current_hashes,
          f.force,
        ).with_scope_changed(scope_changed)
      }
    None => @session.fresh_incremental_update_options(base, f.force)
  }
  match session.update_incremental(opts, rc) {
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
    Ok(report) => {
      // ADR-015: a `--scope changed` dry run reports the incremental plan and
      // validation result but writes no artifacts and advances no state.
      if f.dry_run {
        let outcome = classify_generate_outcome_with_policy(
          report.partial,
          report.warnings,
          report.plan.pages.length(),
          report.plan.included_count,
          f.allow_partial,
          requested_max_pages(generate_flags_of_update(f)) is Ok(0),
          f.dry_run,
        )
        let visible = visible_warnings(report.warnings, f.verbose)
        if f.json {
          let accepted = report.preserved.length() +
            report.manual_preserved.length() +
            report.regenerated_count()
          io.out(
            generate_finished_json_with_scope(
              report.run_id,
              "update",
              exit_code_of(outcome),
              accepted,
              report.failed.length(),
              report.chunks_built,
              report.partial,
              report.committed_tokens,
              report.committed_cost_cents,
              report.plan.pages.length(),
              report.plan.included_count,
              visible,
              @session.plan_scope_contracted(report.plan),
              @session.plan_listed_packages(report.plan),
            ),
          )
        } else {
          print_incremental_update_summary(report, io, elapsed_now())
        }
        print_warnings(report.warnings, f.verbose, io)
        if f.verbose {
          emit_sensitive_verbose_line(
            @session.incremental_sensitive_scan(report),
            io,
          )
        }
        return outcome
      }
      // 1. Next workspace state (schema v1) from the run's provenance plus
      //    the persisted citation policy (ADR-016).
      let citation_policy = match
        @session.citation_policy_from_options(
          base,
          @session.incremental_snapshot_commit(report),
        ) {
        Ok(policy) => policy
        Err(e) => {
          let failure = Internal(
            "cannot build the citation policy: " + e.message(),
          )
          report_outcome(failure, io)
          return failure
        }
      }
      let state = match
        @session.workspace_state_from_update(
          report,
          previous_state,
          base.model_name,
          base.provider,
          base.language,
          citation_policy~,
          generator=base.generator,
        ) {
        Ok(state) => state
        Err(e) => {
          let failure = Internal(
            "cannot build the workspace state from the update report: " +
            e.message(),
          )
          report_outcome(failure, io)
          return failure
        }
      }
      // 2. Page + navigation artifacts: regenerated pages carry the new body,
      //    preserved pages reuse the body already on disk.
      let preserved_ids : Array[String] = []
      for page_id in report.preserved {
        preserved_ids.push(page_id)
      }
      for page_id in report.manual_preserved {
        preserved_ids.push(page_id)
      }
      let preserved_bodies : Array[(String, String)] = []
      for page_id in preserved_ids {
        match published_page_body(fs, published, page_id, workspace_root) {
          Some(body) => preserved_bodies.push((page_id, body))
          None =>
            io.err(
              "warning: preserved page artifact is missing on disk: " + page_id,
            )
        }
      }
      let artifacts = update_artifacts(out_dir, report, preserved_bodies)
      // 3. report.json (the update statistics).
      match
        @session.incremental_report_json_with_legacy_layout(
          report, legacy_detected,
        ) {
        Some(json) =>
          artifacts.push(@session.PublishArtifact::{
            relative: out_dir + "/report.json",
            content: json,
          })
        None => ()
      }
      // 3b. coverage.md / coverage.json / .moonwiki/scope.json (same Coverage
      //     + ScopeManifest rendering as generate; deterministic bytes).
      let coverage_bundle = match
        @session.coverage_artifacts_for_update(
          base,
          report,
          legacy_layout_detected=legacy_detected,
        ) {
        Ok(bundle) => bundle
        Err(e) => {
          let failure = Internal(
            "cannot render coverage artifacts: " + e.message(),
          )
          report_outcome(failure, io)
          return failure
        }
      }
      artifacts.push(@session.PublishArtifact::{
        relative: out_dir + "/coverage.md",
        content: @session.coverage_artifacts_markdown(coverage_bundle),
      })
      artifacts.push(@session.PublishArtifact::{
        relative: out_dir + "/coverage.json",
        content: @session.coverage_artifacts_json(coverage_bundle),
      })
      artifacts.push(@session.PublishArtifact::{
        relative: ".moonwiki/scope.json",
        content: @session.coverage_artifacts_scope_json(coverage_bundle),
      })
      // 4. BM25 index side product (zero model calls).
      let index_options = @session.IndexOptions::{
        run_id: base.run_id,
        source: base.source,
        inventory_policy: base.inventory_policy,
      }
      match
        session.export_index_reusing(
          index_options,
          report.index_materialization,
          rc,
        ) {
        Ok(exported) =>
          for artifact in index_artifacts(".moonwiki/index", exported) {
            artifacts.push(artifact)
          }
        Err(e) => io.err("warning: BM25 index export failed: " + e.message())
      }
      // ADR-023: persist the accepted editorial plan when one was produced or
      // reused; deterministic/fallback runs leave existing files untouched.
      match @session.incremental_update_editorial_plan_json(report) {
        Some(content) =>
          artifacts.push(@session.PublishArtifact::{
            relative: ".moonwiki/plan.json",
            content,
          })
        None => ()
      }
      // 5. The schema-v1 state is the terminal marker (applied last).
      artifacts.push(@session.PublishArtifact::{
        relative: @session.workspace_state_relative,
        content: state.to_json(),
      })
      match
        publish_artifacts_seam(
          fs,
          workspace_root,
          base.run_id,
          artifacts,
          @session.workspace_state_relative,
          io,
        ) {
        Ok(_) => ()
        Err(c) => return c
      }
      // 6. Outcome classification + terminal output.
      let mut outcome = classify_generate_outcome_with_policy(
        report.partial,
        report.warnings,
        report.plan.pages.length(),
        report.plan.included_count,
        f.allow_partial,
        requested_max_pages(generate_flags_of_update(f)) is Ok(0),
        f.dry_run,
      )
      // Every attempted regeneration failed: an unretryable model failure
      // (product-spec section 6.4), not a silent "partial success".
      if report.failed.length() > 0 &&
        report.regenerated_count() == 0 &&
        report.manual_preserved.length() == 0 {
        // Per-page failure reasons are appended last, so the LAST warning
        // carries the actionable model cause (the first may be an
        // informational plan note).
        let detail = if report.warnings.length() > 0 {
          report.warnings[report.warnings.length() - 1]
        } else {
          "all model attempts failed"
        }
        outcome = SessionFailed(
          @session.SessionError::UseCase(
            @session.UseCaseError::Spi(@spi.SpiError::Provider(detail)),
          ),
        )
      }
      let visible = visible_warnings(report.warnings, f.verbose)
      if f.json {
        let accepted = report.preserved.length() +
          report.manual_preserved.length() +
          report.regenerated_count()
        io.out(
          generate_finished_json_with_scope(
            report.run_id,
            "update",
            exit_code_of(outcome),
            accepted,
            report.failed.length(),
            report.chunks_built,
            report.partial,
            report.committed_tokens,
            report.committed_cost_cents,
            report.plan.pages.length(),
            report.plan.included_count,
            visible,
            @session.plan_scope_contracted(report.plan),
            @session.plan_listed_packages(report.plan),
          ),
        )
      } else {
        print_incremental_update_summary(report, io, elapsed_now())
      }
      print_warnings(report.warnings, f.verbose, io)
      if f.verbose {
        emit_sensitive_verbose_line(
          @session.incremental_sensitive_scan(report),
          io,
        )
      }
      outcome
    }
  }
}
