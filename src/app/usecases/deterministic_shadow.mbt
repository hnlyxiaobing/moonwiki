// Deterministic base shadow runner (ADR-033 Phase 2).
//
// Runs the real source -> snapshot -> graph -> plan -> context phases with zero
// model calls and compiles the converged DocKinds (`module/architecture/
// overview/flow/config/ops/index`) through the deterministic PageFacts +
// block compiler. Every compiled page is fed through the SAME existing
// template -> render -> validation -> citation-audit -> contract gate as model
// pages. The runner is a pure shadow: it never publishes artifacts, never
// touches workspace state, never reserves budget and never changes the default
// `llm` generate path. The existing synthetic other-modules index page reuses
// `process_other_modules_page` unchanged.

///|
/// Result of compiling one planned page in the deterministic shadow run.
pub(all) struct DeterministicShadowPage {
  page_id : String
  package_root : String
  doc_kind : String
  /// Whether deterministic content was produced (false for DocKinds that stay
  /// on the existing `llm` path).
  compiled : Bool
  /// `deterministic`, `other-modules-reuse` or `skipped-unsupported-doc-kind`.
  source : String
  /// Fixed reason when the page was not compiled (never repository text).
  reason : String?
  markdown : String
  ir_json : String?
  validation_ok : Bool
  /// Additive contract completeness advisory codes (non-strict acceptance).
  advisory_codes : Array[String]
  /// Blocking validation error codes as `category:code` (empty when valid).
  error_codes : Array[String]
  output_warnings : Array[String]
  facts_files : Int32
  facts_symbols : Int32
  facts_dependencies : Int32
  facts_config_keys : Int32
  facts_tests : Int32
  facts_excerpts : Int32
  unsupported_languages : Array[String]
  facts_warnings : Array[String]
}

///|
/// Result of one deterministic shadow run.
pub(all) struct DeterministicShadowReport {
  run_id : String
  pages : Array[DeterministicShadowPage]
  warnings : Array[String]
  pages_compiled : Int32
  pages_passed : Int32
  pages_advisory : Int32
}

///|
/// Extract contract advisory codes (warning-severity contract items) from one
/// processed page.
fn shadow_advisory_codes(processed : ProcessedPage) -> Array[String] {
  let out : Array[String] = []
  for item in processed.validation_items {
    if item.category() == @reporting.ValidationCategory::Contract &&
      item.severity() == @reporting.ValidationSeverity::Warning {
      let code = item.code()
      let mut exists = false
      for existing in out {
        if existing == code {
          exists = true
          break
        }
      }
      if !exists {
        out.push(code)
      }
    }
  }
  out
}

///|
/// Extract blocking validation error codes (`category:code`) from one
/// processed page.
fn shadow_error_codes(processed : ProcessedPage) -> Array[String] {
  let out : Array[String] = []
  for item in processed.validation_items {
    if item.severity() == @reporting.ValidationSeverity::Error {
      let label = item.category().to_string() + ":" + item.code()
      let mut exists = false
      for existing in out {
        if existing == label {
          exists = true
          break
        }
      }
      if !exists {
        out.push(label)
      }
    }
  }
  out
}

///|
/// Build one shadow page record from processed output.
fn shadow_page_of_processed(
  page_plan : @plan.PagePlan,
  source : String,
  processed : ProcessedPage,
  facts : @facts.PageFacts?,
) -> DeterministicShadowPage {
  let advisory = shadow_advisory_codes(processed)
  let errors = shadow_error_codes(processed)
  let mut files = 0
  let mut symbols = 0
  let mut deps = 0
  let mut configs = 0
  let mut tests = 0
  let mut excerpts = 0
  let mut unsupported : Array[String] = []
  let mut facts_warnings : Array[String] = []
  match facts {
    Some(f) => {
      files = f.files.length()
      symbols = f.symbols.length()
      deps = f.dependencies.length()
      configs = f.config_keys.length()
      tests = f.tests.length()
      excerpts = f.excerpts.length()
      unsupported = f.unsupported_languages.copy()
      facts_warnings = f.warnings.copy()
    }
    None => ()
  }
  DeterministicShadowPage::{
    page_id: page_plan.page_identity(),
    package_root: page_plan.package_root().to_string(),
    doc_kind: page_plan.doc_kind().to_string(),
    compiled: true,
    source,
    reason: None,
    markdown: processed.markdown,
    ir_json: processed.ir_json,
    validation_ok: processed.validation_ok,
    advisory_codes: advisory,
    error_codes: errors,
    output_warnings: processed.output_warnings,
    facts_files: files,
    facts_symbols: symbols,
    facts_dependencies: deps,
    facts_config_keys: configs,
    facts_tests: tests,
    facts_excerpts: excerpts,
    unsupported_languages: unsupported,
    facts_warnings,
  }
}

