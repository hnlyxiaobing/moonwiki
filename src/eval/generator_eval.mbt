// Offline generator A/B/C and slot-ablation evaluation (ADR-033 Phase 4).
//
// Runs the fixed offline eval fixture with fake deterministic model providers
// for three generator arms:
//   A = llm baseline (builtin strict PageJson script)
//   B = hybrid multi-slot (one multi-slot call per page)
//   C = deterministic (zero model calls)
// plus a cached second hybrid run (model-response cache + deterministic compile
// cache reuse) and leave-one-slot-out ablation rows for every requested slot.
//
// Offline metrics include hard correctness (accepted/hard-gate pages, claim
// evidence presence, validation advisories), provider calls, cache hits,
// committed token accounting, prompt/response character sizes and measured
// wall time. Fake provider usage is a deterministic char/4 estimate
// (`usage_basis=synthetic_chars_div_4_v1`); these are offline wiring and
// ablation measurements, NOT real-model token/cost/latency claims. Semantic
// assertion support and rubric/readability judging are not run here
// (`unverified` offline; see the output's unverified_metrics).

///|
struct AbHybridModel {
  caps : @spi.ModelCapabilities
  drop_slot : String
  requests : Array[@spi.ModelRequest]
  prompt_chars : Array[Int32]
  response_chars : Array[Int32]
}

///|
fn AbHybridModel::make(
  caps : @spi.ModelCapabilities,
  drop_slot : String,
) -> AbHybridModel {
  AbHybridModel::{
    caps,
    drop_slot,
    requests: [],
    prompt_chars: [0],
    response_chars: [0],
  }
}

///|
fn ab_json_string(text : String) -> String {
  shadow_json_string(text)
}

///|
fn ab_prompt_chars(request : @spi.ModelRequest) -> Int32 {
  let mut total = 0
  for message in request.messages() {
    total = total + message.content().length()
  }
  total
}

///|
fn ab_char_usage(input_chars : Int32, output_chars : Int32) -> @spi.Usage {
  let input_tokens = if input_chars > 0 { input_chars / 4 } else { 1 }
  let output_tokens = if output_chars > 0 { output_chars / 4 } else { 1 }
  match
    @spi.Usage::make(input_tokens, output_tokens, input_tokens + output_tokens) {
    Ok(usage) => usage
    Err(_) => abort("generator-ab: synthetic usage invalid")
  }
}

///|
/// Extract requested slot ids from one hybrid user prompt.
fn ab_slot_ids(user : String) -> Array[String] {
  let out : Array[String] = []
  for line in user.split("\n") {
    let text = line.to_owned()
    if text.has_prefix("- slot_id=") {
      let rest = text[10:text.length()].to_owned()
      let mut end = 0
      while end < rest.length() && rest.at(end).to_int() != 32 {
        end = end + 1
      }
      out.push(rest[:end].to_owned())
    }
  }
  out
}

///|
/// Extract the first shown evidence id from one fenced hybrid prompt.
fn ab_first_evidence_id(user : String) -> String {
  for line in user.split("\n") {
    let text = line.to_owned()
    if text.has_prefix("<<<MOONWIKI_UNTRUSTED_EVIDENCE id=") {
      let prefix = "<<<MOONWIKI_UNTRUSTED_EVIDENCE id="
      let rest = text[prefix.length():text.length()].to_owned()
      let mut end = 0
      while end < rest.length() && rest.at(end).to_int() != 32 {
        end = end + 1
      }
      return rest[:end].to_owned()
    }
  }
  ""
}

