// L1 offline regressions: report `cost_capped` must mean token/cost budget
// cap pressure (planning token/cost shrink or runtime budget exhaustion), not
// mere page-count budget contraction. `partial` keeps its historical meaning.

///|
test "page-count cap shrink stays partial without setting cost_capped" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let (report, _) = om_app_generate(files, om_options(4))
  assert_true(report.partial, msg="page-count contraction keeps partial=true")
  match report.plan.outcome() {
    @plan.Partial(_) => ()
    @plan.Full => abort("expected page-count shrink to produce Partial plan")
  }
  assert_true(
    report.warnings.any(fn(w) { w.has_prefix("scope contracted:") }),
    msg="scope contraction warning present",
  )
  match report.report {
    Some(r) => {
      assert_true(
        !r.cost_capped(),
        msg="auto/explicit page cap is not cost cap",
      )
      assert_true(r.partial(), msg="report partial flag preserved")
      assert_true(
        r.to_json().contains("\"cost_capped\":false"),
        msg="serialized report has cost_capped=false",
      )
    }
    None => abort("expected committed report for contracted page-cap run")
  }
}

///|
test "dry-run with page-count cap keeps partial preview without report" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let o = om_options(4)
  let opts = @usecases.GenerateOptions::{
    run_id: o.run_id,
    source: o.source,
    inventory_policy: o.inventory_policy,
    model_name: o.model_name,
    provider: o.provider,
    language: o.language,
    generated_at: o.generated_at,
    dry_run: true,
    budget: o.budget,
    scope: o.scope,
    max_pages: o.max_pages,
    max_output_tokens: o.max_output_tokens,
    strict_quality: o.strict_quality,
    planning: o.planning,
    previous_editorial_plan: o.previous_editorial_plan,
    generator: o.generator,
    bytes_per_token: o.bytes_per_token,
    price_per_1k: o.price_per_1k,
    pricing_source: o.pricing_source,
    pricing_updated_at: o.pricing_updated_at,
    source_link_mode: o.source_link_mode,
    source_link_commit: o.source_link_commit,
    source_link_remote_base: o.source_link_remote_base,
    output_format: o.output_format,
    tool_version: o.tool_version,
    max_deep_packages: o.max_deep_packages,
    require_citations: o.require_citations,
    require_mermaid_check: o.require_mermaid_check,
    output_dir_depth: o.output_dir_depth,
    coverage_warn_below: o.coverage_warn_below,
    min_source_citation_ratio_bps: o.min_source_citation_ratio_bps,
    thin_max_files: o.thin_max_files,
    thin_max_bytes: o.thin_max_bytes,
    response_timeout_ms: o.response_timeout_ms,
    concurrency: o.concurrency,
  }
  let (report, model) = om_app_generate(files, opts)
  assert_eq(model.requests.length(), 0)
  assert_true(report.partial)
  assert_true(report.report is None)
}

///|
test "incremental update page-count cap shrink does not set cost_capped" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = om_options(4)
  let (baseline, _model) = om_app_generate(files, options)
  let provenance = om_incremental_provenance(baseline, options)
  let plan_hash = @usecases.plan_structural_hash(baseline.plan)
  let changed_files = om_app_files(
    "Updated module five README summary.\n\nNew body.\n",
    [],
  )
  let (report, _) = om_app_incremental(
    changed_files, options, provenance, plan_hash,
  )
  assert_true(!report.plan.token_or_cost_capped())
  assert_true(report.partial)
  match report.report {
    Some(r) => {
      assert_true(
        !r.cost_capped(),
        msg="incremental page-count shrink is not cost cap",
      )
      assert_true(r.partial())
    }
    None => abort("expected committed report for incremental page shrink")
  }
}
