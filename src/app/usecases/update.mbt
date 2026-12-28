///|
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
  if base.output_format is @document.OutputFormat::Markdown {
    return Err(InvalidInput(markdown_output_format_rejection()))
  }
  emit_progress(
    services.progress,
    run_event("update.start", base.run_id, 0, "snapshot"),
  )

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
    canonical_snapshot_for_services(
      services,
      handle,
      base.source,
      base.inventory_policy,
      raw,
    ) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  match link_resolver_for(base, snapshot) {
    Ok(_) => ()
    Err(message) => return Err(InvalidInput(message))
  }

  let manifests = match
    collect_manifest_texts(services.git, handle, snapshot, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let graph = match build_graph(snapshot, manifests) {
    Ok(g) => g
    Err(e) => return Err(e)
  }

  let warnings : Array[String] = []
  match options.previous_handle {
    None => ()
    Some(prev) =>
      match services.git.compare(prev, handle) {
        Ok(_) => ()
        Err(e) =>
          warnings.push(
            "git compare hint unavailable (" +
            e.message() +
            "); using manifest/fingerprint comparison",
          )
      }
  }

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

  let ledger = @runner.BudgetLedger::make(base.budget)
  let seq : Array[Int32] = [1]
  let planned = match
    plan_for_run(
      services,
      base,
      snapshot,
      graph,
      ledger,
      @runner.RetryPolicy::default(),
      base.run_id,
      seq,
      warnings,
      cancel,
      !(no_change || base.dry_run),
    ) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let plan_result = planned.plan_result
  match reject_plan_path_conflict(plan_result) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let plan_shrunk = match plan_result.outcome() {
    @plan.PlanOutcome::Full => false
    @plan.PlanOutcome::Partial(_) => true
  }
  let cost_capped_plan = plan_result.token_or_cost_capped()
  for w in @plan.page_count_warnings(plan_result) {
    warnings.push(w)
  }
  for w in @plan.doc_tree_warnings(plan_result) {
    warnings.push(w)
  }
  for w in @plan.package_visibility_warnings(plan_result) {
    warnings.push(w)
  }
  for w in @plan.scope_contraction_warnings(plan_result) {
    warnings.push(w)
  }

  if no_change || base.dry_run {
    let coverage = match build_coverage(snapshot, [], [], [], [], []) {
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
      partial: plan_shrunk,
      no_change,
      chunks_built: 0,
      warnings,
      output_format: base.output_format,
      skipped_files: 0,
      skipped_reasons: [],
      editorial_plan: if base.dry_run {
        None
      } else {
        planned.editorial_plan
      },
      index_materialization: None,
      generation_summary: None,
    })
  }

  let invalidated = invalidated_ids(change_report)

  let (chunks, skipped_chunks) = match
    read_chunks_tracked(services.git, handle, snapshot, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let (symbol_summary, graph_analyzed_paths) = match
    symbol_summary_of(chunks, snapshot, skipped_chunks) {
    Ok((value, paths)) => (Some(value), paths)
    Err(e) => return Err(e)
  }
  let evidence = match build_evidence(chunks) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let bm25 = build_bm25_index(chunks)
  let index_materialization = build_index_materialization(
    snapshot,
    base.source,
    base.inventory_policy,
    chunks,
    bm25,
    skipped_chunks,
  )
  let context_cache = build_context_cache(plan_result, chunks, snapshot)
  let (page_contexts, sensitive_stats) = match
    build_page_contexts(
      plan_result,
      context_cache,
      chunks,
      bm25,
      graph,
      snapshot,
      base.language,
    ) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  emit_sensitive_metrics(
    services.progress,
    "update.metric",
    base.run_id,
    seq,
    sensitive_stats,
  )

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

  let regenerated : Array[GeneratedPage] = []
  let analyzed_paths : Array[@model.RepoPath] = []
  let documented_paths : Array[@model.RepoPath] = []
  let citation_pages : Array[@reporting.CitationPageMetrics] = []
  let citation_gate_pages : Array[@reporting.CitationGatePage] = []
  let slot_fallback_ids : Array[String] = []
  let hybrid_state = HybridDegradeState::make()
  let mut deterministic_blocks_total : Int64 = 0L
  let mut model_blocks_total : Int64 = 0L
  let mut carried : Int32 = 0
  let mut total_input : Int64 = planned.input_tokens
  let mut total_output : Int64 = planned.output_tokens
  let mut cancelled_run = false
  let mut runtime_budget_capped = false
  let breaker = ModelCircuitBreaker::make()
  let retry_policy = @runner.RetryPolicy::default()
  let module_summaries : Array[(String, String)] = []
  let architecture_summaries : Array[(String, String)] = []
  let concurrency_limit = effective_page_concurrency(base)
  let concurrency_enabled = page_concurrency_enabled(services, base)
  let prefetched_attempts : Map[String, PrefetchedAttempt] = Map([])
  while !scheduler.dag().is_complete() && !cancelled_run {
    if cancel.is_cancelled() {
      scheduler.dag().cancel_all()
      cancelled_run = true
      break
    }
    let ready = scheduler.refresh()
    ready.sort_by(fn(a : @runner.NodeId, b : @runner.NodeId) -> Int32 {
      let ra = match plan_by_node.get(a.id()) {
        Some(p) => synthesis_rank(p)
        None => 0
      }
      let rb = match plan_by_node.get(b.id()) {
        Some(p) => synthesis_rank(p)
        None => 0
      }
      if ra < rb {
        return -1
      }
      if ra > rb {
        return 1
      }
      let sa = a.id()
      let sb = b.id()
      if sa < sb {
        return -1
      }
      if sa > sb {
        return 1
      }
      0
    })
    if ready.length() == 0 {
      break
    }
    let mut ready_idx = 0
    while ready_idx < ready.length() {
      let node_id = ready[ready_idx]
      if concurrency_enabled && !prefetched_attempts.contains(node_id.id()) {
        let candidates : Array[LlmPrefetchCandidate] = []
        match plan_by_node.get(node_id.id()) {
          Some(start_plan) => {
            let start_rank = synthesis_rank(start_plan)
            let mut scan = ready_idx
            let mut keep_scanning = true
            while scan < ready.length() &&
                  candidates.length() < concurrency_limit &&
                  keep_scanning {
              let scan_node = ready[scan]
              match plan_by_node.get(scan_node.id()) {
                Some(scan_plan) =>
                  if synthesis_rank(scan_plan) != start_rank ||
                    scan_plan.is_other_modules_index() ||
                    breaker.is_open() ||
                    cancel.is_cancelled() ||
                    prefetched_attempts.contains(scan_node.id()) ||
                    !id_in(invalidated, scan_plan.page_identity()) {
                    keep_scanning = false
                  } else {
                    let identity = scan_plan.page_identity()
                    match page_contexts.get(identity) {
                      Some(scan_ctx) => {
                        let phase = phase_context_for_page(
                          scan_plan, module_summaries, architecture_summaries, graph,
                        )
                        candidates.push(LlmPrefetchCandidate::{
                          key: scan_node.id(),
                          reserve_base: base.run_id + ":" + scan_node.id(),
                          page_plan: scan_plan,
                          pack: scan_ctx.pack,
                          phase_context: phase,
                        })
                      }
                      None => keep_scanning = false
                    }
                  }
                None => keep_scanning = false
              }
              scan = scan + 1
            }
          }
          None => ()
        }
        if candidates.length() > 0 {
          let batch = prefetch_llm_batch(
            services, base, ledger, candidates, concurrency_limit, cancel,
          )
          for entry in batch.to_array() {
            prefetched_attempts.set(entry.0, entry.1)
          }
        }
      }
      ready_idx = ready_idx + 1
      if cancel.is_cancelled() {
        scheduler.dag().cancel_all()
        cancelled_run = true
        break
      }
      let page_plan = match plan_by_node.get(node_id.id()) {
        Some(p) => p
        None => {
          warnings.push("unknown node: " + node_id.id())
          emit_progress(
            services.progress,
            run_event(
              "page.failed",
              base.run_id,
              seq[0],
              canonical_page_id(node_id.id()),
            ),
          )
          seq[0] = seq[0] + 1
          let _ = scheduler.dag().mark_settled(node_id)
          continue
        }
      }
      let root_str = page_plan.package_root().to_string()
      let page_identity = page_plan.page_identity()
      if !id_in(invalidated, page_identity) {
        match scheduler.dag().mark_settled(node_id) {
          Err(e) => return Err(from_runner(e))
          Ok(_) => ()
        }
        carried = carried + 1
        continue
      }
      let page_ctx = match page_contexts.get(page_identity) {
        Some(value) => value
        None =>
          return Err(
            InvalidInput("missing context for planned page: " + page_identity),
          )
      }
      for note in page_ctx.diagram_warnings {
        warnings.push(page_label(page_plan) + ": " + note)
      }
      if page_plan.is_other_modules_index() {
        emit_progress(
          services.progress,
          run_event("page.start", base.run_id, seq[0], page_identity),
        )
        seq[0] = seq[0] + 1
        match
          process_other_modules_page(
            page_plan, page_ctx, plan_result, snapshot, evidence, base,
          ) {
          Err(reason) => {
            let _ = scheduler.dag().mark_settled(node_id)
            warnings.push(
              page_label(page_plan) +
              ": synthetic index output withheld (" +
              reason +
              ")",
            )
            regenerated.push(
              failed_page(page_plan, "output withheld: " + reason),
            )
            emit_progress(
              services.progress,
              run_event("page.failed", base.run_id, seq[0], page_identity),
            )
            seq[0] = seq[0] + 1
            continue
          }
          Ok((page_evidence, processed)) => {
            for note in processed.output_warnings {
              warnings.push(page_label(page_plan) + ": " + note)
            }
            if !processed.validation_ok {
              let _ = scheduler.dag().mark_settled(node_id)
              warnings.push(
                page_label(page_plan) +
                ": synthetic index output withheld (validation-failed)" +
                blocking_validation_diagnostic(processed.validation_items),
              )
              regenerated.push(failed_validation_page(page_plan, processed))
              emit_progress(
                services.progress,
                run_event("page.failed", base.run_id, seq[0], page_identity),
              )
              seq[0] = seq[0] + 1
              continue
            }
            let fingerprint = @context.stable_hash(processed.markdown)
            regenerated.push(GeneratedPage::{
              page_id: page_identity,
              package_root: root_str,
              markdown: processed.markdown,
              fingerprint,
              validation_ok: processed.validation_ok,
              success: true,
              ir_json: processed.ir_json,
              evidence_ids: page_ctx.evidence_ids.copy(),
              evidence_top_k: page_ctx.top_k,
              evidence_budget_chars: page_ctx.budget_chars,
              validation_items: processed.validation_items,
              links_checked: processed.links_checked,
              references_checked: processed.references_checked,
              mermaid_checked: processed.mermaid_checked,
              frontmatter_checked: processed.frontmatter_checked,
              contract_checked: processed.contract_checked,
              compact_min_chars: processed.compact_min_chars,
            })
            for evidence_path in page_ctx.evidence_paths {
              push_source_if_new(analyzed_paths, evidence_path)
            }
            for source in processed.cited_sources {
              push_source_if_new(documented_paths, source)
            }
            match processed.citation_metrics {
              Some(metrics) => {
                citation_pages.push(metrics)
                match
                  citation_gate_page_of(
                    page_identity,
                    page_plan.doc_kind(),
                    page_evidence,
                    metrics,
                  ) {
                  Ok(gate_page) => citation_gate_pages.push(gate_page)
                  Err(e) => return Err(e)
                }
              }
              None => ()
            }
            match scheduler.dag().mark_settled(node_id) {
              Err(e) => return Err(from_runner(e))
              Ok(_) => ()
            }
            emit_progress(
              services.progress,
              run_event("update.page.done", base.run_id, seq[0], page_identity),
            )
            seq[0] = seq[0] + 1
            continue
          }
        }
      }
      if breaker.is_open() && !prefetched_attempts.contains(node_id.id()) {
        let _ = scheduler.dag().mark_settled(node_id)
        regenerated.push(
          failed_page(page_plan, "skipped: model circuit breaker open"),
        )
        breaker.on_skipped_page()
        emit_progress(
          services.progress,
          run_event("page.failed", base.run_id, seq[0], page_identity),
        )
        seq[0] = seq[0] + 1
        continue
      }
      let reserve_id_base = base.run_id + ":" + node_id.id()
      let phase_context = phase_context_for_page(
        page_plan, module_summaries, architecture_summaries, graph,
      )
      let page_evidence = page_scoped_evidence(evidence, page_ctx)
      let diagram_source = structure_diagram_for_page(
        graph, context_cache, page_plan, plan_result,
      )
      emit_progress(
        services.progress,
        run_event("page.start", base.run_id, seq[0], page_identity),
      )
      seq[0] = seq[0] + 1
      let hybrid_enabled = hybrid_auto_degrade_check(
        hybrid_state,
        base,
        page_plan.doc_kind(),
        warnings,
      )
      let run = dispatch_page_run(
        services,
        retry_policy,
        ledger,
        base,
        page_plan,
        page_ctx.pack,
        phase_context,
        snapshot,
        page_evidence,
        page_ctx.available_sources,
        diagram_source,
        page_ctx.system_diagram,
        graph,
        hybrid_enabled,
        reserve_id_base,
        seq,
        warnings,
        cancel,
        prefetched_attempts.get(node_id.id()),
      )
      if hybrid_enabled {
        hybrid_degrade_record(hybrid_state, run.outcome)
      }
      total_input = total_input + run.input_tokens
      total_output = total_output + run.output_tokens
      let processed = match run.outcome {
        PageAccepted(value) => value
        PageSlotFallback(value, fallback_slots, reason) => {
          warnings.push(
            page_label(page_plan) +
            ": slot_fallback (" +
            reason +
            "; slots=" +
            fallback_slots.join(",") +
            ")",
          )
          push_unique(slot_fallback_ids, page_identity)
          value
        }
        PageCancelled => {
          scheduler.dag().cancel_all()
          cancelled_run = true
          break
        }
        PageBudgetExhausted(msg) => {
          runtime_budget_capped = true
          let _ = scheduler.dag().mark_settled(node_id)
          breaker.on_non_infrastructure()
          warnings.push("budget exhausted: " + node_id.id() + " (" + msg + ")")
          regenerated.push(failed_page(page_plan, "budget exhausted"))
          emit_progress(
            services.progress,
            run_event("page.failed", base.run_id, seq[0], page_identity),
          )
          seq[0] = seq[0] + 1
          continue
        }
        PageModelFailed(msg, category) => {
          let _ = scheduler.dag().mark_settled(node_id)
          warnings.push(root_str + ": " + msg)
          regenerated.push(failed_page(page_plan, msg))
          breaker.on_model_failure(category)
          emit_progress(
            services.progress,
            run_event("page.failed", base.run_id, seq[0], page_identity),
          )
          seq[0] = seq[0] + 1
          continue
        }
        PageWithheld(reason, processed_opt) => {
          let _ = scheduler.dag().mark_settled(node_id)
          breaker.on_non_infrastructure()
          match processed_opt {
            Some(processed) => {
              warnings.push(
                page_label(page_plan) +
                ": model output withheld (validation-failed)" +
                blocking_validation_diagnostic(processed.validation_items),
              )
              regenerated.push(failed_validation_page(page_plan, processed))
            }
            None => {
              warnings.push(
                page_label(page_plan) +
                ": model output withheld (" +
                reason +
                ")",
              )
              regenerated.push(
                failed_page(page_plan, "output withheld: " + reason),
              )
            }
          }
          emit_progress(
            services.progress,
            run_event("page.failed", base.run_id, seq[0], page_identity),
          )
          seq[0] = seq[0] + 1
          continue
        }
      }
      breaker.on_accepted_page()
      if !(base.generator is @document.GeneratorMode::Llm) {
        let det_blocks = run.deterministic_blocks
        let model_blocks = if det_blocks == 0 && run.model_blocks == 0 {
          processed_page_block_count(processed)
        } else {
          run.model_blocks
        }
        deterministic_blocks_total = deterministic_blocks_total +
          det_blocks.to_int64()
        model_blocks_total = model_blocks_total + model_blocks.to_int64()
      }
      for note in processed.output_warnings {
        warnings.push(page_label(page_plan) + ": " + note)
      }
      let fingerprint = @context.stable_hash(processed.markdown)
      regenerated.push(GeneratedPage::{
        page_id: page_identity,
        package_root: root_str,
        markdown: processed.markdown,
        fingerprint,
        validation_ok: processed.validation_ok,
        success: true,
        ir_json: processed.ir_json,
        evidence_ids: page_ctx.evidence_ids.copy(),
        evidence_top_k: page_ctx.top_k,
        evidence_budget_chars: page_ctx.budget_chars,
        validation_items: processed.validation_items,
        links_checked: processed.links_checked,
        references_checked: processed.references_checked,
        mermaid_checked: processed.mermaid_checked,
        frontmatter_checked: processed.frontmatter_checked,
        contract_checked: processed.contract_checked,
        compact_min_chars: processed.compact_min_chars,
      })
      let summary = module_page_summary(
        page_plan,
        processed.ir_json,
        page_evidence,
        snapshot,
      )
      match page_plan.doc_kind() {
        @document.DocKind::Overview => ()
        @document.DocKind::Architecture =>
          architecture_summaries.push((page_identity, summary))
        _ => module_summaries.push((page_identity, summary))
      }
      for evidence_path in page_ctx.evidence_paths {
        push_source_if_new(analyzed_paths, evidence_path)
      }
      for source in processed.cited_sources {
        push_source_if_new(documented_paths, source)
      }
      match processed.citation_metrics {
        Some(metrics) => {
          citation_pages.push(metrics)
          match
            citation_gate_page_of(
              page_identity,
              page_plan.doc_kind(),
              page_evidence,
              metrics,
            ) {
            Ok(gate_page) => citation_gate_pages.push(gate_page)
            Err(e) => return Err(e)
          }
        }
        None => ()
      }
      match scheduler.dag().mark_settled(node_id) {
        Err(e) => return Err(from_runner(e))
        Ok(_) => ()
      }
      emit_progress(
        services.progress,
        run_event("update.page.done", base.run_id, seq[0], page_identity),
      )
      seq[0] = seq[0] + 1
    }
  }

  let (response_timeout_ms, connect_timeout_ms) = circuit_breaker_display_timeouts(
    base,
  )
  match
    breaker.aggregate_warning(
      base.model_name,
      response_timeout_ms,
      connect_timeout_ms,
    ) {
    Some(warning) => warnings.push(warning)
    None => ()
  }
  let failed_count = count_failures(regenerated)
  let partial = cancelled_run || failed_count > 0 || plan_shrunk
  let cost_capped = cost_capped_plan || runtime_budget_capped

  let citation_gate = match
    evaluate_citation_gate(
      base.min_source_citation_ratio_bps,
      citation_gate_pages,
    ) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if !citation_gate.passed() {
    if base.strict_quality {
      return Err(citation_gate_failure_error(citation_gate))
    }
    warnings.push(
      "quality warning: " +
      citation_gate.failure_detail() +
      " (published with advisory quality; re-run with --strict-quality to enforce)",
    )
  }

  let indexed_paths = match chunk_paths(chunks) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let coverage = match
    build_coverage(
      snapshot, analyzed_paths, skipped_chunks, indexed_paths, documented_paths,
      graph_analyzed_paths,
    ) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  match coverage_threshold_warning(coverage, base.coverage_warn_below) {
    Some(warning) => warnings.push(warning)
    None => ()
  }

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

  for
    warning in budget_threshold_warnings(
      base.budget,
      ledger.committed_tokens(),
      ledger.committed_cost_cents(),
    ) {
    warnings.push(warning)
  }

  let sensitive_summary = match sensitive_summary_of(sensitive_stats) {
    Ok(value) => Some(value)
    Err(e) => return Err(e)
  }
  let citation_summary = match
    @reporting.CitationQualitySummary::from_pages(citation_pages) {
    Ok(value) => Some(value.with_gate(citation_gate))
    Err(e) => return Err(from_reporting(e))
  }
  let visibility_summary = match package_visibility_summary_of(plan_result) {
    Ok(value) => Some(value)
    Err(e) => return Err(e)
  }
  let slot_fallback_pages = canonical_ids(slot_fallback_ids)
  let mut accepted_regenerated : Int32 = 0
  for p in regenerated {
    if p.success {
      accepted_regenerated = accepted_regenerated + 1
    }
  }
  let failed_regenerated = regenerated.length() - accepted_regenerated
  let generation_summary = match
    generation_summary_for(
      base.generator,
      accepted_regenerated,
      slot_fallback_pages,
      failed_regenerated,
      0,
      deterministic_fact_ratio_bps(
        deterministic_blocks_total,
        deterministic_blocks_total + model_blocks_total,
      ),
    ) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let report = match
    build_update_report(
      base,
      snapshot,
      change_report,
      plan_result,
      regenerated,
      coverage,
      ledger,
      warnings,
      total_input,
      total_output,
      partial,
      cost_capped,
      sensitive_summary,
      citation_summary,
      visibility_summary,
      symbol_summary,
      planned.summary,
      slot_fallback_pages,
      generation_summary,
      reasoning_diagnostics_of(services),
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
    output_format: base.output_format,
    skipped_files: skipped_chunks.length(),
    skipped_reasons: skipped_reason_counts(skipped_chunks),
    editorial_plan: planned.editorial_plan,
    index_materialization,
    generation_summary,
  })
}