///|
impl @spi.ModelProvider for AbHybridModel with fn capabilities(
  self : AbHybridModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for AbHybridModel with fn[T : @spi.CancellationToken] complete(
  self : AbHybridModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.requests.push(request)
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let prompt_chars = ab_prompt_chars(request)
  self.prompt_chars[0] = self.prompt_chars[0] + prompt_chars
  let slots = ab_slot_ids(user)
  let eid = ab_first_evidence_id(user)
  let mut out = "{"
  let mut first = true
  for slot in slots {
    if slot == self.drop_slot {
      continue
    }
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      ab_json_string(slot) +
      ":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Narrative summary grounded in the cited evidence.\",\"evidence_ids\":[" +
      ab_json_string(eid) +
      "]}]"
  }
  out = out + "}"
  self.response_chars[0] = self.response_chars[0] + out.length()
  Ok(
    @spi.ModelResponse::make(
      out,
      @spi.FinishReason::Stop,
      ab_char_usage(prompt_chars, out.length()),
      false,
    ),
  )
}

///|
struct AbLlmModel {
  caps : @spi.ModelCapabilities
  script : Array[String]
  index : Array[Int32]
  requests : Array[@spi.ModelRequest]
  prompt_chars : Array[Int32]
  response_chars : Array[Int32]
}

///|
fn AbLlmModel::make(
  caps : @spi.ModelCapabilities,
  script : Array[String],
) -> AbLlmModel {
  AbLlmModel::{
    caps,
    script,
    index: [0],
    requests: [],
    prompt_chars: [0],
    response_chars: [0],
  }
}

///|
impl @spi.ModelProvider for AbLlmModel with fn capabilities(self : AbLlmModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for AbLlmModel with fn[T : @spi.CancellationToken] complete(
  self : AbLlmModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let idx = self.index[0]
  if idx >= self.script.length() {
    return Err(
      @spi.SpiError::Provider(
        "fixture_script_exhausted|0|0|eval generator-ab llm script exhausted",
      ),
    )
  }
  self.index[0] = idx + 1
  self.requests.push(request)
  let prompt_chars = ab_prompt_chars(request)
  self.prompt_chars[0] = self.prompt_chars[0] + prompt_chars
  let text = self.script[idx]
  self.response_chars[0] = self.response_chars[0] + text.length()
  Ok(
    @spi.ModelResponse::make(
      text,
      @spi.FinishReason::Stop,
      ab_char_usage(prompt_chars, text.length()),
      false,
    ),
  )
}

///|
struct AbModelCache {
  keys : Array[String]
  values : Array[@spi.ModelResponse]
  hits : Array[Int32]
  saves : Array[Int32]
}

///|
fn AbModelCache::make() -> AbModelCache {
  AbModelCache::{ keys: [], values: [], hits: [0], saves: [0], }
}

///|
fn AbModelCache::hooks(self : AbModelCache) -> @usecases.ModelCacheHooks {
  @usecases.ModelCacheHooks::make(
    fn(request) {
      let key = request.fingerprint()
      let mut i = 0
      while i < self.keys.length() {
        if self.keys[i] == key {
          self.hits[0] = self.hits[0] + 1
          return @usecases.ModelCacheLookup::Hit(self.values[i])
        }
        i = i + 1
      }
      @usecases.ModelCacheLookup::Miss
    },
    fn(request, response) {
      let key = request.fingerprint()
      let mut i = 0
      while i < self.keys.length() {
        if self.keys[i] == key {
          return @usecases.ModelCacheStore::Conflict(
            "eval model cache: existing entry kept",
          )
        }
        i = i + 1
      }
      self.keys.push(key)
      self.values.push(response)
      self.saves[0] = self.saves[0] + 1
      @usecases.ModelCacheStore::Stored
    },
  )
}

///|
struct AbDetCache {
  keys : Array[String]
  values : Array[String]
  hits : Array[Int32]
  saves : Array[Int32]
}

///|
fn AbDetCache::make() -> AbDetCache {
  AbDetCache::{ keys: [], values: [], hits: [0], saves: [0], }
}

///|
fn AbDetCache::hooks(self : AbDetCache) -> @usecases.DeterministicCacheHooks {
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
            "eval deterministic cache: existing entry kept",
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
struct AbMetrics {
  pages_accepted : Int32
  pages_failed : Int32
  hard_gate_pages : Int32
  advisory_pages : Int32
  validation_items : Int32
  claims : Int32
  claims_with_evidence : Int32
  markdown_chars : Int32
  partial : Bool
  committed_tokens : Int64
  committed_cost_cents : Int64
  provider_calls : Int32
  model_cache_hits : Int32
  det_cache_hits : Int32
  det_cache_saves : Int32
  prompt_chars : Int32
  response_chars : Int32
  slot_fallback_pages : Int32
  deterministic_fact_ratio_bps : Int32?
  wall_ms : Int64
}

///|
fn ab_collect_metrics(
  report : @usecases.GenerateReport,
  provider_calls : Int32,
  prompt_chars : Int32,
  response_chars : Int32,
  model_cache_hits : Int32,
  det_cache_hits : Int32,
  det_cache_saves : Int32,
  wall_ms : Int64,
) -> AbMetrics {
  let mut hard_gate_pages = 0
  let mut advisory_pages = 0
  let mut validation_items = 0
  let mut claims = 0
  let mut claims_with_evidence = 0
  let mut markdown_chars = 0
  for page in report.pages {
    if !page.success {
      continue
    }
    markdown_chars = markdown_chars + page.markdown.length()
    validation_items = validation_items + page.validation_items.length()
    if page.validation_items.length() > 0 {
      advisory_pages = advisory_pages + 1
    }
    if page.validation_ok {
      hard_gate_pages = hard_gate_pages + 1
    }
    match page.ir_json {
      Some(json) =>
        match @document.PageIr::parse_json(json) {
          Ok(ir) =>
            for block in ir.blocks() {
              match block {
                @document.Block::Claim(claim) => {
                  claims = claims + 1
                  if claim.evidence_ids().length() > 0 {
                    claims_with_evidence = claims_with_evidence + 1
                  }
                }
                _ => ()
              }
            }
          Err(_) => ()
        }
      None => ()
    }
  }
  let mut slot_fallback_pages = 0
  let mut ratio : Int32? = None
  match report.report {
    Some(r) =>
      match r.generation() {
        Some(g) => {
          slot_fallback_pages = g.slot_fallback
          ratio = g.deterministic_fact_ratio_bps
        }
        None => ()
      }
    None => ()
  }
  AbMetrics::{
    pages_accepted: report.accepted_count(),
    pages_failed: report.failed_count(),
    hard_gate_pages,
    advisory_pages,
    validation_items,
    claims,
    claims_with_evidence,
    markdown_chars,
    partial: report.partial,
    committed_tokens: report.committed_tokens,
    committed_cost_cents: report.committed_cost_cents,
    provider_calls,
    model_cache_hits,
    det_cache_hits,
    det_cache_saves,
    prompt_chars,
    response_chars,
    slot_fallback_pages,
    deterministic_fact_ratio_bps: ratio,
    wall_ms,
  }
}

///|
struct AbArm {
  metrics : AbMetrics
  pages : Array[(String, String)]
  slot_ids : Array[String]
}

///|
fn ab_run_llm() -> Result[AbArm, EvalError] {
  let git = match make_git() {
    Ok(g) => g
    Err(e) => return Err(e)
  }
  let base = match make_options("eval-gen-ab-llm") {
    Ok(o) => o
    Err(e) => return Err(e)
  }
  let options = @usecases.GenerateOptions::{
    ..base,
    generator: @document.GeneratorMode::Llm,
  }
  let script : Array[String] = []
  for resp in builtin_script() {
    script.push(resp.text())
  }
  let model = AbLlmModel::make(model_caps(), script)
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let start = mw_eval_now_ms()
  let report = match
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()) {
    Ok(r) => r
    Err(e) => return Err(InvalidFixture("generator-ab llm: " + e.kind()))
  }
  let wall_ms = mw_eval_now_ms() - start
  let metrics = ab_collect_metrics(
    report,
    model.requests.length(),
    model.prompt_chars[0],
    model.response_chars[0],
    0,
    0,
    0,
    wall_ms,
  )
  let pages : Array[(String, String)] = []
  for page in report.pages {
    if page.success {
      pages.push((page.page_id, page.markdown))
    }
  }
  Ok(AbArm::{ metrics, pages, slot_ids: [], })
}

///|
fn ab_run_hybrid(
  run_id : String,
  drop_slot : String,
  model_cache : AbModelCache?,
  det_cache : AbDetCache?,
) -> Result[AbArm, EvalError] {
  let git = match make_git() {
    Ok(g) => g
    Err(e) => return Err(e)
  }
  let base = match make_options(run_id) {
    Ok(o) => o
    Err(e) => return Err(e)
  }
  let options = @usecases.GenerateOptions::{
    ..base,
    generator: @document.GeneratorMode::Hybrid,
  }
  let model = AbHybridModel::make(model_caps(), drop_slot)
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let services = match model_cache {
    Some(cache) => services.with_model_cache(cache.hooks())
    None => services
  }
  let services = match det_cache {
    Some(cache) => services.with_deterministic_cache(cache.hooks())
    None => services
  }
  let start = mw_eval_now_ms()
  let report = match
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()) {
    Ok(r) => r
    Err(e) => return Err(InvalidFixture("generator-ab hybrid: " + e.kind()))
  }
  let wall_ms = mw_eval_now_ms() - start
  let model_cache_hits = match model_cache {
    Some(cache) => cache.hits[0]
    None => 0
  }
  let det_cache_hits = match det_cache {
    Some(cache) => cache.hits[0]
    None => 0
  }
  let det_cache_saves = match det_cache {
    Some(cache) => cache.saves[0]
    None => 0
  }
  let metrics = ab_collect_metrics(
    report,
    model.requests.length(),
    model.prompt_chars[0],
    model.response_chars[0],
    model_cache_hits,
    det_cache_hits,
    det_cache_saves,
    wall_ms,
  )
  let pages : Array[(String, String)] = []
  for page in report.pages {
    if page.success {
      pages.push((page.page_id, page.markdown))
    }
  }
  let slot_ids : Array[String] = []
  for request in model.requests {
    let user = if request.messages().length() >= 2 {
      request.messages()[1].content()
    } else {
      ""
    }
    for slot_id in ab_slot_ids(user) {
      let mut exists = false
      for existing in slot_ids {
        if existing == slot_id {
          exists = true
        }
      }
      if !exists {
        slot_ids.push(slot_id)
      }
    }
  }
  Ok(AbArm::{ metrics, pages, slot_ids, })
}

///|
fn ab_run_deterministic() -> Result[AbArm, EvalError] {
  let git = match make_git() {
    Ok(g) => g
    Err(e) => return Err(e)
  }
  let base = match make_options("eval-gen-ab-deterministic") {
    Ok(o) => o
    Err(e) => return Err(e)
  }
  let options = @usecases.GenerateOptions::{
    ..base,
    generator: @document.GeneratorMode::Deterministic,
  }
  let model = AbHybridModel::make(model_caps(), "")
  let det_cache = AbDetCache::make()
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress).with_deterministic_cache(
    det_cache.hooks(),
  )
  let start = mw_eval_now_ms()
  let report = match
    @usecases.generate(services, options, @spi.FakeCancellationToken::make()) {
    Ok(r) => r
    Err(e) =>
      return Err(InvalidFixture("generator-ab deterministic: " + e.kind()))
  }
  let wall_ms = mw_eval_now_ms() - start
  let metrics = ab_collect_metrics(
    report,
    model.requests.length(),
    model.prompt_chars[0],
    model.response_chars[0],
    0,
    det_cache.hits[0],
    det_cache.saves[0],
    wall_ms,
  )
  let pages : Array[(String, String)] = []
  for page in report.pages {
    if page.success {
      pages.push((page.page_id, page.markdown))
    }
  }
  Ok(AbArm::{ metrics, pages, slot_ids: [], })
}

