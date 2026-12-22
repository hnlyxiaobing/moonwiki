// L0 tests for ADR-015: deterministic other-modules index generation,
// zero model calls for the synthetic page, report fields and incremental
// rebuild behaviour.

///|
fn om_options(max_pages : Int32) -> @usecases.GenerateOptions {
  let o = base_options()
  @usecases.GenerateOptions::{
    run_id: o.run_id,
    source: o.source,
    inventory_policy: o.inventory_policy,
    model_name: o.model_name,
    provider: o.provider,
    language: o.language,
    generated_at: o.generated_at,
    dry_run: o.dry_run,
    budget: o.budget,
    scope: o.scope,
    max_pages,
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
}

///|
fn om_app_package_files(name : String, readme : String) -> Array[@spi.FakeFile] {
  [
    gen_file(
      "packages/" + name + "/package.json",
      "{\"name\":\"" + name + "\",\"description\":\"Package " + name + "\"}\n",
    ),
    gen_file("packages/" + name + "/README.md", readme),
    gen_file(
      "packages/" + name + "/src/" + name + ".mbt",
      "pub fn " + name + "() -> Int { 1 }\n",
    ),
    gen_file(
      "packages/" + name + "/src/" + name + "_b.mbt",
      "pub fn " + name + "_b() -> Int { 2 }\n",
    ),
    // ADR-019 C0 fixture migration: JSON chunks are no longer dropped, so two
    // more source files keep the ADR-017 source-citation ratio above 60%.
    gen_file(
      "packages/" + name + "/src/" + name + "_c.mbt",
      "pub fn " + name + "_c() -> Int { 3 }\n",
    ),
    gen_file(
      "packages/" + name + "/src/" + name + "_d.mbt",
      "pub fn " + name + "_d() -> Int { 4 }\n",
    ),
  ]
}

///|
fn om_app_files(
  p5_readme : String,
  extra : Array[@spi.FakeFile],
) -> Array[@spi.FakeFile] {
  let files : Array[@spi.FakeFile] = []
  for name in ["p1", "p2", "p3", "p4"] {
    let readme = "Module " +
      name +
      " README summary.\n\nBody for " +
      name +
      ".\n"
    for file in om_app_package_files(name, readme) {
      files.push(file)
    }
  }
  for file in om_app_package_files("p5", p5_readme) {
    files.push(file)
  }
  for file in extra {
    files.push(file)
  }
  files
}

///|
fn om_app_generate(
  files : Array[@spi.FakeFile],
  options : @usecases.GenerateOptions,
) -> (@usecases.GenerateReport, ThickModel) {
  let git = gen_git(files)
  let model = ThickModel::make(model_caps())
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let services = @usecases.Services::make(
    git,
    model,
    embedding,
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()),
    "generate with contraction",
  )
  (report, model)
}

