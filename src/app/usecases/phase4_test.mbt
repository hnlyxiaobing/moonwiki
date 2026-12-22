// Blackbox L0 tests for ADR-033 Phase 4: deterministic compile cache,
// hybrid model-cache reuse, compact hybrid prompt evidence, and the additive
// report generation deterministic-fact ratio.

///|
struct P4DetCache {
  keys : Array[String]
  values : Array[String]
  hits : Array[Int32]
  saves : Array[Int32]
}

///|
fn P4DetCache::make() -> P4DetCache {
  P4DetCache::{ keys: [], values: [], hits: [0], saves: [0], }
}

///|
fn P4DetCache::hooks(self : P4DetCache) -> @usecases.DeterministicCacheHooks {
  @usecases.DeterministicCacheHooks::make(
    fn(key) {
      let mut i = 0
      while i < self.keys.length() {
        if self.keys[i] == key {
          self.hits[0] = self.hits[0] + 1
          return @usecases.DeterministicCacheLookup::Hit(self.values[i])
        }
        i = i + 1
      }
      @usecases.DeterministicCacheLookup::Miss
    },
    fn(key, payload) {
      let mut i = 0
      while i < self.keys.length() {
        if self.keys[i] == key {
          return @usecases.DeterministicCacheStore::Conflict(
            "deterministic cache: existing entry kept (put-if-absent conflict)",
          )
        }
        i = i + 1
      }
      self.keys.push(key)
      self.values.push(payload)
      self.saves[0] = self.saves[0] + 1
      @usecases.DeterministicCacheStore::Stored
    },
  )
}

///|
fn P4DetCache::corrupt_first(self : P4DetCache) -> Unit {
  if self.values.length() > 0 {
    self.values[0] = "not-json"
  }
}

///|
fn p4_generate(
  files : Array[@spi.FakeFile],
  options : @usecases.GenerateOptions,
  mode : String,
  det_cache : P4DetCache?,
  model_cache : McMemoryCache?,
) -> (@usecases.GenerateReport, HybridModel, @spi.RecordingProgressSink) {
  let git = gen_git(files)
  let model = HybridModel::make(model_caps(), mode, 100, 50)
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    progress,
  )
  let services = match det_cache {
    Some(cache) => services.with_deterministic_cache(cache.hooks())
    None => services
  }
  let services = match model_cache {
    Some(cache) => services.with_model_cache(cache.hooks())
    None => services
  }
  let report = match
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()) {
    Ok(r) => r
    Err(e) => abort("p4 generate failed: " + e.message())
  }
  (report, model, progress)
}

///|
fn p4_page_markdown(
  report : @usecases.GenerateReport,
  page_id : String,
) -> String {
  for page in report.pages {
    if page.page_id == page_id {
      return page.markdown
    }
  }
  ""
}

///|
fn p4_same_pages(
  left : @usecases.GenerateReport,
  right : @usecases.GenerateReport,
) -> Bool {
  for page in left.pages {
    if !page.success {
      continue
    }
    if p4_page_markdown(right, page.page_id) != page.markdown {
      return false
    }
  }
  true
}

///|
fn p4_count_occurrences(text : String, needle : String) -> Int32 {
  text.split(needle).count() - 1
}

///|
test "deterministic compile cache reuses strict IR payload across runs" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let cache = P4DetCache::make()
  let options1 = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let (report1, model1, _) = p4_generate(
    files,
    options1,
    "success",
    Some(cache),
    None,
  )
  assert_true(report1.accepted_count() == 4, msg="first run accepted")
  assert_true(model1.requests.length() == 3, msg="first run model calls")
  assert_true(cache.saves[0] > 0, msg="first run stores deterministic bases")
  assert_true(cache.hits[0] == 0, msg="first run has no cache hits")
  assert_true(
    !hm_warning_has(report1, "deterministic cache:"),
    msg="clean first run has no cache warnings",
  )
  // Second run with a fresh model and a different run id: the deterministic
  // base comes from the cache; the model response is identical.
  let options2 = @usecases.GenerateOptions::{ ..options1, run_id: "p4-run-2", }
  let before_saves = cache.saves[0]
  let (report2, _model2, _) = p4_generate(
    files,
    options2,
    "success",
    Some(cache),
    None,
  )
  assert_true(report2.accepted_count() == 4, msg="second run accepted")
  assert_true(cache.hits[0] > 0, msg="second run hits deterministic cache")
  assert_true(
    cache.saves[0] == before_saves,
    msg="cache hits do not rewrite entries",
  )
  assert_true(
    p4_same_pages(report1, report2),
    msg="cached deterministic base yields identical page bytes",
  )
  assert_true(
    !hm_warning_has(report2, "deterministic cache:"),
    msg="clean cache hit has no warnings",
  )
}