///|
/// Build a skipped shadow page record for a DocKind kept on the `llm` path.
fn shadow_page_skipped(page_plan : @plan.PagePlan) -> DeterministicShadowPage {
  DeterministicShadowPage::{
    page_id: page_plan.page_identity(),
    package_root: page_plan.package_root().to_string(),
    doc_kind: page_plan.doc_kind().to_string(),
    compiled: false,
    source: "skipped-unsupported-doc-kind",
    reason: Some("unsupported-doc-kind:" + page_plan.doc_kind().to_string()),
    markdown: "",
    ir_json: None,
    validation_ok: false,
    advisory_codes: [],
    error_codes: [],
    output_warnings: [],
    facts_files: 0,
    facts_symbols: 0,
    facts_dependencies: 0,
    facts_config_keys: 0,
    facts_tests: 0,
    facts_excerpts: 0,
    unsupported_languages: [],
    facts_warnings: [],
  }
}

///|
/// A processed page produced after a compiler/pipeline error: kept in the
/// report with the fixed failure reason and no markdown.
fn shadow_page_failed_reason(
  page_plan : @plan.PagePlan,
  source : String,
  reason : String,
  facts : @facts.PageFacts?,
) -> DeterministicShadowPage {
  let mut files = 0
  let mut symbols = 0
  let mut deps = 0
  let mut configs = 0
  let mut tests = 0
  let mut excerpts = 0
  let mut unsupported : Array[String] = []
  let mut facts_warnings : Array[String] = []
  match facts {
    Some(f) => {
      files = f.files.length()
      symbols = f.symbols.length()
      deps = f.dependencies.length()
      configs = f.config_keys.length()
      tests = f.tests.length()
      excerpts = f.excerpts.length()
      unsupported = f.unsupported_languages.copy()
      facts_warnings = f.warnings.copy()
    }
    None => ()
  }
  DeterministicShadowPage::{
    page_id: page_plan.page_identity(),
    package_root: page_plan.package_root().to_string(),
    doc_kind: page_plan.doc_kind().to_string(),
    compiled: true,
    source,
    reason: Some(reason),
    markdown: "",
    ir_json: None,
    validation_ok: false,
    advisory_codes: [],
    error_codes: [reason],
    output_warnings: [],
    facts_files: files,
    facts_symbols: symbols,
    facts_dependencies: deps,
    facts_config_keys: configs,
    facts_tests: tests,
    facts_excerpts: excerpts,
    unsupported_languages: unsupported,
    facts_warnings,
  }
}