///|
fn invalidated_ids(report : @change.ChangeReport) -> Array[String] {
  let out : Array[String] = []
  for inv in report.invalidations() {
    out.push(inv.page_id())
  }
  out
}

///|
fn id_in(set : Array[String], id : String) -> Bool {
  for s in set {
    if s == id {
      return true
    }
  }
  false
}

///|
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
  sensitive_summary : @reporting.SensitiveScanSummary?,
  citation_summary : @reporting.CitationQualitySummary?,
  visibility_summary : @reporting.PackageVisibilitySummary?,
  symbol_summary : @reporting.SymbolSummary?,
  editorial_summary : @reporting.EditorialPlanningSummary?,
  slot_fallback_pages : Array[String],
  generation_summary : @reporting.GenerationSummary?,
  reasoning_diagnostics : @reporting.ReasoningDiagnosticsSummary?,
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
  let outcomes = match page_outcomes_for(planned, written, failed, [], []) {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  let page_report = match page_report.with_page_outcomes(outcomes) {
    Ok(value) => value
    Err(e) => return Err(from_reporting(e))
  }
  let evidence_entries = match page_evidence_for(regenerated) {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  let page_report = match page_report.with_page_evidence(evidence_entries) {
    Ok(value) => value
    Err(e) => return Err(from_reporting(e))
  }
  let page_report = match page_report.with_slot_fallback(slot_fallback_pages) {
    Ok(value) => value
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
  let validation = match validation_summary_from_pages(regenerated) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let coverage_input = match coverage_input_from_summary(coverage) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let report_input = match
    @reporting.ReportInput::make(
      base.tool_version,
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
  let report_input = match attach_pricing_provenance(report_input, base) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let report_input = match sensitive_summary {
    None => report_input
    Some(value) => report_input.with_sensitive_scan(value)
  }
  let report_input = match citation_summary {
    None => report_input
    Some(value) => report_input.with_citation_quality(value)
  }
  let report_input = match visibility_summary {
    None => report_input
    Some(value) => report_input.with_package_visibility(value)
  }
  let report_input = match symbol_summary {
    None => report_input
    Some(value) => report_input.with_symbols(value)
  }
  let report_input = match usage_accounting_of(base, ledger) {
    Ok(value) => report_input.with_usage_accounting(value)
    Err(e) => return Err(e)
  }
  let report_input = match editorial_summary {
    None => report_input
    Some(value) => report_input.with_editorial_planning(value)
  }
  let report_input = match generation_summary {
    None => report_input
    Some(value) => report_input.with_generation(value)
  }
  let report_input = match reasoning_diagnostics {
    None => report_input
    Some(summary) => report_input.with_reasoning_diagnostics(summary)
  }
  let report_input = attach_scope_summary(report_input, plan_result)
  match @reporting.Report::make(report_input, snapshot) {
    Ok(r) => Ok(r)
    Err(e) => Err(from_reporting(e))
  }
}

///|
pub let page_protocol_version : String = @document.OutputFormat::PageJson.protocol_version()

///|
pub let page_index_schema_version : Int32 = 1

///|
pub fn page_kind_token(kind : @plan.PageKind) -> String {
  match kind {
    @plan.PageKind::Architecture => "Architecture"
    @plan.PageKind::Entry => "Entry"
    @plan.PageKind::CorePackage => "CorePackage"
    @plan.PageKind::DependencyPackage => "DependencyPackage"
    @plan.PageKind::ReferencedPackage => "ReferencedPackage"
  }
}

///|
pub fn page_dependency_files(
  snapshot : @model.Snapshot,
  package_root : String,
) -> Array[(@model.RepoPath, String)] {
  let out : Array[(@model.RepoPath, String)] = []
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    if path_under_root(entry.path().to_string(), package_root) {
      out.push((entry.path(), entry.content_hash()))
    }
  }
  out.sort_by(fn(a, b) { a.0.to_string().compare(b.0.to_string()) })
  out
}

///|
pub fn page_generation_fingerprint(
  model_name : String,
  provider : String,
  language : String,
  page_id : String,
  kind_token : String,
  include_reason : String,
  deps : Array[(String, String)],
) -> String {
  let mut payload = "moonwiki-page-fingerprint@1"
  payload = payload + "\u{1E}" + page_protocol_version
  payload = payload + "\u{1E}" + model_name
  payload = payload + "\u{1E}" + provider
  payload = payload + "\u{1E}" + language
  payload = payload + "\u{1E}" + page_id
  payload = payload + "\u{1E}" + kind_token
  payload = payload + "\u{1E}" + include_reason
  for (path, hash) in deps {
    payload = payload + "\u{1F}" + path + "\u{1E}" + hash
  }
  @context.stable_hash(payload)
}

///|
pub fn page_protocol_version_for(format : @document.OutputFormat) -> String {
  format.protocol_version()
}

///|
pub fn page_generation_fingerprint_for(
  format : @document.OutputFormat,
  model_name : String,
  provider : String,
  language : String,
  page_id : String,
  kind_token : String,
  include_reason : String,
  deps : Array[(String, String)],
) -> String {
  page_generation_fingerprint_for_generator(
    format,
    model_name,
    provider,
    language,
    page_id,
    kind_token,
    include_reason,
    deps,
    @document.GeneratorMode::Llm,
  )
}

///|
pub fn page_generation_fingerprint_for_generator(
  format : @document.OutputFormat,
  model_name : String,
  provider : String,
  language : String,
  page_id : String,
  kind_token : String,
  include_reason : String,
  deps : Array[(String, String)],
  generator : @document.GeneratorMode,
) -> String {
  let mut payload = "moonwiki-page-fingerprint@1"
  payload = payload + "\u{1E}" + page_protocol_version_for(format)
  payload = payload + "\u{1E}" + model_name
  payload = payload + "\u{1E}" + provider
  payload = payload + "\u{1E}" + language
  payload = payload + "\u{1E}" + page_id
  payload = payload + "\u{1E}" + kind_token
  payload = payload + "\u{1E}" + include_reason
  for (path, hash) in deps {
    payload = payload + "\u{1F}" + path + "\u{1E}" + hash
  }
  match generator {
    @document.GeneratorMode::Llm => ()
    _ =>
      payload = payload +
        "\u{1E}" +
        generator.to_string() +
        "\u{1E}" +
        slot_schema_version().to_string()
  }
  @context.stable_hash(payload)
}

///|
pub fn plan_structural_hash(plan : @plan.PlanResult) -> String {
  let mut out = "moonwiki-plan@1"
  let outcome_label = match plan.outcome() {
    @plan.PlanOutcome::Full => "full"
    @plan.PlanOutcome::Partial(reason) => "partial:" + reason
  }
  out = out + "\n" + outcome_label
  for page in plan.pages() {
    let excluded = match page.exclude_reason() {
      Some(reason) => reason
      None => ""
    }
    out = out + "\u{1F}"
    out = out + page.package_root().to_string()
    out = out + "\u{1E}" + page_kind_token(page.page_kind())
    out = out + "\u{1E}" + page.priority().to_string()
    out = out + "\u{1E}" + page.token_estimate().to_string()
    out = out + "\u{1E}" + page.cost_estimate_cents().to_string()
    out = out + "\u{1E}" + (if page.included() { "1" } else { "0" })
    out = out + "\u{1E}" + page.include_reason()
    out = out + "\u{1E}" + excluded
    out = out + "\u{1E}" + page.page_identity()
    out = out + "\u{1E}" + page.section_path()
    out = out + "\u{1E}" + page.doc_kind().to_string()
    let parent_text = match page.parent_id() {
      Some(parent) => parent
      None => ""
    }
    out = out + "\u{1E}" + parent_text
    let mut child_text = ""
    for child in page.children() {
      if child_text.length() > 0 {
        child_text = child_text + ","
      }
      child_text = child_text + child
    }
    out = out + "\u{1E}" + child_text
    out = out + "\u{1E}" + page.dag_node_key()
    out = out + "\u{1E}" + (if page.thin() { "1" } else { "0" })
  }
  @context.stable_hash(out)
}

///|
pub fn generation_policy_hash(
  model_name : String,
  provider : String,
  language : String,
) -> String {
  generation_policy_hash_for(
    @document.OutputFormat::PageJson,
    model_name,
    provider,
    language,
  )
}

///|
pub fn generation_policy_hash_for(
  format : @document.OutputFormat,
  model_name : String,
  provider : String,
  language : String,
) -> String {
  generation_policy_hash_for_generator(
    format,
    model_name,
    provider,
    language,
    @document.GeneratorMode::Llm,
  )
}

///|
pub fn generation_policy_hash_for_generator(
  format : @document.OutputFormat,
  model_name : String,
  provider : String,
  language : String,
  generator : @document.GeneratorMode,
) -> String {
  let mut payload = "moonwiki-generation-policy@1" +
    "\n" +
    page_protocol_version_for(format) +
    "\n" +
    page_index_schema_version.to_string() +
    "\n" +
    model_name +
    "\n" +
    provider +
    "\n" +
    language
  match generator {
    @document.GeneratorMode::Llm => ()
    _ =>
      payload = payload +
        "\n" +
        generator.to_string() +
        "\nslot-schema:" +
        slot_schema_version().to_string()
  }
  @context.stable_hash(payload)
}

///|
pub fn slot_schema_version() -> Int32 {
  @facts.SLOT_SCHEMA_VERSION
}

///|
pub(all) struct IncrementalPageProvenance {
  page_id : String
  deps : Array[(String, String)]
  last_generated_hash : String?
  current_content_hash : String?
  generation_fingerprint : String?
  status_token : String
  source_commit : String?
}

///|
pub fn IncrementalPageProvenance::make(
  page_id : String,
  deps : Array[(String, String)],
  last_generated_hash : String?,
  current_content_hash : String?,
  generation_fingerprint : String?,
  status_token : String,
  source_commit : String?,
) -> IncrementalPageProvenance {
  IncrementalPageProvenance::{
    page_id,
    deps,
    last_generated_hash,
    current_content_hash,
    generation_fingerprint,
    status_token,
    source_commit,
  }
}

///|
pub(all) struct IncrementalUpdateOptions {
  base : GenerateOptions
  previous_pages : Array[IncrementalPageProvenance]
  previous_plan_hash : String?
  previous_complete : Bool
  force : Bool
  scope_changed : Bool
}

///|
pub fn IncrementalUpdateOptions::make(
  base : GenerateOptions,
  previous_pages : Array[IncrementalPageProvenance],
  previous_plan_hash : String?,
  previous_complete : Bool,
  force : Bool,
) -> IncrementalUpdateOptions {
  IncrementalUpdateOptions::{
    base,
    previous_pages,
    previous_plan_hash,
    previous_complete,
    force,
    scope_changed: false,
  }
}

///|
pub fn IncrementalUpdateOptions::with_scope_changed(
  self : IncrementalUpdateOptions,
  value : Bool,
) -> IncrementalUpdateOptions {
  { ..self, scope_changed: value, }
}

///|
pub(all) struct UpdatePageOutcome {
  page_id : String
  status_token : String
  last_generated_hash : String?
  observed_hash : String?
  generation_fingerprint : String?
  deps : Array[(String, String)]
  source_commit : String?
}

///|
pub(all) struct IncrementalUpdateReport {
  run_id : String
  snapshot : @model.Snapshot
  plan : @plan.PlanResult
  included : Array[String]
  regenerated : Array[GeneratedPage]
  preserved : Array[String]
  manual_preserved : Array[String]
  failed : Array[String]
  orphans : Array[String]
  page_outcomes : Array[UpdatePageOutcome]
  change_report : @change.ChangeReport
  coverage : @reporting.CoverageSummary
  report : @reporting.Report?
  committed_tokens : Int64
  committed_cost_cents : Int64
  publish_phase : @runner.PublishPhase
  partial : Bool
  no_change : Bool
  chunks_built : Int32
  warnings : Array[String]
  output_format : @document.OutputFormat
  skipped_files : Int32
  skipped_reasons : Array[(String, Int32)]
  editorial_plan : @plan.EditorialPlan?
  index_materialization : IndexMaterialization?
  generation_summary : @reporting.GenerationSummary?
}

///|
pub fn IncrementalUpdateReport::regenerated_count(
  self : IncrementalUpdateReport,
) -> Int32 {
  let mut n : Int32 = 0
  for page in self.regenerated {
    if page.success {
      n = n + 1
    }
  }
  n
}

///|
fn id_in_array(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
fn find_provenance(
  pages : Array[IncrementalPageProvenance],
  page_id : String,
) -> IncrementalPageProvenance? {
  for page in pages {
    if page.page_id == page_id {
      return Some(page)
    }
  }
  None
}

///|
priv struct IncrementalPageInfo {
  page_id : String
  package_root : String
  deps : Array[(@model.RepoPath, String)]
  fingerprint : String
  split_related : Bool
}

///|
fn info_split_related(
  plan_result : @plan.PlanResult,
  page : @plan.PagePlan,
) -> Bool {
  page.is_split_child() || page.has_split_children(plan_result)
}

///|
fn dep_strings(
  deps : Array[(@model.RepoPath, String)],
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for (path, hash) in deps {
    out.push((path.to_string(), hash))
  }
  out
}

///|
fn current_page_infos(
  plan_result : @plan.PlanResult,
  snapshot : @model.Snapshot,
  base : GenerateOptions,
) -> Array[IncrementalPageInfo] {
  let out : Array[IncrementalPageInfo] = []
  for page in plan_result.pages() {
    if !page.included() {
      continue
    }
    let root = page.package_root().to_string()
    let page_id = page.page_identity()
    let deps = page_scoped_dependency_files(snapshot, plan_result, page)
    let fingerprint = page_generation_fingerprint_for_generator(
      base.output_format,
      base.model_name,
      base.provider,
      base.language,
      page_id,
      page_kind_token(page.page_kind()),
      page.include_reason(),
      dep_strings(deps),
      base.generator,
    )
    out.push(IncrementalPageInfo::{
      page_id,
      package_root: root,
      deps,
      fingerprint,
      split_related: info_split_related(plan_result, page),
    })
  }
  out
}

///|
fn build_previous_snapshot(
  current : @model.Snapshot,
  previous : Array[IncrementalPageProvenance],
  planned_roots : Array[String],
) -> Result[@model.Snapshot, UseCaseError] {
  let dep_paths : Array[String] = []
  let dep_hashes : Array[String] = []
  for prov in previous {
    for (path, hash) in prov.deps {
      let mut found = false
      let mut i = 0
      while i < dep_paths.length() {
        if dep_paths[i] == path {
          found = true
          if dep_hashes[i] != hash {
            return Err(
              InvalidInput(
                "workspace state records conflicting content hashes for dependency " +
                path,
              ),
            )
          }
        }
        i = i + 1
      }
      if !found {
        dep_paths.push(path)
        dep_hashes.push(hash)
      }
    }
  }
  let entries : Array[@model.FileEntry] = []
  for entry in current.entries() {
    let path = entry.path().to_string()
    let mut recorded : String? = None
    let mut i = 0
    while i < dep_paths.length() {
      if dep_paths[i] == path {
        recorded = Some(dep_hashes[i])
      }
      i = i + 1
    }
    match recorded {
      Some(hash) =>
        if hash == entry.content_hash() {
          entries.push(entry)
        } else {
          match
            @model.FileEntry::make(
              entry.path(),
              entry.size(),
              entry.language(),
              entry.kind(),
              hash,
              entry.eligible(),
              entry.skip_reason(),
              entry.sensitivity(),
            ) {
            Ok(made) => entries.push(made)
            Err(e) => return Err(from_model(e))
          }
        }
      None =>
        if !entry.eligible() {
          entries.push(entry)
        } else if under_any_root(path, planned_roots) {
          ()
        } else {
          entries.push(entry)
        }
    }
  }
  for i in 0..<dep_paths.length() {
    let path = dep_paths[i]
    let mut present = false
    for entry in current.entries() {
      if entry.path().to_string() == path {
        present = true
      }
    }
    if !present {
      let repo_path = match @model.RepoPath::parse(path) {
        Ok(p) => p
        Err(e) => return Err(from_model(e))
      }
      match
        @model.FileEntry::make(
          repo_path,
          0,
          "",
          @model.FileKind::Other,
          dep_hashes[i],
          true,
          None,
          @model.Sensitivity::Normal,
        ) {
        Ok(made) => entries.push(made)
        Err(e) => return Err(from_model(e))
      }
    }
  }
  entries.sort_by(fn(a, b) { a.path().compare(b.path()) })
  match
    @model.Snapshot::make(
      "prev:" + current.snapshot_id(),
      current.commit(),
      current.source_kind(),
      current.subdir(),
      current.inventory_policy_hash(),
      current.manifest_hash(),
      entries,
    ) {
    Ok(snapshot) => Ok(snapshot)
    Err(e) => Err(from_model(e))
  }
}

///|
fn under_any_root(path : String, roots : Array[String]) -> Bool {
  for root in roots {
    if path_under_root(path, root) {
      return true
    }
  }
  false
}

///|
fn page_states_from_provenance(
  infos : Array[IncrementalPageInfo],
  previous : Array[IncrementalPageProvenance],
) -> Result[Array[@change.PageState], UseCaseError] {
  let out : Array[@change.PageState] = []
  for info in infos {
    match find_provenance(previous, info.page_id) {
      None => ()
      Some(prov) => {
        let file_paths : Array[@model.RepoPath] = []
        for (path, _hash) in prov.deps {
          match @model.RepoPath::parse(path) {
            Ok(p) => file_paths.push(p)
            Err(e) => return Err(from_model(e))
          }
        }
        let depends_on_packages : Array[@graph.PackagePath] = []
        if !info.split_related {
          let own_package = match @graph.PackagePath::parse(info.package_root) {
            Ok(p) => p
            Err(e) => return Err(from_graph(e))
          }
          depends_on_packages.push(own_package)
        }
        let state = match
          @change.PageState::make(
            info.page_id,
            file_paths,
            depends_on_packages,
            prov.last_generated_hash,
            prov.current_content_hash,
            None,
            None,
            prov.generation_fingerprint,
            Some(info.fingerprint),
          ) {
          Ok(s) => s
          Err(e) => return Err(from_change(e))
        }
        out.push(state)
      }
    }
  }
  Ok(out)
}

///|
fn preserved_outcome(
  info : IncrementalPageInfo,
  prov : IncrementalPageProvenance,
) -> UpdatePageOutcome {
  UpdatePageOutcome::{
    page_id: info.page_id,
    status_token: "generated",
    last_generated_hash: prov.last_generated_hash,
    observed_hash: prov.current_content_hash,
    generation_fingerprint: Some(info.fingerprint),
    deps: dep_strings(info.deps),
    source_commit: prov.source_commit,
  }
}

///|
fn manual_preserved_outcome(
  info : IncrementalPageInfo,
  prov : IncrementalPageProvenance,
) -> UpdatePageOutcome {
  UpdatePageOutcome::{
    page_id: info.page_id,
    status_token: "pending",
    last_generated_hash: prov.last_generated_hash,
    observed_hash: prov.current_content_hash,
    generation_fingerprint: prov.generation_fingerprint,
    deps: dep_strings(info.deps),
    source_commit: prov.source_commit,
  }
}

///|
fn incomplete_outcome(
  page_id : String,
  status_token : String,
  prov : IncrementalPageProvenance?,
) -> UpdatePageOutcome {
  match prov {
    None =>
      UpdatePageOutcome::{
        page_id,
        status_token,
        last_generated_hash: None,
        observed_hash: None,
        generation_fingerprint: None,
        deps: [],
        source_commit: None,
      }
    Some(p) =>
      UpdatePageOutcome::{
        page_id,
        status_token,
        last_generated_hash: p.last_generated_hash,
        observed_hash: p.current_content_hash,
        generation_fingerprint: p.generation_fingerprint,
        deps: p.deps,
        source_commit: p.source_commit,
      }
  }
}

///|
fn scope_changed_state_gate(
  infos : Array[IncrementalPageInfo],
  included : Array[String],
  snapshot : @model.Snapshot,
  previous : Array[IncrementalPageProvenance],
) -> Result[Unit, UseCaseError] {
  if included.length() == 0 {
    return Ok(())
  }
  if previous.length() == 0 {
    return Err(
      InvalidInput(
        "--scope changed requires a trusted existing workspace state (.moonwiki/state.json); run mw generate without --scope changed first",
      ),
    )
  }
  let roots : Array[String] = []
  let known_paths : Array[String] = []
  for info in infos {
    roots.push(info.package_root)
    for (path, _hash) in info.deps {
      let text = path.to_string()
      if !id_in_array(known_paths, text) {
        known_paths.push(text)
      }
    }
  }
  let dep_paths : Array[String] = []
  let mut dep_count = 0
  for prov in previous {
    for (path, _hash) in prov.deps {
      dep_count = dep_count + 1
      if !id_in_array(dep_paths, path) {
        dep_paths.push(path)
      }
    }
  }
  let mut current_has_content = known_paths.length() > 0
  if !current_has_content {
    for entry in snapshot.entries() {
      if entry.eligible() {
        current_has_content = true
        break
      }
    }
  }
  if !current_has_content {
    return Ok(())
  }
  let unmappable = "--scope changed cannot reliably map previous state dependencies; run mw generate --force"
  if dep_count == 0 {
    return Err(InvalidInput(unmappable))
  }
  let mut mapped = false
  for path in dep_paths {
    if id_in_array(known_paths, path) || under_any_root(path, roots) {
      mapped = true
      break
    }
  }
  if !mapped {
    return Err(InvalidInput(unmappable))
  }
  Ok(())
}

///|
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  E,
] update_incremental(
  services : Services[G, M, E, P],
  options : IncrementalUpdateOptions,
  cancel : C,
) -> Result[IncrementalUpdateReport, UseCaseError] {
  let base = options.base
  if base.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  if base.output_format is @document.OutputFormat::Markdown {
    return Err(InvalidInput(markdown_output_format_rejection()))
  }
  emit_progress(
    services.progress,
    run_event("update.start", base.run_id, 0, "snapshot"),
  )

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
    canonical_snapshot_for_services(
      services,
      handle,
      base.source,
      base.inventory_policy,
      raw,
    ) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  match link_resolver_for(base, snapshot) {
    Ok(_) => ()
    Err(message) => return Err(InvalidInput(message))
  }
  let manifests = match
    collect_manifest_texts(services.git, handle, snapshot, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let graph = match build_graph(snapshot, manifests) {
    Ok(g) => g
    Err(e) => return Err(e)
  }
  let ledger = @runner.BudgetLedger::make(base.budget)
  let seq : Array[Int32] = [1]
  let warnings : Array[String] = []
  let planned = match
    plan_for_run(
      services,
      base,
      snapshot,
      graph,
      ledger,
      @runner.RetryPolicy::default(),
      base.run_id,
      seq,
      warnings,
      cancel,
      !base.dry_run,
    ) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let plan_result = planned.plan_result
  match reject_plan_path_conflict(plan_result) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let plan_shrunk = match plan_result.outcome() {
    @plan.PlanOutcome::Full => false
    @plan.PlanOutcome::Partial(_) => true
  }
  let cost_capped_plan = plan_result.token_or_cost_capped()

  let infos = current_page_infos(plan_result, snapshot, base)
  let included : Array[String] = []
  for info in infos {
    included.push(info.page_id)
  }
  if options.scope_changed {
    match
      scope_changed_state_gate(
        infos,
        included,
        snapshot,
        options.previous_pages,
      ) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  let orphans : Array[String] = []
  for prov in options.previous_pages {
    if !id_in_array(included, prov.page_id) {
      orphans.push(prov.page_id)
    }
  }
  let explicit : Array[String] = []
  for info in infos {
    match find_provenance(options.previous_pages, info.page_id) {
      None => explicit.push(info.page_id)
      Some(prov) =>
        if prov.status_token != "generated" {
          explicit.push(info.page_id)
        } else {
          match (prov.last_generated_hash, prov.current_content_hash) {
            (Some(_), None) => explicit.push(info.page_id)
            _ => ()
          }
        }
    }
  }

  let planned_roots : Array[String] = []
  for info in infos {
    planned_roots.push(info.package_root)
  }
  let previous_snapshot = match
    build_previous_snapshot(snapshot, options.previous_pages, planned_roots) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let page_states = match
    page_states_from_provenance(infos, options.previous_pages) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let change_report = match
    @change.compute_changes(previous_snapshot, snapshot, graph, page_states) {
    Ok(r) => r
    Err(e) => return Err(from_change(e))
  }
  let invalidated : Array[String] = []
  for inv in change_report.invalidations() {
    invalidated.push(inv.page_id())
  }
  for id in explicit {
    if !id_in_array(invalidated, id) {
      invalidated.push(id)
    }
  }
  let manual_edited : Array[String] = []
  for state in page_states {
    match state.manual_edit_status() {
      @change.ManualEditStatus::ManualEdit =>
        manual_edited.push(state.page_id())
      _ => ()
    }
  }

  let plan_changed = match options.previous_plan_hash {
    Some(previous_hash) => previous_hash != plan_structural_hash(plan_result)
    None => false
  }
  let no_change = options.previous_complete &&
    change_report.no_change() &&
    invalidated.length() == 0 &&
    explicit.length() == 0 &&
    orphans.length() == 0 &&
    manual_edited.length() == 0
  for w in @plan.page_count_warnings(plan_result) {
    warnings.push(w)
  }
  for w in @plan.doc_tree_warnings(plan_result) {
    warnings.push(w)
  }
  for w in @plan.package_visibility_warnings(plan_result) {
    warnings.push(w)
  }
  for w in @plan.scope_contraction_warnings(plan_result) {
    warnings.push(w)
  }
  if plan_changed && invalidated.length() == 0 && !no_change {
    warnings.push(
      "plan structure changed without a page-content change; invalidation stays manifest/fingerprint based",
    )
  }

  if no_change || base.dry_run {
    let coverage = match build_coverage(snapshot, [], [], [], [], []) {
      Ok(c) => c
      Err(e) => return Err(e)
    }
    let outcomes : Array[UpdatePageOutcome] = []
    let preserved : Array[String] = []
    let manual_preserved_now : Array[String] = []
    for info in infos {
      let page_id = info.page_id
      let prov = find_provenance(options.previous_pages, page_id)
      if !options.force && id_in_array(manual_edited, page_id) {
        match prov {
          Some(p) => outcomes.push(manual_preserved_outcome(info, p))
          None => outcomes.push(incomplete_outcome(page_id, "pending", None))
        }
        manual_preserved_now.push(page_id)
        warnings.push(
          page_id +
          ": manual edit preserved; review required (use --force to overwrite)",
        )
      } else {
        match prov {
          Some(p) =>
            if !id_in_array(invalidated, page_id) {
              outcomes.push(preserved_outcome(info, p))
              preserved.push(page_id)
            } else {
              outcomes.push(incomplete_outcome(page_id, "pending", Some(p)))
            }
          None => outcomes.push(incomplete_outcome(page_id, "pending", None))
        }
      }
    }
    let visibility_summary = match package_visibility_summary_of(plan_result) {
      Ok(value) => Some(value)
      Err(e) => return Err(e)
    }
    let report = match
      build_incremental_report(
        base,
        snapshot,
        change_report,
        plan_result,
        invalidated,
        [],
        preserved,
        manual_preserved_now,
        coverage,
        ledger,
        warnings,
        planned.input_tokens,
        planned.output_tokens,
        plan_shrunk,
        cost_capped_plan,
        no_change,
        None,
        None,
        visibility_summary,
        None,
        planned.summary,
        [],
        None,
        reasoning_diagnostics_of(services),
      ) {
      Ok(r) => r
      Err(e) => return Err(e)
    }
    return Ok(IncrementalUpdateReport::{
      run_id: base.run_id,
      snapshot,
      plan: plan_result,
      included,
      regenerated: [],
      preserved,
      manual_preserved: manual_preserved_now,
      failed: [],
      orphans,
      page_outcomes: outcomes,
      change_report,
      coverage,
      report: Some(report),
      committed_tokens: ledger.committed_tokens(),
      committed_cost_cents: ledger.committed_cost_cents(),
      publish_phase: @runner.PublishPhase::Idle,
      partial: plan_shrunk,
      no_change,
      chunks_built: 0,
      warnings,
      output_format: base.output_format,
      skipped_files: 0,
      skipped_reasons: [],
      editorial_plan: if base.dry_run {
        None
      } else {
        planned.editorial_plan
      },
      index_materialization: None,
      generation_summary: None,
    })
  }

  let (chunks, skipped_chunks) = match
    read_chunks_tracked(services.git, handle, snapshot, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let (symbol_summary, graph_analyzed_paths) = match
    symbol_summary_of(chunks, snapshot, skipped_chunks) {
    Ok((value, paths)) => (Some(value), paths)
    Err(e) => return Err(e)
  }
  let evidence = match build_evidence(chunks) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let bm25 = build_bm25_index(chunks)
  let index_materialization = build_index_materialization(
    snapshot,
    base.source,
    base.inventory_policy,
    chunks,
    bm25,
    skipped_chunks,
  )
  let context_cache = build_context_cache(plan_result, chunks, snapshot)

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

  let regenerated : Array[GeneratedPage] = []
  let analyzed_paths : Array[@model.RepoPath] = []
  let documented_paths : Array[@model.RepoPath] = []
  let citation_pages : Array[@reporting.CitationPageMetrics] = []
  let citation_gate_pages : Array[@reporting.CitationGatePage] = []
  let slot_fallback_ids : Array[String] = []
  let hybrid_state = HybridDegradeState::make()
  let mut deterministic_blocks_total : Int64 = 0L
  let mut model_blocks_total : Int64 = 0L
  let preserved : Array[String] = []
  let manual_preserved : Array[String] = []
  let failed : Array[String] = []
  let outcomes : Array[UpdatePageOutcome] = []
  let mut carried : Int32 = 0
  let mut total_input : Int64 = planned.input_tokens
  let mut total_output : Int64 = planned.output_tokens
  let mut cancelled_run = false
  let mut runtime_budget_capped = false
  let breaker = ModelCircuitBreaker::make()
  let mut sensitive_stats = SensitiveScanStats::{
    total: 0,
    by_kind: [],
    warnings: [],
    files: [],
  }
  let retry_policy = @runner.RetryPolicy::default()
  let module_summaries : Array[(String, String)] = []
  let architecture_summaries : Array[(String, String)] = []
  let concurrency_limit = effective_page_concurrency(base)
  let concurrency_enabled = page_concurrency_enabled(services, base)
  let prefetched_attempts : Map[String, PrefetchedAttempt] = Map([])
  let prefetched_contexts : Map[String, PageContext] = Map([])
  while !scheduler.dag().is_complete() && !cancelled_run {
    if cancel.is_cancelled() {
      scheduler.dag().cancel_all()
      cancelled_run = true
      break
    }
    let ready = scheduler.refresh()
    ready.sort_by(fn(a : @runner.NodeId, b : @runner.NodeId) -> Int32 {
      let ra = match plan_by_node.get(a.id()) {
        Some(p) => synthesis_rank(p)
        None => 0
      }
      let rb = match plan_by_node.get(b.id()) {
        Some(p) => synthesis_rank(p)
        None => 0
      }
      if ra < rb {
        return -1
      }
      if ra > rb {
        return 1
      }
      let sa = a.id()
      let sb = b.id()
      if sa < sb {
        return -1
      }
      if sa > sb {
        return 1
      }
      0
    })
    if ready.length() == 0 {
      break
    }
    let mut ready_idx = 0
    while ready_idx < ready.length() {
      let node_id = ready[ready_idx]
      if concurrency_enabled &&
        !prefetched_attempts.contains(node_id.id()) &&
        !prefetched_contexts.contains(node_id.id()) {
        let candidates : Array[LlmPrefetchCandidate] = []
        match plan_by_node.get(node_id.id()) {
          Some(start_plan) => {
            let start_rank = synthesis_rank(start_plan)
            let mut scan = ready_idx
            let mut keep_scanning = true
            while scan < ready.length() &&
                  candidates.length() < concurrency_limit &&
                  keep_scanning {
              let scan_node = ready[scan]
              match plan_by_node.get(scan_node.id()) {
                Some(scan_plan) => {
                  let scan_id = scan_plan.page_identity()
                  let info_ok = match find_info(infos, scan_id) {
                    Some(_) => true
                    None => false
                  }
                  let manual_blocked = !options.force &&
                    id_in_array(manual_edited, scan_id)
                  if synthesis_rank(scan_plan) != start_rank ||
                    scan_plan.is_other_modules_index() ||
                    breaker.is_open() ||
                    cancel.is_cancelled() ||
                    prefetched_attempts.contains(scan_node.id()) ||
                    prefetched_contexts.contains(scan_node.id()) ||
                    !id_in_array(invalidated, scan_id) ||
                    !info_ok ||
                    manual_blocked {
                    keep_scanning = false
                  } else {
                    match
                      build_page_context(
                        scan_plan,
                        context_cache,
                        chunks,
                        bm25,
                        graph,
                        scan_id,
                        snapshot,
                        plan_result,
                        base.language,
                      ) {
                      Ok(scan_ctx) => {
                        prefetched_contexts.set(scan_node.id(), scan_ctx)
                        let phase = phase_context_for_page(
                          scan_plan, module_summaries, architecture_summaries, graph,
                        )
                        candidates.push(LlmPrefetchCandidate::{
                          key: scan_node.id(),
                          reserve_base: base.run_id + ":" + scan_node.id(),
                          page_plan: scan_plan,
                          pack: scan_ctx.pack,
                          phase_context: phase,
                        })
                      }
                      Err(_) => keep_scanning = false
                    }
                  }
                }
                None => keep_scanning = false
              }
              scan = scan + 1
            }
          }
          None => ()
        }
        if candidates.length() > 0 {
          let batch = prefetch_llm_batch(
            services, base, ledger, candidates, concurrency_limit, cancel,
          )
          for entry in batch.to_array() {
            prefetched_attempts.set(entry.0, entry.1)
          }
        }
      }
      ready_idx = ready_idx + 1
      if cancel.is_cancelled() {
        scheduler.dag().cancel_all()
        cancelled_run = true
        break
      }
      let page_plan = match plan_by_node.get(node_id.id()) {
        Some(p) => p
        None => {
          warnings.push("unknown node: " + node_id.id())
          let _ = scheduler.dag().mark_settled(node_id)
          continue
        }
      }
      let root_str = page_plan.package_root().to_string()
      let page_id = page_plan.page_identity()
      let info = match find_info(infos, page_id) {
        Some(i) => i
        None => {
          warnings.push("unknown page: " + page_id)
          let _ = scheduler.dag().mark_settled(node_id)
          continue
        }
      }
      let prov = find_provenance(options.previous_pages, page_id)
      if !id_in_array(invalidated, page_id) {
        match prov {
          Some(p) => {
            outcomes.push(preserved_outcome(info, p))
            preserved.push(page_id)
            carried = carried + 1
          }
          None => outcomes.push(incomplete_outcome(page_id, "pending", None))
        }
        match scheduler.dag().mark_settled(node_id) {
          Err(e) => return Err(from_runner(e))
          Ok(_) => ()
        }
        continue
      }
      if !options.force && id_in_array(manual_edited, page_id) {
        match prov {
          Some(p) => outcomes.push(manual_preserved_outcome(info, p))
          None => outcomes.push(incomplete_outcome(page_id, "pending", None))
        }
        manual_preserved.push(page_id)
        warnings.push(
          page_id +
          ": manual edit preserved; review required (use --force to overwrite)",
        )
        match scheduler.dag().mark_settled(node_id) {
          Err(e) => return Err(from_runner(e))
          Ok(_) => ()
        }
        continue
      }
      let page_ctx = match prefetched_contexts.get(node_id.id()) {
        Some(value) => value
        None =>
          match
            build_page_context(
              page_plan,
              context_cache,
              chunks,
              bm25,
              graph,
              page_id,
              snapshot,
              plan_result,
              base.language,
            ) {
            Ok(value) => value
            Err(e) => return Err(e)
          }
      }
      for note in page_ctx.diagram_warnings {
        warnings.push(page_label(page_plan) + ": " + note)
      }
      sensitive_stats = sensitive_stats_merge(
        sensitive_stats,
        page_ctx.scan_stats,
      )
      if page_plan.is_other_modules_index() {
        emit_progress(
          services.progress,
          run_event("page.start", base.run_id, seq[0], page_id),
        )
        seq[0] = seq[0] + 1
        match
          process_other_modules_page(
            page_plan, page_ctx, plan_result, snapshot, evidence, base,
          ) {
          Err(reason) => {
            let _ = scheduler.dag().mark_settled(node_id)
            warnings.push(
              page_label(page_plan) +
              ": synthetic index output withheld (" +
              reason +
              ")",
            )
            regenerated.push(
              failed_page(page_plan, "output withheld: " + reason),
            )
            failed.push(page_id)
            outcomes.push(incomplete_outcome(page_id, "failed", prov))
            emit_progress(
              services.progress,
              run_event("page.failed", base.run_id, seq[0], page_id),
            )
            seq[0] = seq[0] + 1
            continue
          }
          Ok((page_evidence, processed)) => {
            for note in processed.output_warnings {
              warnings.push(page_label(page_plan) + ": " + note)
            }
            if !processed.validation_ok {
              let _ = scheduler.dag().mark_settled(node_id)
              warnings.push(
                page_label(page_plan) +
                ": synthetic index output withheld (validation-failed)" +
                blocking_validation_diagnostic(processed.validation_items),
              )
              regenerated.push(failed_validation_page(page_plan, processed))
              failed.push(page_id)
              outcomes.push(incomplete_outcome(page_id, "failed", prov))
              emit_progress(
                services.progress,
                run_event("page.failed", base.run_id, seq[0], page_id),
              )
              seq[0] = seq[0] + 1
              continue
            }
            let content_hash = @context.stable_hash(processed.markdown)
            regenerated.push(GeneratedPage::{
              page_id,
              package_root: root_str,
              markdown: processed.markdown,
              fingerprint: content_hash,
              validation_ok: processed.validation_ok,
              success: true,
              ir_json: processed.ir_json,
              evidence_ids: page_ctx.evidence_ids.copy(),
              evidence_top_k: page_ctx.top_k,
              evidence_budget_chars: page_ctx.budget_chars,
              validation_items: processed.validation_items,
              links_checked: processed.links_checked,
              references_checked: processed.references_checked,
              mermaid_checked: processed.mermaid_checked,
              frontmatter_checked: processed.frontmatter_checked,
              contract_checked: processed.contract_checked,
              compact_min_chars: processed.compact_min_chars,
            })
            for evidence_path in page_ctx.evidence_paths {
              push_source_if_new(analyzed_paths, evidence_path)
            }
            for source in processed.cited_sources {
              push_source_if_new(documented_paths, source)
            }
            match processed.citation_metrics {
              Some(metrics) => {
                citation_pages.push(metrics)
                match
                  citation_gate_page_of(
                    page_id,
                    page_plan.doc_kind(),
                    page_evidence,
                    metrics,
                  ) {
                  Ok(gate_page) => citation_gate_pages.push(gate_page)
                  Err(e) => return Err(e)
                }
              }
              None => ()
            }
            outcomes.push(UpdatePageOutcome::{
              page_id,
              status_token: "generated",
              last_generated_hash: Some(content_hash),
              observed_hash: Some(content_hash),
              generation_fingerprint: Some(info.fingerprint),
              deps: dep_strings(info.deps),
              source_commit: snapshot.commit(),
            })
            match scheduler.dag().mark_settled(node_id) {
              Err(e) => return Err(from_runner(e))
              Ok(_) => ()
            }
            emit_progress(
              services.progress,
              run_event("update.page.done", base.run_id, seq[0], page_id),
            )
            seq[0] = seq[0] + 1
            continue
          }
        }
      }
      let phase_context = phase_context_for_page(
        page_plan, module_summaries, architecture_summaries, graph,
      )
      let page_evidence = page_scoped_evidence(evidence, page_ctx)
      let diagram_source = structure_diagram_for_page(
        graph, context_cache, page_plan, plan_result,
      )
      if breaker.is_open() && !prefetched_attempts.contains(node_id.id()) {
        let _ = scheduler.dag().mark_settled(node_id)
        regenerated.push(
          failed_page(page_plan, "skipped: model circuit breaker open"),
        )
        failed.push(page_id)
        outcomes.push(incomplete_outcome(page_id, "failed", prov))
        breaker.on_skipped_page()
        emit_progress(
          services.progress,
          run_event("page.failed", base.run_id, seq[0], page_id),
        )
        seq[0] = seq[0] + 1
        continue
      }
      let reserve_id_base = base.run_id + ":" + node_id.id()
      emit_progress(
        services.progress,
        run_event("page.start", base.run_id, seq[0], page_id),
      )
      seq[0] = seq[0] + 1
      let hybrid_enabled = hybrid_auto_degrade_check(
        hybrid_state,
        base,
        page_plan.doc_kind(),
        warnings,
      )
      let run = dispatch_page_run(
        services,
        retry_policy,
        ledger,
        base,
        page_plan,
        page_ctx.pack,
        phase_context,
        snapshot,
        page_evidence,
        page_ctx.available_sources,
        diagram_source,
        page_ctx.system_diagram,
        graph,
        hybrid_enabled,
        reserve_id_base,
        seq,
        warnings,
        cancel,
        prefetched_attempts.get(node_id.id()),
      )
      if hybrid_enabled {
        hybrid_degrade_record(hybrid_state, run.outcome)
      }
      total_input = total_input + run.input_tokens
      total_output = total_output + run.output_tokens
      let processed = match run.outcome {
        PageAccepted(value) => value
        PageSlotFallback(value, fallback_slots, reason) => {
          warnings.push(
            page_label(page_plan) +
            ": slot_fallback (" +
            reason +
            "; slots=" +
            fallback_slots.join(",") +
            ")",
          )
          push_unique(slot_fallback_ids, page_id)
          value
        }
        PageCancelled => {
          scheduler.dag().cancel_all()
          cancelled_run = true
          break
        }
        PageBudgetExhausted(msg) => {
          runtime_budget_capped = true
          let _ = scheduler.dag().mark_settled(node_id)
          breaker.on_non_infrastructure()
          warnings.push("budget exhausted: " + page_id + " (" + msg + ")")
          regenerated.push(failed_page(page_plan, "budget exhausted"))
          failed.push(page_id)
          outcomes.push(incomplete_outcome(page_id, "failed", prov))
          emit_progress(
            services.progress,
            run_event("page.failed", base.run_id, seq[0], page_id),
          )
          seq[0] = seq[0] + 1
          continue
        }
        PageModelFailed(msg, category) => {
          let _ = scheduler.dag().mark_settled(node_id)
          breaker.on_model_failure(category)
          warnings.push(page_id + ": " + msg)
          regenerated.push(failed_page(page_plan, msg))
          failed.push(page_id)
          outcomes.push(incomplete_outcome(page_id, "failed", prov))
          emit_progress(
            services.progress,
            run_event("page.failed", base.run_id, seq[0], page_id),
          )
          seq[0] = seq[0] + 1
          continue
        }
        PageWithheld(reason, processed_opt) => {
          let _ = scheduler.dag().mark_settled(node_id)
          breaker.on_non_infrastructure()
          match processed_opt {
            Some(processed) => {
              warnings.push(
                page_label(page_plan) +
                ": model output withheld (validation-failed)" +
                blocking_validation_diagnostic(processed.validation_items),
              )
              regenerated.push(failed_validation_page(page_plan, processed))
            }
            None => {
              warnings.push(
                page_label(page_plan) +
                ": model output withheld (" +
                reason +
                ")",
              )
              regenerated.push(
                failed_page(page_plan, "output withheld: " + reason),
              )
            }
          }
          failed.push(page_id)
          outcomes.push(incomplete_outcome(page_id, "failed", prov))
          emit_progress(
            services.progress,
            run_event("page.failed", base.run_id, seq[0], page_id),
          )
          seq[0] = seq[0] + 1
          continue
        }
      }
      breaker.on_accepted_page()
      if !(base.generator is @document.GeneratorMode::Llm) {
        let det_blocks = run.deterministic_blocks
        let model_blocks = if det_blocks == 0 && run.model_blocks == 0 {
          processed_page_block_count(processed)
        } else {
          run.model_blocks
        }
        deterministic_blocks_total = deterministic_blocks_total +
          det_blocks.to_int64()
        model_blocks_total = model_blocks_total + model_blocks.to_int64()
      }
      for note in processed.output_warnings {
        warnings.push(page_label(page_plan) + ": " + note)
      }
      let content_hash = @context.stable_hash(processed.markdown)
      regenerated.push(GeneratedPage::{
        page_id,
        package_root: root_str,
        markdown: processed.markdown,
        fingerprint: content_hash,
        validation_ok: processed.validation_ok,
        success: true,
        ir_json: processed.ir_json,
        evidence_ids: page_ctx.evidence_ids.copy(),
        evidence_top_k: page_ctx.top_k,
        evidence_budget_chars: page_ctx.budget_chars,
        validation_items: processed.validation_items,
        links_checked: processed.links_checked,
        references_checked: processed.references_checked,
        mermaid_checked: processed.mermaid_checked,
        frontmatter_checked: processed.frontmatter_checked,
        contract_checked: processed.contract_checked,
        compact_min_chars: processed.compact_min_chars,
      })
      let summary = module_page_summary(
        page_plan,
        processed.ir_json,
        page_evidence,
        snapshot,
      )
      match page_plan.doc_kind() {
        @document.DocKind::Overview => ()
        @document.DocKind::Architecture =>
          architecture_summaries.push((page_id, summary))
        _ => module_summaries.push((page_id, summary))
      }
      for evidence_path in page_ctx.evidence_paths {
        push_source_if_new(analyzed_paths, evidence_path)
      }
      for source in processed.cited_sources {
        push_source_if_new(documented_paths, source)
      }
      match processed.citation_metrics {
        Some(metrics) => {
          citation_pages.push(metrics)
          match
            citation_gate_page_of(
              page_id,
              page_plan.doc_kind(),
              page_evidence,
              metrics,
            ) {
            Ok(gate_page) => citation_gate_pages.push(gate_page)
            Err(e) => return Err(e)
          }
        }
        None => ()
      }
      outcomes.push(UpdatePageOutcome::{
        page_id,
        status_token: "generated",
        last_generated_hash: Some(content_hash),
        observed_hash: Some(content_hash),
        generation_fingerprint: Some(info.fingerprint),
        deps: dep_strings(info.deps),
        source_commit: snapshot.commit(),
      })
      match scheduler.dag().mark_settled(node_id) {
        Err(e) => return Err(from_runner(e))
        Ok(_) => ()
      }
      emit_progress(
        services.progress,
        run_event("update.page.done", base.run_id, seq[0], page_id),
      )
      seq[0] = seq[0] + 1
    }
  }
  let (response_timeout_ms, connect_timeout_ms) = circuit_breaker_display_timeouts(
    base,
  )
  match
    breaker.aggregate_warning(
      base.model_name,
      response_timeout_ms,
      connect_timeout_ms,
    ) {
    Some(warning) => warnings.push(warning)
    None => ()
  }
  for info in infos {
    if !has_outcome(outcomes, info.page_id) {
      outcomes.push(
        incomplete_outcome(
          info.page_id,
          "pending",
          find_provenance(options.previous_pages, info.page_id),
        ),
      )
    }
  }
  let failed_count = count_failures(regenerated)
  let cost_capped = cost_capped_plan || runtime_budget_capped
  let partial = cancelled_run || failed_count > 0 || plan_shrunk || cost_capped

  let citation_gate = match
    evaluate_citation_gate(
      base.min_source_citation_ratio_bps,
      citation_gate_pages,
    ) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if !citation_gate.passed() {
    if base.strict_quality {
      return Err(citation_gate_failure_error(citation_gate))
    }
    warnings.push(
      "quality warning: " +
      citation_gate.failure_detail() +
      " (published with advisory quality; re-run with --strict-quality to enforce)",
    )
  }

  let indexed_paths = match chunk_paths(chunks) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let coverage = match
    build_coverage(
      snapshot, analyzed_paths, skipped_chunks, indexed_paths, documented_paths,
      graph_analyzed_paths,
    ) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  match coverage_threshold_warning(coverage, base.coverage_warn_below) {
    Some(warning) => warnings.push(warning)
    None => ()
  }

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
    match
      publish.bind_manifest_and_report(
        "manifest:" + snapshot.snapshot_id(),
        "report:" + base.run_id,
      ) {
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

  for
    warning in budget_threshold_warnings(
      base.budget,
      ledger.committed_tokens(),
      ledger.committed_cost_cents(),
    ) {
    warnings.push(warning)
  }

  emit_sensitive_metrics(
    services.progress,
    "update.metric",
    base.run_id,
    seq,
    sensitive_stats,
  )
  for w in sensitive_stats.warnings {
    if !id_in_array(warnings, w) {
      warnings.push(w)
    }
  }
  let sensitive_summary = match sensitive_summary_of(sensitive_stats) {
    Ok(value) => Some(value)
    Err(e) => return Err(e)
  }
  let citation_summary = match
    @reporting.CitationQualitySummary::from_pages(citation_pages) {
    Ok(value) => Some(value.with_gate(citation_gate))
    Err(e) => return Err(from_reporting(e))
  }
  let visibility_summary = match package_visibility_summary_of(plan_result) {
    Ok(value) => Some(value)
    Err(e) => return Err(e)
  }
  let slot_fallback_pages = canonical_ids(slot_fallback_ids)
  let mut accepted_regenerated_inc : Int32 = 0
  for p in regenerated {
    if p.success {
      accepted_regenerated_inc = accepted_regenerated_inc + 1
    }
  }
  let failed_regenerated_inc = regenerated.length() - accepted_regenerated_inc
  let generation_summary_inc = match
    generation_summary_for(
      base.generator,
      accepted_regenerated_inc,
      slot_fallback_pages,
      failed_regenerated_inc,
      manual_preserved.length(),
      deterministic_fact_ratio_bps(
        deterministic_blocks_total,
        deterministic_blocks_total + model_blocks_total,
      ),
    ) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let report = match
    build_incremental_report(
      base,
      snapshot,
      change_report,
      plan_result,
      invalidated,
      regenerated,
      preserved,
      manual_preserved,
      coverage,
      ledger,
      warnings,
      total_input,
      total_output,
      partial,
      cost_capped,
      false,
      sensitive_summary,
      citation_summary,
      visibility_summary,
      symbol_summary,
      planned.summary,
      slot_fallback_pages,
      generation_summary_inc,
      reasoning_diagnostics_of(services),
    ) {
    Ok(r) => r
    Err(e) => return Err(e)
  }

  Ok(IncrementalUpdateReport::{
    run_id: base.run_id,
    snapshot,
    plan: plan_result,
    included,
    regenerated,
    preserved,
    manual_preserved,
    failed,
    orphans,
    page_outcomes: outcomes,
    change_report,
    coverage,
    report: Some(report),
    committed_tokens: ledger.committed_tokens(),
    committed_cost_cents: ledger.committed_cost_cents(),
    publish_phase,
    partial,
    no_change: false,
    chunks_built: chunks.length(),
    warnings,
    output_format: base.output_format,
    skipped_files: skipped_chunks.length(),
    skipped_reasons: skipped_reason_counts(skipped_chunks),
    editorial_plan: planned.editorial_plan,
    index_materialization,
    generation_summary: generation_summary_inc,
  })
}

///|
fn find_info(
  infos : Array[IncrementalPageInfo],
  page_id : String,
) -> IncrementalPageInfo? {
  for info in infos {
    if info.page_id == page_id {
      return Some(info)
    }
  }
  None
}

///|
fn has_outcome(outcomes : Array[UpdatePageOutcome], page_id : String) -> Bool {
  for outcome in outcomes {
    if outcome.page_id == page_id {
      return true
    }
  }
  false
}

///|
fn build_incremental_report(
  base : GenerateOptions,
  snapshot : @model.Snapshot,
  change_report : @change.ChangeReport,
  plan_result : @plan.PlanResult,
  planned : Array[String],
  regenerated : Array[GeneratedPage],
  preserved : Array[String],
  manual_preserved : Array[String],
  coverage : @reporting.CoverageSummary,
  ledger : @runner.BudgetLedger,
  warnings : Array[String],
  total_input : Int64,
  total_output : Int64,
  partial : Bool,
  cost_capped : Bool,
  no_change : Bool,
  sensitive_summary : @reporting.SensitiveScanSummary?,
  citation_summary : @reporting.CitationQualitySummary?,
  visibility_summary : @reporting.PackageVisibilitySummary?,
  symbol_summary : @reporting.SymbolSummary?,
  editorial_summary : @reporting.EditorialPlanningSummary?,
  slot_fallback_pages : Array[String],
  generation_summary : @reporting.GenerationSummary?,
  reasoning_diagnostics : @reporting.ReasoningDiagnosticsSummary?,
) -> Result[@reporting.Report, UseCaseError] {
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
  let outcomes = match
    page_outcomes_for(planned, written, failed, preserved, manual_preserved) {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  let page_report = match page_report.with_page_outcomes(outcomes) {
    Ok(value) => value
    Err(e) => return Err(from_reporting(e))
  }
  let page_report = match
    page_report.with_manual_edit_preserved(manual_preserved) {
    Ok(value) => value
    Err(e) => return Err(from_reporting(e))
  }
  let evidence_entries = match page_evidence_for(regenerated) {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  let page_report = match page_report.with_page_evidence(evidence_entries) {
    Ok(value) => value
    Err(e) => return Err(from_reporting(e))
  }
  let page_report = match page_report.with_slot_fallback(slot_fallback_pages) {
    Ok(value) => value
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
  let validation = match validation_summary_from_pages(regenerated) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let coverage_input = match coverage_input_from_summary(coverage) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let report_input = match
    @reporting.ReportInput::make(
      base.tool_version,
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
  let report_input = match attach_pricing_provenance(report_input, base) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let report_input = match sensitive_summary {
    None => report_input
    Some(value) => report_input.with_sensitive_scan(value)
  }
  let report_input = match citation_summary {
    None => report_input
    Some(value) => report_input.with_citation_quality(value)
  }
  let report_input = match visibility_summary {
    None => report_input
    Some(value) => report_input.with_package_visibility(value)
  }
  let report_input = match symbol_summary {
    None => report_input
    Some(value) => report_input.with_symbols(value)
  }
  let report_input = match usage_accounting_of(base, ledger) {
    Ok(value) => report_input.with_usage_accounting(value)
    Err(e) => return Err(e)
  }
  let report_input = match editorial_summary {
    None => report_input
    Some(value) => report_input.with_editorial_planning(value)
  }
  let report_input = match generation_summary {
    None => report_input
    Some(value) => report_input.with_generation(value)
  }
  let report_input = match reasoning_diagnostics {
    None => report_input
    Some(summary) => report_input.with_reasoning_diagnostics(summary)
  }
  let report_input = attach_scope_summary(report_input, plan_result)
  let _ = change_report
  let _ = no_change
  match @reporting.Report::make(report_input, snapshot) {
    Ok(r) => Ok(r)
    Err(e) => Err(from_reporting(e))
  }
}