///|
test "deterministic cache invalidates on language change and warns on corrupt entries" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let cache = P4DetCache::make()
  let base = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let (report_base, _, _) = p4_generate(
    files,
    base,
    "success",
    Some(cache),
    None,
  )
  assert_true(report_base.accepted_count() == 4, msg="base run accepted")
  let saves_after_base = cache.saves[0]
  let zh = @usecases.GenerateOptions::{ ..base, language: "zh", }
  let (report_zh, _, _) = p4_generate(files, zh, "success", Some(cache), None)
  assert_true(report_zh.accepted_count() == 4, msg="zh run accepted")
  assert_true(
    cache.saves[0] > saves_after_base,
    msg="language change produces new cache keys; before=" +
      saves_after_base.to_string() +
      " after=" +
      cache.saves[0].to_string() +
      " keys=" +
      cache.keys.length().to_string(),
  )
  // A corrupt cached payload is a fixed warning miss, never a failed run:
  // the deterministic base is recompiled and the page still publishes.
  cache.corrupt_first()
  let (report_corrupt, _, _) = p4_generate(
    files,
    base,
    "success",
    Some(cache),
    None,
  )
  assert_true(
    report_corrupt.accepted_count() == 4,
    msg="corrupt cache still publishes",
  )
  assert_true(
    hm_warning_has(
      report_corrupt, "deterministic cache: corrupt or incompatible entry ignored (miss)",
    ),
    msg="corrupt deterministic cache entry is surfaced as a warning",
  )
}

///|
test "hybrid model cache hit reuses the whole response with zero provider calls and tokens" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  let cache = McMemoryCache::make()
  let options1 = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let (report1, model1, _) = p4_generate(
    files,
    options1,
    "success",
    None,
    Some(cache),
  )
  assert_true(report1.accepted_count() == 4, msg="first run accepted")
  assert_true(model1.requests.length() == 3, msg="first run model calls")
  assert_true(cache.saves[0] == 3, msg="three hybrid responses stored")
  assert_true(report1.committed_tokens > 0L, msg="first run bills tokens")
  let options2 = @usecases.GenerateOptions::{
    ..options1,
    run_id: "p4-cache-2",
  }
  let (report2, model2, progress2) = p4_generate(
    files,
    options2,
    "success",
    None,
    Some(cache),
  )
  assert_true(report2.accepted_count() == 4, msg="second run accepted")
  assert_true(model2.requests.length() == 0, msg="cache hit calls no provider")
  assert_true(cache.hits[0] == 3, msg="three hybrid requests hit cache")
  assert_true(
    report2.committed_tokens == 0L,
    msg="cache hits settle zero tokens",
  )
  assert_true(
    p4_same_pages(report1, report2),
    msg="cached hybrid page bytes identical",
  )
  let mut hit_event = false
  for event in progress2.events() {
    if event.kind() == "model.attempt" {
      match event.payload() {
        @spi.RunEventPayload::Text(text) =>
          if text.contains("cache=hit") && text.contains("slot=multi") {
            hit_event = true
          }
        _ => ()
      }
    }
  }
  assert_true(hit_event, msg="cache hit event carries slot=multi and cache=hit")
}

///|
test "hybrid prompt compresses fenced evidence to bounded compact subset" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  // Add many large source files to p1 so the selector's raw pack exceeds the
  // hybrid prompt guard (12 items / 16k chars).
  for pkg in ["p1", "p2", "p3"] {
    let mut i = 0
    while i < 16 {
      let filler = StringBuilder()
      let mut line = 0
      while line < 4 {
        filler.write_string(
          "// " +
          pkg +
          " compact file " +
          i.to_string() +
          " note " +
          line.to_string() +
          " describing data flow and module boundaries for maintainers of " +
          pkg +
          ".\n",
        )
        line = line + 1
      }
      files.push(
        gen_file(
          "packages/" + pkg + "/src/extra_" + i.to_string() + ".mbt",
          filler.to_string() +
          "pub fn " +
          pkg +
          "_extra_" +
          i.to_string() +
          "() -> Int { 1 }\n",
        ),
      )
      i = i + 1
    }
  }
  let options = hm_options(om_options(4), @document.GeneratorMode::Hybrid)
  let (report, model, _) = p4_generate(files, options, "success", None, None)
  assert_true(report.accepted_count() >= 3, msg="pages accepted")
  let mut max_items = 0
  let mut max_prompt_len = 0
  for request in model.requests {
    let user = request.messages()[1].content()
    let count = p4_count_occurrences(user, "<<<MOONWIKI_UNTRUSTED_EVIDENCE id=")
    if count > max_items {
      max_items = count
    }
    if user.length() > max_prompt_len {
      max_prompt_len = user.length()
    }
  }
  assert_true(
    max_items <= 12,
    msg="fenced evidence items bounded by 12, got " + max_items.to_string(),
  )
  assert_true(
    max_items == 12,
    msg="large pack exercised the 12-item cap, got " + max_items.to_string(),
  )
  assert_true(
    max_prompt_len < 30_000,
    msg="hybrid user prompt stays compact, got " +
      max_prompt_len.to_string() +
      " chars",
  )
}