///|
fn ab_pages_identical(
  left : Array[(String, String)],
  right : Array[(String, String)],
) -> Bool {
  if left.length() != right.length() {
    return false
  }
  for entry in left {
    let mut found = false
    for other in right {
      if other.0 == entry.0 && other.1 == entry.1 {
        found = true
      }
    }
    if !found {
      return false
    }
  }
  true
}

///|
fn ab_metrics_json(m : AbMetrics) -> String {
  let ratio = match m.deterministic_fact_ratio_bps {
    Some(value) => value.to_string()
    None => "null"
  }
  "{" +
  "\"pages_accepted\":" +
  m.pages_accepted.to_string() +
  ",\"pages_failed\":" +
  m.pages_failed.to_string() +
  ",\"hard_gate_pages\":" +
  m.hard_gate_pages.to_string() +
  ",\"advisory_pages\":" +
  m.advisory_pages.to_string() +
  ",\"validation_items\":" +
  m.validation_items.to_string() +
  ",\"claims\":" +
  m.claims.to_string() +
  ",\"claims_with_evidence\":" +
  m.claims_with_evidence.to_string() +
  ",\"markdown_chars\":" +
  m.markdown_chars.to_string() +
  ",\"partial\":" +
  (if m.partial { "true" } else { "false" }) +
  ",\"committed_tokens\":" +
  m.committed_tokens.to_string() +
  ",\"committed_cost_cents\":" +
  m.committed_cost_cents.to_string() +
  ",\"provider_calls\":" +
  m.provider_calls.to_string() +
  ",\"model_cache_hits\":" +
  m.model_cache_hits.to_string() +
  ",\"det_cache_hits\":" +
  m.det_cache_hits.to_string() +
  ",\"det_cache_saves\":" +
  m.det_cache_saves.to_string() +
  ",\"prompt_chars\":" +
  m.prompt_chars.to_string() +
  ",\"response_chars\":" +
  m.response_chars.to_string() +
  ",\"slot_fallback_pages\":" +
  m.slot_fallback_pages.to_string() +
  ",\"deterministic_fact_ratio_bps\":" +
  ratio +
  ",\"wall_ms\":" +
  m.wall_ms.to_string() +
  "}"
}