///|
test "ADR-015: generate builds deterministic other-modules index without a model call" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = om_options(4)
  let (report, model) = om_app_generate(files, options)
  // 3 deep package pages + 1 synthetic index; the model only serves the deep
  // pages (the synthetic index makes zero model calls).
  assert_true(
    model.requests.length() == 3,
    msg="model calls exclude the other-modules index, got " +
      model.requests.length().to_string(),
  )
  for request in model.requests {
    let user = if request.messages().length() >= 2 {
      request.messages()[1].content()
    } else {
      ""
    }
    let identity = ts_page_identity(user)
    assert_true(
      identity != "index/other-modules",
      msg="model must never be asked to write the synthetic index",
    )
  }
  let mut warning_dump = ""
  for w in report.warnings {
    warning_dump = warning_dump + "[" + w + "]"
  }
  assert_true(
    report.accepted_count() == 4,
    msg="three model pages + synthetic index accepted, got " +
      report.accepted_count().to_string() +
      " warnings=" +
      warning_dump,
  )
  let mut index_page : @usecases.GeneratedPage? = None
  for page in report.pages {
    if page.page_id == "index/other-modules" {
      index_page = Some(page)
    }
  }
  let index = match index_page {
    Some(page) => page
    None => abort("other-modules index page missing")
  }
  assert_true(index.success, msg="synthetic index published")
  assert_true(index.validation_ok, msg="synthetic index passed validation")
  let ir_ok = match index.ir_json {
    None => false
    Some(json) =>
      match @document.PageIr::parse_json(json) {
        Ok(ir) => ir.page_id() == "index/other-modules"
        Err(_) => false
      }
  }
  assert_true(ir_ok, msg="synthetic index has a parseable IR sidecar")
  assert_true(
    index.markdown.contains("# 其他模块索引"),
    msg=index.markdown,
  )
  assert_true(index.markdown.contains("## 目录"), msg=index.markdown)
  assert_true(
    index.markdown.contains("mw generate . --package 'packages/p4'"),
    msg="index carries the exact inclusion command for p4: " + index.markdown,
  )
  assert_true(
    index.markdown.contains("mw generate . --package 'packages/p5'"),
    msg="index carries the exact inclusion command for p5",
  )
  assert_true(
    index.markdown.contains("Module p5 README summary"),
    msg="index carries the sanitized README summary: " + index.markdown,
  )
  assert_true(
    index.markdown.contains("**来源**"),
    msg="index carries visible citation sources",
  )
  assert_true(
    index.evidence_ids.length() >= 2,
    msg="index evidence pool contains the listed package sources",
  )
  // The rendered audit (already enforced by validation_ok above) rejects bare
  // evidence ids; rendered citation labels carry the path:line shape instead.
  assert_true(
    index.markdown.contains("packages/p4/README.md:L"),
    msg="index citations resolve to path:line labels",
  )
  // Report additive fields.
  let mut contraction_warning = false
  for w in report.warnings {
    if w.contains("scope contracted: 2 package(s)") &&
      w.contains("mw generate . --package 'packages/p4'") {
      contraction_warning = true
    }
  }
  assert_true(contraction_warning, msg="actionable contraction warning present")
  let report_json = match report.report {
    Some(r) => r.to_json()
    None => abort("report missing")
  }
  assert_true(
    report_json.contains("\"scope_contracted\":true"),
    msg="report scope_contracted true",
  )
  assert_true(
    report_json.contains(
      "\"deep_packages\":[\"packages/p1\",\"packages/p2\",\"packages/p3\"]",
    ),
    msg="report deep_packages: " + report_json,
  )
  assert_true(
    report_json.contains(
      "\"listed_packages\":[\"packages/p4\",\"packages/p5\"]",
    ),
    msg="report listed_packages: " + report_json,
  )
  assert_true(
    report_json.contains("\"package_visibility\":") &&
    report_json.contains("\"listed\":2"),
    msg="report package_visibility listed count: " + report_json,
  )
  // Determinism: a second identical run produces the same index bytes and
  // the same report hash.
  let (again, _model2) = om_app_generate(files, options)
  let mut again_index = ""
  for page in again.pages {
    if page.page_id == "index/other-modules" {
      again_index = page.markdown
    }
  }
  assert_true(again_index == index.markdown, msg="index bytes deterministic")
  let again_json = match again.report {
    Some(r) => r.to_json()
    None => abort("second report missing")
  }
  assert_true(again_json == report_json, msg="report bytes deterministic")
}

///|
test "ADR-015: full coverage generates no other-modules index" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = om_options(30)
  let (report, model) = om_app_generate(files, options)
  assert_true(
    model.requests.length() == 5,
    msg="all five packages use the model",
  )
  let mut index_count = 0
  for page in report.pages {
    if page.page_id == "index/other-modules" {
      index_count = index_count + 1
    }
  }
  assert_true(
    index_count == 0,
    msg="no synthetic index when nothing is excluded",
  )
  let report_json = match report.report {
    Some(r) => r.to_json()
    None => abort("report missing")
  }
  assert_true(
    report_json.contains("\"scope_contracted\":false"),
    msg="scope_contracted false",
  )
  assert_true(
    report_json.contains("\"listed_packages\":[]"),
    msg="listed_packages empty",
  )
}

///|
fn om_incremental_provenance(
  report : @usecases.GenerateReport,
  options : @usecases.GenerateOptions,
) -> Array[@usecases.IncrementalPageProvenance] {
  let out : Array[@usecases.IncrementalPageProvenance] = []
  for page in report.plan.pages() {
    if !page.included() {
      continue
    }
    let deps = @usecases.page_scoped_dependency_files(
      report.snapshot,
      report.plan,
      page,
    )
    let prim : Array[(String, String)] = []
    for (path, hash) in deps {
      prim.push((path.to_string(), hash))
    }
    let identity = page.page_identity()
    let fingerprint = @usecases.page_generation_fingerprint_for(
      options.output_format,
      options.model_name,
      options.provider,
      options.language,
      identity,
      @usecases.page_kind_token(page.page_kind()),
      page.include_reason(),
      prim,
    )
    out.push(
      @usecases.IncrementalPageProvenance::make(
        identity,
        prim,
        Some("h-" + identity),
        Some("h-" + identity),
        Some(fingerprint),
        "generated",
        None,
      ),
    )
  }
  out
}

///|
fn om_app_incremental(
  files : Array[@spi.FakeFile],
  options : @usecases.GenerateOptions,
  provenance : Array[@usecases.IncrementalPageProvenance],
  previous_plan_hash : String,
) -> (@usecases.IncrementalUpdateReport, ThickModel) {
  let git = gen_git(files)
  let model = ThickModel::make(model_caps())
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let services = @usecases.Services::make(
    git,
    model,
    embedding,
    @spi.RecordingProgressSink::make(),
  )
  let inc = @usecases.IncrementalUpdateOptions::make(
    options,
    provenance,
    Some(previous_plan_hash),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(
      services,
      inc,
      @spi.FakeCancellationToken::make(),
    ),
    "incremental update",
  )
  (report, model)
}