///|
test "report generation records deterministic fact ratio from base/slot blocks" {
  let files = om_app_files("Module p5 README summary.\n\nBody for p5.\n", [])
  // Hybrid success: deterministic base blocks + model slot blocks -> ratio in
  // (0, 10000).
  let (hybrid_report, _, _) = p4_generate(
    files,
    hm_options(om_options(4), @document.GeneratorMode::Hybrid),
    "success",
    None,
    None,
  )
  match hybrid_report.report {
    Some(r) =>
      match r.generation() {
        Some(g) =>
          match g.deterministic_fact_ratio_bps {
            Some(ratio) =>
              assert_true(
                ratio > 0 && ratio < 10000,
                msg="hybrid mixed ratio: " + ratio.to_string(),
              )
            None => abort("hybrid ratio should be measured")
          }
        None => abort("hybrid generation summary missing")
      }
    None => abort("hybrid report missing")
  }
  // Deterministic mode: every block is deterministic -> 10000 bps.
  let (det_report, _, _) = p4_generate(
    files,
    hm_options(om_options(4), @document.GeneratorMode::Deterministic),
    "success",
    None,
    None,
  )
  match det_report.report {
    Some(r) =>
      match r.generation() {
        Some(g) =>
          assert_true(
            g.deterministic_fact_ratio_bps == Some(10000),
            msg="deterministic ratio should be 10000",
          )
        None => abort("deterministic generation summary missing")
      }
    None => abort("deterministic report missing")
  }
  // Hybrid all-slots-forbidden falls back to the deterministic base -> 10000.
  let (fallback_report, _, _) = p4_generate(
    files,
    hm_options(om_options(4), @document.GeneratorMode::Hybrid),
    "forbidden",
    None,
    None,
  )
  match fallback_report.report {
    Some(r) =>
      match r.generation() {
        Some(g) =>
          assert_true(
            g.deterministic_fact_ratio_bps == Some(10000),
            msg="fallback ratio should be 10000",
          )
        None => abort("fallback generation summary missing")
      }
    None => abort("fallback report missing")
  }
}

///|
test "generator mode changes state fingerprint and policy hash for non-llm only" {
  let format = @document.OutputFormat::PageJson
  let deps = [("packages/p1/src/lib.mbt", "hash-1")]
  let llm_fp = @usecases.page_generation_fingerprint_for_generator(
    format,
    "model-x",
    "provider-x",
    "en",
    "packages/p1",
    "module",
    "included",
    deps,
    @document.GeneratorMode::Llm,
  )
  let hybrid_fp = @usecases.page_generation_fingerprint_for_generator(
    format,
    "model-x",
    "provider-x",
    "en",
    "packages/p1",
    "module",
    "included",
    deps,
    @document.GeneratorMode::Hybrid,
  )
  let det_fp = @usecases.page_generation_fingerprint_for_generator(
    format,
    "model-x",
    "provider-x",
    "en",
    "packages/p1",
    "module",
    "included",
    deps,
    @document.GeneratorMode::Deterministic,
  )
  assert_true(llm_fp != hybrid_fp, msg="hybrid fingerprint differs from llm")
  assert_true(
    llm_fp != det_fp,
    msg="deterministic fingerprint differs from llm",
  )
  assert_true(hybrid_fp != det_fp, msg="hybrid and deterministic differ")
  let llm_policy = @usecases.generation_policy_hash_for_generator(
    format,
    "model-x",
    "provider-x",
    "en",
    @document.GeneratorMode::Llm,
  )
  let hybrid_policy = @usecases.generation_policy_hash_for_generator(
    format,
    "model-x",
    "provider-x",
    "en",
    @document.GeneratorMode::Hybrid,
  )
  let det_policy = @usecases.generation_policy_hash_for_generator(
    format,
    "model-x",
    "provider-x",
    "en",
    @document.GeneratorMode::Deterministic,
  )
  assert_true(llm_policy != hybrid_policy, msg="hybrid policy hash differs")
  assert_true(llm_policy != det_policy, msg="deterministic policy hash differs")
  assert_true(
    hybrid_policy != det_policy,
    msg="hybrid/deterministic policy differ",
  )
  assert_true(
    @usecases.slot_schema_version() == 1,
    msg="slot schema version exposed",
  )
}
