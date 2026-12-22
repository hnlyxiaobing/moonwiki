// L1 tests for ADR-027: the compact output-budget contract is stated in the
// prompt and enforced by the same effective floor during generation.

///|
fn compact_arch_json_page(user : String, per_section : Int32) -> String {
  let bindings = protocol_evidence_bindings(user)
  let id0 = if bindings.length() > 0 { bindings[0].1 } else { "ev-missing" }
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"架构\"},{\"type\":\"toc\"}"
  let sections = [
    "架构概览", "组件边界", "依赖方向", "关键流程",
  ]
  let mut si = 0
  while si < sections.length() {
    let section = sections[si]
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      section +
      "\"}"
    if si == 0 {
      blocks = blocks +
        ",{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"" +
        id0 +
        "\"]}"
    }
    let mut pad = ""
    let mut i = 0
    while i < per_section {
      pad = pad + "文"
      i = i + 1
    }
    blocks = blocks + ",{\"type\":\"paragraph\",\"text\":\"" + pad + "\"}"
    si = si + 1
  }
  let mut cited = 0
  for pair in bindings {
    if cited >= 5 {
      break
    }
    blocks = blocks +
      ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"来源说明 " +
      cited.to_string() +
      "。\",\"evidence_ids\":[\"" +
      pair.1 +
      "\"]}"
    cited = cited + 1
  }
  "{\"schema_version\":1,\"page_id\":\"" +
  "widget" +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
struct CompactArchModel {
  caps : @spi.ModelCapabilities
  per_section : Int32
  recorded : Array[@spi.ModelRequest]
}

///|
fn CompactArchModel::make(
  caps : @spi.ModelCapabilities,
  per_section : Int32,
) -> CompactArchModel {
  CompactArchModel::{ caps, per_section, recorded: [], }
}

///|
impl @spi.ModelProvider for CompactArchModel with fn capabilities(
  self : CompactArchModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CompactArchModel with fn[T : @spi.CancellationToken] complete(
  self : CompactArchModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.recorded.push(request)
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  let body = if user.contains("Page kind: Architecture") {
    compact_arch_json_page(user, self.per_section)
  } else {
    protocol_json_page(user)
  }
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
fn compact_options(
  language : String,
  tokens : Int32,
  strict : Bool,
) -> @usecases.GenerateOptions {
  let o = base_options()
  @usecases.GenerateOptions::{
    run_id: o.run_id,
    source: o.source,
    inventory_policy: o.inventory_policy,
    model_name: o.model_name,
    provider: o.provider,
    language,
    generated_at: o.generated_at,
    dry_run: o.dry_run,
    budget: o.budget,
    scope: o.scope,
    max_pages: o.max_pages,
    max_output_tokens: tokens,
    strict_quality: strict,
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
fn compact_arch_git() -> @spi.FakeGitAccess {
  gen_git([
    gen_file("widget/w1.mbt", "///|\npub fn w1() -> Int { 1 }\n"),
    gen_file("widget/w2.mbt", "///|\npub fn w2() -> Int { 2 }\n"),
    gen_file("widget/w3.mbt", "///|\npub fn w3() -> Int { 3 }\n"),
    gen_file("widget/w4.mbt", "///|\npub fn w4() -> Int { 4 }\n"),
    gen_file("widget/w5.mbt", "///|\npub fn w5() -> Int { 5 }\n"),
    gen_file("widget/w6.mbt", "///|\npub fn w6() -> Int { 6 }\n"),
  ])
}

///|
fn compact_arch_user(model : CompactArchModel) -> String {
  for request in model.recorded {
    if request.messages().length() >= 2 {
      let user = request.messages()[1].content()
      if user.contains("Page kind: Architecture") {
        return user
      }
    }
  }
  abort("no recorded architecture request")
}

///|
test "ADR-027 zh architecture at 8192 uses compact floor and passes strict-quality" {
  let model = CompactArchModel::make(caps_with_output_tokens(0), 1500)
  let services = @usecases.Services::make(
    compact_arch_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      compact_options("zh", 8_192, true),
      @spi.FakeCancellationToken::make(),
    ),
    "compact zh architecture page passes strict-quality",
  )
  assert_true(
    report.accepted_count() == report.pages.length(),
    msg="compact page meets the effective contract: " +
      report.warnings.join(" | "),
  )
  let mut found = false
  for page in report.pages {
    if page.page_id == "widget" {
      found = true
      assert_true(page.success && page.validation_ok, msg="page accepted")
      assert_true(
        page.compact_min_chars == Some(5_792),
        msg="compact provenance records 5792",
      )
      for item in page.validation_items {
        assert_true(
          item.code() != "contract_too_short",
          msg="6016+ chars satisfy the compact floor",
        )
      }
    }
  }
  assert_true(found, msg="architecture widget page generated")
  let user = compact_arch_user(model)
  assert_true(
    user.contains("must reach at least 5792 characters"),
    msg="prompt declares the compact floor: " + user[:1200].to_owned(),
  )
  assert_true(
    user.contains("compact output-budget contract"),
    msg="prompt marks the compact contract",
  )
  let first = model.recorded[0]
  assert_true(
    first.max_output_tokens() == Some(8_192),
    msg="explicit output budget is preserved",
  )
}

///|
test "ADR-027 strict-quality still withholds a page below the compact floor" {
  let model = CompactArchModel::make(caps_with_output_tokens(0), 1000)
  let services = @usecases.Services::make(
    compact_arch_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let result = @usecases.generate(
    services,
    compact_options("zh", 8_192, true),
    @spi.FakeCancellationToken::make(),
  )
  match result {
    Ok(report) => {
      assert_true(report.partial, msg="withheld page makes the run partial")
      let mut saw_error = false
      for page in report.pages {
        if !page.success {
          for item in page.validation_items {
            if item.code() == "contract_too_short" &&
              item.severity() == @reporting.ValidationSeverity::Error {
              saw_error = true
            }
          }
        }
      }
      assert_true(
        saw_error,
        msg="below-floor page reports contract_too_short as a blocking error",
      )
    }
    Err(e) => {
      let message = e.message()
      assert_true(
        message.contains("contract_too_short") &&
        message.contains("validation-failed"),
        msg="strict-quality blocks the below-floor page: " + message,
      )
    }
  }
}

///|
test "ADR-027 zh module at 8192 keeps the full 4000-char contract" {
  let model = CompactArchModel::make(caps_with_output_tokens(0), 0)
  let services = @usecases.Services::make(
    gen_git([
      gen_file("README.md", "# Demo\n\nRoot package overview fixture.\n"),
      gen_file("package.json", "{\"name\":\"root-demo\"}\n"),
      gen_file("packages/a/package.json", "{\"name\":\"a\"}\n"),
      gen_file("packages/a/a1.mbt", "///|\npub fn a1() -> Int { 1 }\n"),
      gen_file("packages/a/a2.mbt", "///|\npub fn a2() -> Int { 2 }\n"),
      gen_file("packages/a/a3.mbt", "///|\npub fn a3() -> Int { 3 }\n"),
      gen_file("packages/a/a4.mbt", "///|\npub fn a4() -> Int { 4 }\n"),
      gen_file("packages/a/a5.mbt", "///|\npub fn a5() -> Int { 5 }\n"),
      gen_file("packages/a/a6.mbt", "///|\npub fn a6() -> Int { 6 }\n"),
    ]),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      compact_options("zh", 8_192, false),
      @spi.FakeCancellationToken::make(),
    ),
    "zh module page generates",
  )
  assert_true(report.accepted_count() >= 1, msg="module page accepted")
  let mut saw_user = false
  for request in model.recorded {
    if request.messages().length() >= 2 {
      let user = request.messages()[1].content()
      if user.contains("must reach at least 4000 characters") {
        saw_user = true
        assert_true(
          !user.contains("compact output-budget contract"),
          msg="zh module 8192 is not compact",
        )
      }
    }
  }
  assert_true(saw_user, msg="zh module prompt keeps the full 4000-char minimum")
  for page in report.pages {
    assert_true(
      page.compact_min_chars == None,
      msg="non-compact page records no compact floor",
    )
  }
}

///|
test "ADR-027 en architecture at 8192 keeps the full 8000-char contract" {
  let model = CompactArchModel::make(caps_with_output_tokens(0), 1500)
  let services = @usecases.Services::make(
    compact_arch_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      compact_options("en", 8_192, false),
      @spi.FakeCancellationToken::make(),
    ),
    "en architecture page generates with advisory quality",
  )
  let user = compact_arch_user(model)
  assert_true(
    user.contains("must reach at least 8000 characters"),
    msg="en architecture prompt keeps full 8000 minimum",
  )
  assert_true(
    !user.contains("compact output-budget contract"),
    msg="en architecture 8192 is not compact",
  )
  let mut saw_advisory = false
  for page in report.pages {
    assert_true(
      page.compact_min_chars == None,
      msg="en architecture page records no compact floor",
    )
    if page.page_id == "widget" {
      for item in page.validation_items {
        if item.code() == "contract_too_short" &&
          item.severity() == @reporting.ValidationSeverity::Warning {
          saw_advisory = true
        }
      }
    }
  }
  assert_true(
    saw_advisory,
    msg="a 6000-char en architecture page still fails the full 8000-char contract as advisory",
  )
}

///|
/// Model returns a fabricated `page_id`; the system must normalize the IR to
/// the planned page identity so state/compact lookup and strict validate work.
struct WrongIdArchModel {
  caps : @spi.ModelCapabilities
}

///|
impl @spi.ModelProvider for WrongIdArchModel with fn capabilities(
  self : WrongIdArchModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for WrongIdArchModel with fn[T : @spi.CancellationToken] complete(
  self : WrongIdArchModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let _ = self
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  let body = compact_arch_json_page(user, 1500).replace_all(
    old="\"page_id\":\"widget\"",
    new="\"page_id\":\"model-made-id\"",
  )
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
test "ADR-030 system overrides a model-supplied page_id in the IR sidecar" {
  let model = WrongIdArchModel::{ caps: caps_with_output_tokens(0), }
  let services = @usecases.Services::make(
    compact_arch_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      compact_options("zh", 8_192, true),
      @spi.FakeCancellationToken::make(),
    ),
    "model page id is normalized",
  )
  let mut found = false
  for page in report.pages {
    if page.page_id == "widget" {
      found = true
      match page.ir_json {
        Some(ir) =>
          assert_true(
            ir.contains("\"page_id\":\"widget\"") &&
            !ir.contains("model-made-id"),
            msg="IR page_id is normalized to the plan identity: " +
              ir[:200].to_owned(),
          )
        None => ()
      }
    }
  }
  assert_true(found, msg="widget page generated")
}