///|
/// Run the zero-model deterministic shadow pipeline. Emits no model calls, no
/// budget reservations, no publish artifacts and no state changes; returns the
/// per-page compiled markdown/validation results for inspection and tests.
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  E,
] deterministic_shadow(
  services : Services[G, M, E, P],
  options : GenerateOptions,
  cancel : C,
) -> Result[DeterministicShadowReport, UseCaseError] {
  if options.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  if options.output_format is @document.OutputFormat::Markdown {
    return Err(InvalidInput(markdown_output_format_rejection()))
  }
  // 1. Source -> snapshot -> graph -> plan, reusing the exact generate helpers.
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
  match link_resolver_for(options, snapshot) {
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
  let ledger = @runner.BudgetLedger::make(options.budget)
  let retry_policy = @runner.RetryPolicy::default()
  let seq : Array[Int32] = [0]
  let warnings : Array[String] = []
  // allow_model_call=false guarantees a deterministic plan and zero model calls
  // even when the caller passed `--planning llm` (the helper records a warning).
  let planned = match
    plan_for_run(
      services,
      options,
      snapshot,
      graph,
      ledger,
      retry_policy,
      options.run_id,
      seq,
      warnings,
      cancel,
      false,
    ) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let plan_result = planned.plan_result
  // 2. Context: same chunking, evidence selection, sanitization and ordering as
  // generate. No BM25/model request is sent.
  let chunk_r = read_chunks_tracked(services.git, handle, snapshot, cancel)
  let (chunks, _skipped) = match chunk_r {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let evidence = match build_evidence(chunks) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let bm25 = build_bm25_index(chunks)
  let context_cache = build_context_cache(plan_result, chunks, snapshot)
  let (page_contexts, _stats) = match
    build_page_contexts(
      plan_result,
      context_cache,
      chunks,
      bm25,
      graph,
      snapshot,
      options.language,
    ) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  // 3. Compile every included page in plan order and run the existing gate.
  let pages : Array[DeterministicShadowPage] = []
  let mut compiled_count = 0
  let mut passed_count = 0
  let mut advisory_count = 0
  for page_plan in plan_result.pages() {
    if !page_plan.included() {
      continue
    }
    let page_id = page_plan.page_identity()
    let page_ctx = match page_contexts.get(page_id) {
      Some(value) => value
      None =>
        return Err(InvalidInput("missing context for planned page: " + page_id))
    }
    for note in page_ctx.diagram_warnings {
      warnings.push(page_label(page_plan) + ": " + note)
    }
    let record = if page_plan.is_other_modules_index() {
      // Reuse the existing deterministic synthetic index page unchanged.
      match
        process_other_modules_page(
          page_plan, page_ctx, plan_result, snapshot, evidence, options,
        ) {
        Ok((_page_evidence, processed)) =>
          shadow_page_of_processed(
            page_plan,
            "other-modules-reuse",
            processed,
            None,
          )
        Err(reason) =>
          shadow_page_failed_reason(
            page_plan,
            "other-modules-reuse",
            reason,
            None,
          )
      }
    } else if @facts.deterministic_compiler_supports(page_plan.doc_kind()) {
      let items = page_ctx.pack.items().to_owned()
      let facts = @facts.build_page_facts(
        @facts.PageFactsInput::make(
          page_id,
          page_plan.package_root().to_string(),
          page_plan.doc_kind(),
          options.language,
          items,
          graph,
        ),
      )
      match
        @facts.compile_deterministic_page(
          @facts.DeterministicInput::make(facts, options.language),
        ) {
        Err(reason) =>
          shadow_page_failed_reason(
            page_plan,
            "deterministic",
            reason,
            Some(facts),
          )
        Ok(compiled) => {
          let body = compiled.ir_json()
          let page_evidence = page_scoped_evidence(evidence, page_ctx)
          match
            process_page_output(
              body,
              snapshot,
              page_evidence,
              page_ctx.available_sources,
              options.output_format,
              options,
              page_plan,
              system_diagram?=None,
            ) {
            Ok(processed) =>
              shadow_page_of_processed(
                page_plan,
                "deterministic",
                processed,
                Some(compiled.facts()),
              )
            Err(reason) =>
              shadow_page_failed_reason(
                page_plan,
                "deterministic",
                reason,
                Some(compiled.facts()),
              )
          }
        }
      }
    } else {
      shadow_page_skipped(page_plan)
    }
    if record.compiled {
      compiled_count = compiled_count + 1
      if record.validation_ok {
        passed_count = passed_count + 1
      }
      if record.advisory_codes.length() > 0 {
        advisory_count = advisory_count + 1
      }
    }
    pages.push(record)
  }
  Ok(DeterministicShadowReport::{
    run_id: options.run_id,
    pages,
    warnings,
    pages_compiled: compiled_count,
    pages_passed: passed_count,
    pages_advisory: advisory_count,
  })
}
