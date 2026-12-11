// `update` use case: incremental regeneration driven by core:change.
//
// Pipeline (architecture §6.2):
//   current snapshot + graph -> [optional GitAccess::compare hint]
//   -> core:change.compute_changes (manifest / fingerprint is the authority;
//      git diff is only a candidate hint, §6.2 rule 1)
//   -> if no_change: no-op (zero model calls, publish stays Idle)
//   -> plan current snapshot -> drive the DAG, regenerating ONLY invalidated
//      pages; unchanged pages are marked settled and carried forward
//   -> publish (state last) + report.
//
// Budget discipline (§8.1) and cancellation propagation are identical to
// `generate`: every regenerated page reserves worst-case budget before the
// model call and settles actuals (or cancels the reserve on error / cancel).
// Provider retries are driven by `retry.mbt` outside the reservation, so every
// attempt is its own reserve -> settle/cancel cycle (retries are charged to the
// same repository budget).

// ---------------------------------------------------------------------------
// Public entry point
// ---------------------------------------------------------------------------

///|
/// Run an incremental wiki update. Only pages invalidated by
/// `core:change.compute_changes` are regenerated; every other planned page is
/// carried forward untouched (marked settled, no model call).
/// `options.base.dry_run` returns the change report + plan without any model
/// call and without advancing the publish transaction (phase stays `Idle`).
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  E,
] update(
  services : Services[G, M, E, P],
  options : UpdateOptions,
  cancel : C,
) -> Result[UpdateReport, UseCaseError] {
  let base = options.base
  if base.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  emit_progress(
    services.progress,
    run_event("update.start", base.run_id, 0, "snapshot"),
  )

  // 1. Current snapshot (canonical authority, built the same way as generate).
  let handle = match
    services.git.prepare(base.source, base.inventory_policy, cancel) {
    Ok(h) => h
    Err(e) => return Err(from_spi(e))
  }
  let raw = match collect_raw_files(services.git, handle, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let snapshot = match
    build_canonical_snapshot(
      handle,
      base.source,
      base.inventory_policy.policy_hash(),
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

  // 3. Optional compare hint. A SpiError here is fatal (a broken provider must
  // not silently degrade); the returned candidates are informational only —
  // compute_changes below is the authority.
  match options.previous_handle {
    None => ()
    Some(prev) =>
      match services.git.compare(prev, handle) {
        Ok(_) => ()
        Err(e) => return Err(from_spi(e))
      }
  }

  // 4. compute_changes is the incremental authority (manifest / fingerprint).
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
  let no_change = change_report.no_change()

  // 5. Plan the current snapshot (needed for the DAG and the report even on a
  //    no-op / dry-run).
  let budget_limit = @plan.BudgetLimit::make(
    base.budget.max_tokens(),
    base.budget.max_cost_cents(),
    10000,
  )
  let plan_input = @plan.PlanInput::make(
    snapshot,
    graph,
    base.scope,
    budget_limit,
    base.model_name,
  )
  let plan_result = @plan.plan(
    plan_input,
    base.bytes_per_token,
    base.price_per_1k,
  )
  let cost_capped = match plan_result.outcome() {
    @plan.PlanOutcome::Full => false
    @plan.PlanOutcome::Partial(_) => true
  }

  // 6. no-change / dry-run short-circuit: zero model, no publish advancement.
  if no_change || base.dry_run {
    let coverage = match build_coverage(snapshot) {
      Ok(c) => c
      Err(e) => return Err(e)
    }
    return Ok(UpdateReport::{
      run_id: base.run_id,
      snapshot,
      previous_snapshot: options.previous_snapshot,
      change_report,
      plan: plan_result,
      regenerated: [],
      carried_forward: plan_result.included_count(),
      coverage,
      report: None,
      committed_tokens: 0L,
      committed_cost_cents: 0L,
      publish_phase: @runner.PublishPhase::Idle,
      partial: cost_capped,
      no_change,
      chunks_built: 0,
      warnings: [],
    })
  }

  // 7. Invalidated page-id set: everything outside it is carried forward.
  let invalidated = invalidated_ids(change_report)

  // 8. Budget ledger + retrieval side-product + evidence / context.
  let ledger = @runner.BudgetLedger::make(base.budget)
  let (chunks, _index) = match
    build_chunks_and_index(services.git, handle, snapshot, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let evidence = match build_evidence(chunks) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let ctx_pack = match build_context_pack(chunks) {
    Ok(v) => v
    Err(e) => return Err(e)
  }

  // 9. Build the runner DAG from the full current plan behind the write lock.
  let scheduler = match @runner.Scheduler::make(base.run_id, 1024) {
    Ok(s) => s
    Err(e) => return Err(from_runner(e))
  }
  match scheduler.lock().acquire() {
    Err(e) => return Err(from_runner(e))
    Ok(_) => ()
  }
  match scheduler.build_from_plan(plan_result) {
    Err(e) => return Err(from_runner(e))
    Ok(_) => ()
  }
  scheduler.lock().release()
  let plan_by_node = build_plan_index(plan_result)

  // 10. Drive the DAG: non-invalidated pages are marked settled (carried
  //     forward, no model call); only invalidated pages run the model attempt.
  let regenerated : Array[GeneratedPage] = []
  let warnings : Array[String] = []
  let mut carried : Int32 = 0
  let mut total_input : Int64 = 0L
  let mut total_output : Int64 = 0L
  let mut cancelled_run = false
  // Shared run-event sequence counter (see generate.mbt for the rationale).
  let seq : Array[Int32] = [1]
  let retry_policy = @runner.RetryPolicy::default()
  while !scheduler.dag().is_complete() && !cancelled_run {
    if cancel.is_cancelled() {
      scheduler.dag().cancel_all()
      cancelled_run = true
      break
    }
    let ready = scheduler.refresh()
    if ready.length() == 0 {
      // Remaining pages are blocked by failed/cancelled predecessors.
      break
    }
    for node_id in ready {
      if cancel.is_cancelled() {
        scheduler.dag().cancel_all()
        cancelled_run = true
        break
      }
      let page_plan = match plan_by_node.get(node_id.id()) {
        Some(p) => p
        None => {
          warnings.push("unknown node: " + node_id.id())
          let _ = scheduler.dag().cancel_node(node_id)
          continue
        }
      }
      let root_str = page_plan.package_root().to_string()
      if !id_in(invalidated, root_str) {
        // Up to date: carry forward without a model call.
        match scheduler.dag().mark_settled(node_id) {
          Err(e) => return Err(from_runner(e))
          Ok(_) => ()
        }
        carried = carried + 1
        continue
      }
      // Reserve ids are unique per *attempt* (the retry helper appends
      // `:attempt-<n>` and issues a fresh reserve/settle per attempt).
      let reserve_id_base = base.run_id + ":" + node_id.id()
      let request = match build_model_request(base, page_plan, ctx_pack) {
        Ok(r) => r
        Err(e) => return Err(e)
      }
      let attempt = model_attempt_with_retry(
        services,
        retry_policy,
        ledger,
        request,
        reserve_id_base,
        page_plan.token_estimate(),
        page_plan.cost_estimate_cents(),
        base.price_per_1k,
        base.run_id,
        root_str,
        seq,
        cancel,
      )
      match attempt {
        Err(Cancelled) => {
          scheduler.dag().cancel_all()
          cancelled_run = true
          break
        }
        Err(BudgetExhausted(msg)) => {
          let _ = scheduler.dag().cancel_node(node_id)
          warnings.push("budget exhausted: " + node_id.id() + " (" + msg + ")")
          regenerated.push(failed_page(page_plan, "budget exhausted"))
          seq[0] = seq[0] + 1
          continue
        }
        Err(e) => {
          let _ = scheduler.dag().cancel_node(node_id)
          let msg = e.message()
          warnings.push(root_str + ": " + msg)
          regenerated.push(failed_page(page_plan, msg))
          seq[0] = seq[0] + 1
          continue
        }
        Ok(resp) => {
          total_input = total_input + resp.usage().input_tokens().to_int64()
          total_output = total_output + resp.usage().output_tokens().to_int64()
          let (markdown, val_ok) = process_page_output(
            resp.text(),
            snapshot,
            evidence,
            base,
            page_plan,
          )
          let fingerprint = @context.stable_hash(markdown)
          regenerated.push(GeneratedPage::{
            page_id: root_str,
            package_root: root_str,
            markdown,
            fingerprint,
            validation_ok: val_ok,
            success: true,
          })
          match scheduler.dag().mark_settled(node_id) {
            Err(e) => return Err(from_runner(e))
            Ok(_) => ()
          }
          emit_progress(
            services.progress,
            run_event("update.page.done", base.run_id, seq[0], root_str),
          )
          seq[0] = seq[0] + 1
        }
      }
    }
  }

  let failed_count = count_failures(regenerated)
  let partial = cancelled_run || failed_count > 0 || cost_capped

  // 11. Coverage.
  let coverage = match build_coverage(snapshot) {
    Ok(c) => c
    Err(e) => return Err(e)
  }

  // 12. Publish (state last). Only advance the transaction when at least one
  //     page was regenerated successfully — emit_artifacts rejects an empty
  //     artifact set, and state must never commit an empty run.
  //
  //     The *real* spending ledger is handed to the transaction: per the
  //     [ICR] app:runner@v1 BudgetLedger::is_idle 契约过严裁决, `is_idle`
  //     means "no pending reserves", so settled spend no longer blocks
  //     StateCommitted. The no-in-flight-budget guard (`pending_count() == 0`)
  //     is preserved and commit_state re-checks it.
  let mut publish_phase = @runner.PublishPhase::Idle
  let success_count = regenerated.length() - failed_count
  if success_count == 0 {
    if !cancelled_run {
      warnings.push("update: no pages regenerated; publish skipped")
    }
  } else {
    let publish = @runner.PublishTransaction::start(base.run_id, ledger)
    for p in regenerated {
      if p.success {
        match publish.add_artifact(p.page_id) {
          Err(e) => return Err(from_runner(e))
          Ok(_) => ()
        }
      }
    }
    match publish.emit_artifacts() {
      Err(e) => return Err(from_runner(e))
      Ok(_) => ()
    }
    let manifest_blob = "manifest:" + snapshot.snapshot_id()
    let report_blob = "report:" + base.run_id
    match publish.bind_manifest_and_report(manifest_blob, report_blob) {
      Err(e) => return Err(from_runner(e))
      Ok(_) => ()
    }
    if ledger.pending_count() != 0 {
      let _ = publish.partial_publish("budget reserves pending at commit")
      warnings.push("publish: partial (pending reserves)")
    } else {
      match publish.commit_state() {
        Ok(_) => ()
        Err(_) => {
          let _ = publish.partial_publish("ledger not idle at commit")
          warnings.push("publish: partial (ledger not idle)")
        }
      }
    }
    publish_phase = publish.phase()
  }

  // 13. Reporting.
  let report = match
    build_update_report(
      base, snapshot, change_report, plan_result, regenerated, coverage, ledger,
      warnings, total_input, total_output, partial, cost_capped,
    ) {
    Ok(r) => r
    Err(e) => return Err(e)
  }

  Ok(UpdateReport::{
    run_id: base.run_id,
    snapshot,
    previous_snapshot: options.previous_snapshot,
    change_report,
    plan: plan_result,
    regenerated,
    carried_forward: carried,
    coverage,
    report: Some(report),
    committed_tokens: ledger.committed_tokens(),
    committed_cost_cents: ledger.committed_cost_cents(),
    publish_phase,
    partial,
    no_change,
    chunks_built: chunks.length(),
    warnings,
  })
}

// ---------------------------------------------------------------------------
// Internal helpers (package-private)
// ---------------------------------------------------------------------------

///|
/// Collect the invalidated page ids from a change report (linear set — L0
/// plans are small).
fn invalidated_ids(report : @change.ChangeReport) -> Array[String] {
  let out : Array[String] = []
  for inv in report.invalidations() {
    out.push(inv.page_id())
  }
  out
}

///|
/// Linear membership test for the invalidated id set.
fn id_in(set : Array[String], id : String) -> Bool {
  for s in set {
    if s == id {
      return true
    }
  }
  false
}

///|
/// Assemble the reporting Report for an update run. The page report reflects
/// the delta: planned = invalidated pages, written = regenerated successes,
/// failed = regenerated failures (unchanged pages are not reported as planned).
fn build_update_report(
  base : GenerateOptions,
  snapshot : @model.Snapshot,
  change_report : @change.ChangeReport,
  plan_result : @plan.PlanResult,
  regenerated : Array[GeneratedPage],
  coverage : @reporting.CoverageSummary,
  ledger : @runner.BudgetLedger,
  warnings : Array[String],
  total_input : Int64,
  total_output : Int64,
  partial : Bool,
  cost_capped : Bool,
) -> Result[@reporting.Report, UseCaseError] {
  let planned : Array[String] = []
  for inv in change_report.invalidations() {
    planned.push(inv.page_id())
  }
  let written : Array[String] = []
  let failed : Array[String] = []
  for p in regenerated {
    if p.success {
      written.push(p.page_id)
    } else {
      failed.push(p.page_id)
    }
  }
  let page_report = match
    @reporting.PageReport::make(planned, written, failed) {
    Ok(r) => r
    Err(e) => return Err(from_reporting(e))
  }
  let phases = match @reporting.PhaseTiming::make("update", 0L) {
    Ok(p) => [p]
    Err(e) => return Err(from_reporting(e))
  }
  let cost_micros = ledger.committed_cost_cents() * 10000L
  let usage = match
    @reporting.Usage::make(total_input, total_output, cost_micros) {
    Ok(u) => u
    Err(e) => return Err(from_reporting(e))
  }
  let validation = @reporting.ValidationSummary::empty()
  let coverage_input = @reporting.CoverageInput::make(
    coverage.analyzed_paths().to_owned(),
    [],
  )
  let report_input = match
    @reporting.ReportInput::make(
      "moonwiki-m1",
      base.model_name,
      base.provider,
      base.language,
      base.generated_at,
      base.run_id,
      page_report,
      phases,
      usage,
      validation,
      coverage_input,
      warnings,
      [],
      cost_capped,
      partial,
    ) {
    Ok(i) => i
    Err(e) => return Err(from_reporting(e))
  }
  // `plan_result` is unused here but kept explicit for call-site clarity; the
  // report is derived from the run outcome, not the raw plan.
  let _ = plan_result
  match @reporting.Report::make(report_input, snapshot) {
    Ok(r) => Ok(r)
    Err(e) => Err(from_reporting(e))
  }
}