///|
fn ab_markdown_chars(pages : Array[(String, String)]) -> Int32 {
  let mut total = 0
  for entry in pages {
    total = total + entry.1.length()
  }
  total
}

///|
/// Run the offline generator A/B/C + cache-reuse + slot-ablation evaluation and
/// return one JSON summary line.
pub fn run_generator_ab() -> Result[String, EvalError] {
  let total_start = mw_eval_now_ms()
  let llm = match ab_run_llm() {
    Ok(arm) => arm
    Err(e) => return Err(e)
  }
  let det = match ab_run_deterministic() {
    Ok(arm) => arm
    Err(e) => return Err(e)
  }
  let model_cache = AbModelCache::make()
  let det_cache = AbDetCache::make()
  let hybrid = match
    ab_run_hybrid("eval-gen-ab-hybrid", "", Some(model_cache), Some(det_cache)) {
    Ok(arm) => arm
    Err(e) => return Err(e)
  }
  let hybrid_hits_after_first = model_cache.hits[0]
  let hybrid_det_hits_after_first = det_cache.hits[0]
  let cached = match
    ab_run_hybrid(
      "eval-gen-ab-hybrid-cached",
      "",
      Some(model_cache),
      Some(det_cache),
    ) {
    Ok(arm) => arm
    Err(e) => return Err(e)
  }
  let cache_second_hits = model_cache.hits[0] - hybrid_hits_after_first
  let cache_second_det_hits = det_cache.hits[0] - hybrid_det_hits_after_first
  let identical = ab_pages_identical(hybrid.pages, cached.pages)
  // Leave-one-slot-out ablation rows for every slot requested by the fixture.
  let ablation_rows = StringBuilder()
  let mut ai = 0
  while ai < hybrid.slot_ids.length() {
    let slot_id = hybrid.slot_ids[ai]
    let arm = match
      ab_run_hybrid("eval-gen-ab-ablate-" + ai.to_string(), slot_id, None, None) {
      Ok(value) => value
      Err(e) => return Err(e)
    }
    if ai > 0 {
      ablation_rows.write_string(",")
    }
    let delta = arm.metrics.response_chars - hybrid.metrics.response_chars
    ablation_rows.write_string(
      "{\"slot_id\":" +
      ab_json_string(slot_id) +
      ",\"pages_accepted\":" +
      arm.metrics.pages_accepted.to_string() +
      ",\"hard_gate_pages\":" +
      arm.metrics.hard_gate_pages.to_string() +
      ",\"slot_fallback_pages\":" +
      arm.metrics.slot_fallback_pages.to_string() +
      ",\"slot_fallback_recorded\":" +
      (if arm.metrics.slot_fallback_pages > 0 { "true" } else { "false" }) +
      ",\"provider_calls\":" +
      arm.metrics.provider_calls.to_string() +
      ",\"response_chars\":" +
      arm.metrics.response_chars.to_string() +
      ",\"delta_response_chars\":" +
      delta.to_string() +
      ",\"committed_tokens\":" +
      arm.metrics.committed_tokens.to_string() +
      ",\"committed_cost_cents\":" +
      arm.metrics.committed_cost_cents.to_string() +
      "}",
    )
    ai = ai + 1
  }
  let total_wall = mw_eval_now_ms() - total_start
  Ok(
    "{" +
    "\"mode\":\"generator-ab\"" +
    ",\"offline\":true" +
    ",\"usage_basis\":\"synthetic_chars_div_4_v1\"" +
    ",\"note\":\"offline fake providers and char/4 synthetic token estimates; not real-model measurements\"" +
    ",\"unverified_metrics\":[\"semantic_assertion_support\",\"rubric_readability\",\"real_model_tokens\",\"real_model_cost\",\"real_model_wall_clock\"]" +
    ",\"arms\":{\"a_llm\":" +
    ab_metrics_json(llm.metrics) +
    ",\"b_hybrid\":" +
    ab_metrics_json(hybrid.metrics) +
    ",\"c_deterministic\":" +
    ab_metrics_json(det.metrics) +
    "}" +
    ",\"hybrid_cache_reuse\":{\"second_run_provider_calls\":" +
    cached.metrics.provider_calls.to_string() +
    ",\"second_run_model_cache_hits\":" +
    cache_second_hits.to_string() +
    ",\"second_run_det_cache_hits\":" +
    cache_second_det_hits.to_string() +
    ",\"second_run_committed_tokens\":" +
    cached.metrics.committed_tokens.to_string() +
    ",\"second_run_pages_identical\":" +
    (if identical { "true" } else { "false" }) +
    ",\"first_run_det_cache_saves\":" +
    det_cache.saves[0].to_string() +
    "}" +
    ",\"slot_ablation\":[" +
    ablation_rows.to_string() +
    "]" +
    ",\"ablation_full_response_chars\":" +
    hybrid.metrics.response_chars.to_string() +
    ",\"fixture_markdown_chars\":{\"a_llm\":" +
    ab_markdown_chars(llm.pages).to_string() +
    ",\"b_hybrid\":" +
    ab_markdown_chars(hybrid.pages).to_string() +
    ",\"c_deterministic\":" +
    ab_markdown_chars(det.pages).to_string() +
    "}" +
    ",\"wall_ms\":" +
    total_wall.to_string() +
    "}",
  )
}