///|
test "ADR-015: full update regenerates the index deterministically with zero model calls" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = om_options(4)
  let (baseline, _model) = om_app_generate(files, options)
  let git = gen_git(files)
  let model = ThickModel::make(model_caps())
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let services = @usecases.Services::make(
    git,
    model,
    embedding,
    @spi.RecordingProgressSink::make(),
  )
  let state = must_change(
    @change.PageState::make(
      "index/other-modules",
      [],
      [],
      None,
      None,
      None,
      None,
      Some("prev-fp"),
      Some("curr-fp"),
    ),
    "index page state",
  )
  let upd_opts = @usecases.UpdateOptions::make(options, baseline.snapshot, [
    state,
  ])
  let report = must(
    @usecases.update(services, upd_opts, @spi.FakeCancellationToken::make()),
    "full update with invalidated index",
  )
  assert_true(
    model.requests.length() == 0,
    msg="full update regenerates the index without model calls, got " +
      model.requests.length().to_string(),
  )
  assert_true(
    report.regenerated.length() == 1 &&
    report.regenerated[0].page_id == "index/other-modules",
    msg="only the invalidated synthetic index is regenerated",
  )
  assert_true(
    report.regenerated[0].markdown.contains(
      "mw generate . --package 'packages/p4'",
    ),
    msg="full update index content is deterministic",
  )
}

///|
test "ADR-015: incremental no-change makes 0 model calls and preserves the index" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let options = om_options(4)
  let (baseline, _model) = om_app_generate(files, options)
  let provenance = om_incremental_provenance(baseline, options)
  let plan_hash = @usecases.plan_structural_hash(baseline.plan)
  let (report, model) = om_app_incremental(
    files, options, provenance, plan_hash,
  )
  assert_true(report.no_change, msg="no-change incremental run")
  assert_true(model.requests.length() == 0, msg="zero model calls")
  let mut preserved_index = false
  for id in report.preserved {
    if id == "index/other-modules" {
      preserved_index = true
    }
  }
  assert_true(preserved_index, msg="index page carried forward")
}

///|
test "ADR-015: incremental rebuilds the index deterministically when listed input changes" {
  let base_readme = "Module p5 README summary.\n\nBody for p5.\n"
  let options = om_options(4)
  let baseline_files = om_app_files(base_readme, [])
  let (baseline, _model) = om_app_generate(baseline_files, options)
  let provenance = om_incremental_provenance(baseline, options)
  let plan_hash = @usecases.plan_structural_hash(baseline.plan)

  // (1) A listed package's README changed: only the synthetic index depends on
  // it, so the rebuild is deterministic with zero model calls.
  let changed_readme = "Updated module five README summary.\n\nNew body.\n"
  let changed_files = om_app_files(changed_readme, [])
  let (report1, model1) = om_app_incremental(
    changed_files, options, provenance, plan_hash,
  )
  assert_true(
    model1.requests.length() == 0,
    msg="deterministic index rebuild uses no model calls, got " +
      model1.requests.length().to_string(),
  )
  assert_true(
    report1.regenerated.length() == 1 &&
    report1.regenerated[0].page_id == "index/other-modules",
    msg="only the other-modules index is regenerated",
  )
  assert_true(
    report1.regenerated[0].markdown.contains(
      "Updated module five README summary",
    ),
    msg="rebuilt index carries the new README summary",
  )

  // (2) The listed set changes (a new package is added): the index is
  // regenerated deterministically with the new path/command, again with zero
  // model calls for the index page.
  let extra : Array[@spi.FakeFile] = []
  for
    file in om_app_package_files(
      "p6", "Module p6 README summary.\n\nBody for p6.\n",
    ) {
    extra.push(file)
  }
  let listed_changed_files = om_app_files(base_readme, extra)
  let (report2, model2) = om_app_incremental(
    listed_changed_files, options, provenance, plan_hash,
  )
  assert_true(
    model2.requests.length() == 0,
    msg="listed-set change rebuilds the index without model calls, got " +
      model2.requests.length().to_string(),
  )
  let mut rebuilt_index = ""
  for page in report2.regenerated {
    if page.page_id == "index/other-modules" {
      rebuilt_index = page.markdown
    }
  }
  assert_true(
    rebuilt_index.length() > 0,
    msg="listed-set change regenerates the index page",
  )
  assert_true(
    rebuilt_index.contains("mw generate . --package 'packages/p6'"),
    msg="rebuilt index lists the new package: " + rebuilt_index,
  )
  assert_true(
    rebuilt_index.contains("Module p6 README summary"),
    msg="rebuilt index includes the new package README summary",
  )
}
