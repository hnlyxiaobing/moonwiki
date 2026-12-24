// L3 rubric judge harness (architecture §8.2/§8.4, product spec §9.2).
//
// The harness is offline and reproducible:
//   - the judge is an injected `@spi.ModelProvider` (Recording for a scripted
//     run, Replay for the reproducibility proof); nothing here opens a socket,
//     reads the clock, or reads a process environment variable;
//   - a fixed judge configuration (model/revision/temperature + prompt version)
//     is part of the report and of the judge fingerprint;
//   - each page is judged `runs` times and the page score is the median of the
//     per-run deterministic scores, with the population variance reported;
//   - unexpected judge output is never scored as zero: it is reported as an
//     unscored sample with a reason;
//   - provider errors (ReplayMiss / ReplayConsumed / ScriptExhausted / other)
//     are surfaced as explicit `JudgeError`s, never swallowed into a pass.
//
// Caching: `JudgeCache` stores the raw judge texts keyed by judge fingerprint +
// page identity. A changed judge fingerprint (model/revision/temperature/
// prompt/rubric version) or a changed sample count invalidates the entries and
// is recorded in the report's `cache_invalidations`, so a stale calibration
// result can never masquerade as a fresh one.

///|
/// Errors raised by the L3 judge harness. `kind` is a stable machine-readable
/// tag; the CLI maps it to an exit code and every failure is explicit.
pub(all) enum JudgeError {
  InvalidConfig(String)
  InvalidRubric(String)
  InvalidFixture(String)
  InvalidJudgeOutput(String)
  ReplayFailed(String)
  ScriptExhausted(String)
  ProviderFailed(String)
  BudgetExceeded(String)
}

///|
pub fn JudgeError::kind(self : JudgeError) -> String {
  match self {
    InvalidConfig(_) => "invalid_config"
    InvalidRubric(_) => "invalid_rubric"
    InvalidFixture(_) => "invalid_fixture"
    InvalidJudgeOutput(_) => "invalid_judge_output"
    ReplayFailed(_) => "replay_failed"
    ScriptExhausted(_) => "script_exhausted"
    ProviderFailed(_) => "provider_failed"
    BudgetExceeded(_) => "budget_exceeded"
  }
}

///|
pub fn JudgeError::message(self : JudgeError) -> String {
  match self {
    InvalidConfig(m) => m
    InvalidRubric(m) => m
    InvalidFixture(m) => m
    InvalidJudgeOutput(m) => m
    ReplayFailed(m) => m
    ScriptExhausted(m) => m
    ProviderFailed(m) => m
    BudgetExceeded(m) => m
  }
}

///|
/// Machine-parseable single-line JSON object for a judge error (stderr).
pub fn JudgeError::to_json(self : JudgeError) -> String {
  "{\"kind\":" +
  json_str(self.kind()) +
  ",\"message\":" +
  json_str(self.message()) +
  "}"
}

///|
/// The fixed judge configuration recorded in every report. `revision` is
/// required (not optional) so a report can never omit what was measured.
pub(all) struct JudgeConfig {
  model : String
  revision : String
  temperature : Double
  prompt_version : String
}

///|
/// Build and validate a fixed judge configuration.
pub fn JudgeConfig::make(
  model : String,
  revision : String,
  temperature : Double,
  prompt_version : String,
) -> Result[JudgeConfig, JudgeError] {
  if model.length() == 0 {
    return Err(InvalidConfig("judge model is empty"))
  }
  if revision.length() == 0 {
    return Err(InvalidConfig("judge revision is empty"))
  }
  if prompt_version.length() == 0 {
    return Err(InvalidConfig("judge prompt version is empty"))
  }
  if temperature < 0.0 || temperature > 2.0 {
    return Err(InvalidConfig("judge temperature must be in [0.0, 2.0]"))
  }
  Ok(JudgeConfig::{ model, revision, temperature, prompt_version, })
}

///|
/// Deterministic judge fingerprint: model + revision + temperature + prompt
/// version + the rubric identity being judged. Any change invalidates replay
/// recordings and cached judge outputs instead of silently reusing them.
pub fn rubric_judge_fingerprint(
  config : JudgeConfig,
  rubric : Rubric,
) -> String {
  hash_string(
    "rubric|" +
    rubric.id +
    "|" +
    rubric.version +
    "|" +
    config.model +
    "|" +
    config.revision +
    "|" +
    config.temperature.to_string() +
    "|" +
    config.prompt_version,
  )
}

// ---------------------------------------------------------------------------
// Judge cache
// ---------------------------------------------------------------------------

///|
/// Raw judge texts cached for one (judge fingerprint, page) pair.
struct JudgeCacheEntry {
  key : String
  fingerprint : String
  outputs : Array[String]
}

///|
/// In-memory, caller-owned cache of raw judge texts. No global state: the
/// harness never stores anything at module level.
pub struct JudgeCache {
  entries : Array[JudgeCacheEntry]
  mut last_fingerprint : String?
  invalidations : Array[String]
}

///|
/// A fresh empty judge cache.
pub fn JudgeCache::make() -> JudgeCache {
  JudgeCache::{ entries: [], last_fingerprint: None, invalidations: [], }
}

///|
/// Number of cached page entries (0 after an invalidation).
pub fn JudgeCache::entry_count(self : JudgeCache) -> Int32 {
  self.entries.length()
}

///|
/// Total invalidation events observed by this cache (monotonic, for the report).
pub fn JudgeCache::invalidation_count(self : JudgeCache) -> Int32 {
  self.invalidations.length()
}

///|
/// Key of one cached page result: judge fingerprint + page identity + body hash.
fn cache_key(
  fingerprint : String,
  page_id : String,
  markdown : String,
) -> String {
  hash_string(fingerprint + "|" + page_id + "|" + hash_string(markdown))
}

///|
/// Look up cached judge texts, requiring the exact sample count. A stale
/// fingerprint or a different sample count is a miss (the entry is evicted by
/// `cache_prepare` on fingerprint change; sample-count changes are misses).
fn cache_lookup(
  cache : JudgeCache,
  key : String,
  fingerprint : String,
  runs : Int32,
) -> Array[String]? {
  for entry in cache.entries {
    if entry.key == key && entry.fingerprint == fingerprint {
      if entry.outputs.length() == runs {
        return Some(entry.outputs)
      }
    }
  }
  None
}

///|
fn cache_put(
  cache : JudgeCache,
  key : String,
  fingerprint : String,
  outputs : Array[String],
) -> Unit {
  cache.entries.push(JudgeCacheEntry::{
    key,
    fingerprint,
    outputs: outputs.copy(),
  })
}

///|
/// Prepare the cache for a run with `fingerprint`: a changed fingerprint evicts
/// every entry and records one explicit invalidation message per changed
/// transition. Returns this run's invalidation messages for the report.
fn cache_prepare(cache : JudgeCache, fingerprint : String) -> Array[String] {
  let messages : Array[String] = []
  let changed = match cache.last_fingerprint {
    Some(previous) => previous != fingerprint
    None => false
  }
  if changed {
    let previous = match cache.last_fingerprint {
      Some(p) => p
      None => ""
    }
    let message = "judge invocation invalidated: fingerprint changed from " +
      previous +
      " to " +
      fingerprint
    messages.push(message)
    cache.invalidations.push(message)
    cache.entries.clear()
  }
  cache.last_fingerprint = Some(fingerprint)
  messages
}

// ---------------------------------------------------------------------------
// Judge invocation
// ---------------------------------------------------------------------------

///|
/// Map a provider SPI error to an explicit judge error. Miss/consumed/exhausted
/// are distinct kinds, so a strict replay can never quietly pass.
fn judge_error_of_spi(error : @spi.SpiError) -> JudgeError {
  match error {
    @spi.SpiError::ReplayMiss(key) => ReplayFailed("replay miss: " + key)
    @spi.SpiError::ReplayConsumed(key) =>
      ReplayFailed("replay consumed: " + key)
    @spi.SpiError::ScriptExhausted(detail) =>
      ScriptExhausted("script exhausted: " + detail)
    @spi.SpiError::Cancelled => ProviderFailed("judge provider was cancelled")
    @spi.SpiError::Provider(detail) => ProviderFailed("provider: " + detail)
    other => ProviderFailed(other.message())
  }
}

///|
/// Hard token budget guard for live judge calls. Wraps a per-instance
/// `BudgetLedger` (no global state): every provider call reserves the
/// worst-case prompt estimate + `max_output_tokens` before invocation, settles
/// with actual input+output usage on success, and calls `release_unknown` on
/// failure so unknown-usage attempts still consume cap headroom (ADR-019/046).
pub struct JudgeBudget {
  ledger : @runner.BudgetLedger
  next_seq : Array[Int32]
}

///|
pub fn JudgeBudget::make(max_tokens : Int64) -> Result[JudgeBudget, JudgeError] {
  if max_tokens <= 0L {
    return Err(InvalidConfig("judge max_tokens must be > 0"))
  }
  Ok(JudgeBudget::{
    ledger: @runner.BudgetLedger::make(@runner.BudgetCaps::make(max_tokens, 0L)),
    next_seq: [0],
  })
}

///|
pub fn JudgeBudget::max_tokens(self : JudgeBudget) -> Int64 {
  self.ledger.caps().max_tokens()
}

///|
pub fn JudgeBudget::committed_tokens(self : JudgeBudget) -> Int64 {
  self.ledger.committed_tokens()
}

///|
pub fn JudgeBudget::unknown_reserved_tokens(self : JudgeBudget) -> Int64 {
  self.ledger.unknown_reserved_tokens()
}

///|
pub fn JudgeBudget::unknown_attempts(self : JudgeBudget) -> Int64 {
  self.ledger.unknown_attempts()
}

///|
/// Budget already consumed or reserved as unknown (committed + unknown +
/// still-pending). `BudgetLedger::reserve` alone ignores `unknown_reserved_tokens`
/// in its cap check, so `JudgeBudget` enforces this sum explicitly before each
/// reserve.
pub fn JudgeBudget::accounted_tokens(self : JudgeBudget) -> Int64 {
  self.ledger.committed_tokens() +
  self.ledger.unknown_reserved_tokens() +
  self.ledger.pending_tokens()
}

///|
pub fn JudgeBudget::is_idle(self : JudgeBudget) -> Bool {
  self.ledger.is_idle()
}

///|
fn JudgeBudget::reserve_worst_case(
  self : JudgeBudget,
  request : @spi.ModelRequest,
) -> Result[String, JudgeError] {
  let mut prompt_chars : Int64 = 0L
  for message in request.messages() {
    prompt_chars = prompt_chars + message.content().length().to_int64()
  }
  let output_ceiling = match request.max_output_tokens() {
    Some(value) => value.to_int64()
    None => 8192L
  }
  let reserve_tokens = prompt_chars / 4L + 64L + output_ceiling
  let cap = self.max_tokens()
  let accounted = self.accounted_tokens()
  if accounted + reserve_tokens > cap {
    return Err(
      BudgetExceeded(
        "judge token budget exceeded before call: accounted=" +
        accounted.to_string() +
        " reserve=" +
        reserve_tokens.to_string() +
        " cap=" +
        cap.to_string(),
      ),
    )
  }
  let id = "judge-" + self.next_seq[0].to_string()
  self.next_seq[0] = self.next_seq[0] + 1
  match self.ledger.reserve(id, reserve_tokens, 0L) {
    Ok(_) => Ok(id)
    Err(e) => Err(BudgetExceeded("judge reserve rejected: " + e.message()))
  }
}

///|
fn[M : @spi.ModelProvider] judge_budget_complete(
  budget : JudgeBudget,
  provider : M,
  request : @spi.ModelRequest,
) -> Result[@spi.ModelResponse, JudgeError] {
  let reserve_id = match budget.reserve_worst_case(request) {
    Ok(id) => id
    Err(e) => return Err(e)
  }
  let cancel = @spi.FakeCancellationToken::make()
  match provider.complete(request, cancel) {
    Ok(response) => {
      let usage = response.usage()
      let actual = usage.input_tokens().to_int64() +
        usage.output_tokens().to_int64()
      if budget.ledger.settle(reserve_id, actual, 0L) is Err(e) {
        let _ = budget.ledger.release_unknown(reserve_id)
        return Err(BudgetExceeded("judge settle failed: " + e.message()))
      }
      if budget.committed_tokens() + budget.unknown_reserved_tokens() >
        budget.max_tokens() {
        return Err(
          BudgetExceeded(
            "judge token usage exceeded cap after settle: spent=" +
            (budget.committed_tokens() + budget.unknown_reserved_tokens()).to_string() +
            " cap=" +
            budget.max_tokens().to_string(),
          ),
        )
      }
      Ok(response)
    }
    Err(error) => {
      let _ = budget.ledger.release_unknown(reserve_id)
      Err(judge_error_of_spi(error))
    }
  }
}

///|
/// Call the injected model provider once. Cancellation comes from a fake token;
/// the harness has no clock and no real network path. When `budget` is supplied
/// the call is guarded by `reserve`/`settle`/`release_unknown` and a hard token
/// cap; without it (offline scripted/replay calibration) behavior is unchanged.
fn[M : @spi.ModelProvider] call_judge(
  provider : M,
  request : @spi.ModelRequest,
  budget? : JudgeBudget,
) -> Result[@spi.ModelResponse, JudgeError] {
  match budget {
    Some(b) => judge_budget_complete(b, provider, request)
    None => {
      let cancel = @spi.FakeCancellationToken::make()
      match provider.complete(request, cancel) {
        Ok(response) => Ok(response)
        Err(error) => Err(judge_error_of_spi(error))
      }
    }
  }
}

///|
fn make_message(role : @spi.MessageRole, content : String) -> @spi.Message {
  // Non-empty fixture prompts; an empty message is an internal fixture bug.
  match @spi.Message::make(role, content, None) {
    Ok(message) => message
    Err(_) => abort("eval: judge prompt message cannot be empty")
  }
}

///|
/// Build the deterministic judge request for one page sample. The request id
/// embeds the judge fingerprint so a replay from a different judge
/// configuration misses by request id *and* by fingerprint.
fn make_rubric_judge_request(
  rubric : Rubric,
  config : JudgeConfig,
  fingerprint : String,
  page_id : String,
  markdown : String,
  run_index : Int32,
) -> Result[@spi.ModelRequest, JudgeError] {
  let messages = [
    make_message(@spi.MessageRole::System, rubric_system_prompt(rubric)),
    make_message(
      @spi.MessageRole::User,
      rubric_user_prompt(rubric, page_id, markdown),
    ),
  ]
  match
    @spi.ModelRequest::make(
      "rubric-judge:" +
      fingerprint +
      ":" +
      page_id +
      ":run" +
      run_index.to_string(),
      config.model,
      Some(config.revision),
      None,
      Some("en"),
      Some(config.temperature),
      Some(2048),
      messages,
    ) {
    Ok(request) => Ok(request)
    Err(error) => Err(InvalidConfig("judge request: " + error.message()))
  }
}

// ---------------------------------------------------------------------------
// Judge output parsing (strict, deterministic)
// ---------------------------------------------------------------------------

///|
/// Allowed top-level keys of a rubric judge output object.
fn rubric_output_is_allowed(key : String) -> Bool {
  key == "dimensions" || key == "rationale"
}

///|
/// Parse a rubric judge output. The schema is strict:
///   {"dimensions":{"<dimension-id>": <integer grade>, ...}, "rationale": "..."}
/// Unknown/duplicate keys, missing or extra dimensions and non-integer or
/// out-of-range grades are errors. JSON parse is duplicate-key rejecting.
pub fn parse_rubric_judge_output(
  rubric : Rubric,
  text : String,
) -> Result[Array[DimensionGrade], String] {
  let parsed = @json.parse(text, reject_duplicate_keys=true) catch {
    _ => return Err("judge output is not valid JSON")
  }
  let object = match parsed {
    @json.Json::Object(map) => map
    _ => return Err("judge output is not a JSON object")
  }
  let unknown : Array[String] = []
  for entry in object.iter() {
    let key = entry.0
    if !rubric_output_is_allowed(key) {
      unknown.push(key)
    }
  }
  if unknown.length() > 0 {
    unknown.sort_by(fn(a : String, b : String) -> Int32 { a.lexical_compare(b) })
    return Err("judge output has unknown field: " + unknown[0])
  }
  let dimensions_json = match object.get("dimensions") {
    Some(value) => value
    None => return Err("judge output is missing field: dimensions")
  }
  let grades_map = match dimensions_json {
    @json.Json::Object(map) => map
    _ => return Err("judge dimensions is not a JSON object")
  }
  match object.get("rationale") {
    Some(@json.Json::String(_)) => ()
    Some(_) => return Err("judge rationale is not a string")
    None => ()
  }
  let grades : Array[DimensionGrade] = []
  for dim in rubric.dimensions {
    let grade_json = match grades_map.get(dim.id) {
      Some(value) => value
      None => return Err("judge output is missing dimension: " + dim.id)
    }
    let grade = match grade_json {
      @json.Json::Number(n, ..) => {
        if n != n.floor() {
          return Err(
            "judge grade for dimension " + dim.id + " is not an integer",
          )
        }
        let g = n.to_int()
        if g < rubric.min_grade || g > rubric.max_grade {
          return Err(
            "judge grade for dimension " +
            dim.id +
            " is outside [" +
            rubric.min_grade.to_string() +
            "," +
            rubric.max_grade.to_string() +
            "]",
          )
        }
        g
      }
      _ =>
        return Err("judge grade for dimension " + dim.id + " is not a number")
    }
    grades.push(DimensionGrade::{ id: dim.id, grade, })
  }
  let extra : Array[String] = []
  for entry in grades_map.iter() {
    let key = entry.0
    match rubric.dimension(key) {
      Some(_) => ()
      None => extra.push(key)
    }
  }
  if extra.length() > 0 {
    extra.sort_by(fn(a : String, b : String) -> Int32 { a.lexical_compare(b) })
    return Err("judge output has unknown dimension: " + extra[0])
  }
  Ok(grades)
}

// ---------------------------------------------------------------------------
// Report types
// ---------------------------------------------------------------------------

///|
/// Per-dimension summary: median judge grade across runs and its 0..100 score.
pub(all) struct RubricDimensionReport {
  id : String
  weight : Int32
  median_grade : Double?
  score : Double?
}

///|
/// Per-page summary of the repeated judge runs.
pub(all) struct RubricPageReport {
  page_id : String
  scored : Bool
  run_scores : Array[Double?]
  score : Double?
  variance : Double?
  samples : Int32
  unscored : Int32
  expected_score : Double?
  expected_variance : Double?
  matches_expected : Bool
  dimensions : Array[RubricDimensionReport]
  reasons : Array[String]
}

///|
/// Machine-parseable L3 rubric report (one JSON object, NDJSON-friendly).
pub(all) struct RubricReport {
  fixture : String
  rubric_id : String
  rubric_version : String
  judge : JudgeConfig
  judge_fingerprint : String
  runs : Int32
  page_count : Int32
  scoring_rule : String
  pages : Array[RubricPageReport]
  aggregate_run_scores : Array[Double?]
  aggregate_score : Double?
  aggregate_variance : Double?
  expected_aggregate_score : Double?
  aggregate_matches_expected : Bool
  unscored_pages : Int32
  cache_hits : Int32
  cache_misses : Int32
  cache_invalidations : Array[String]
  judge_input_tokens : Int32
  judge_output_tokens : Int32
  judge_usage_estimated : Bool
  passed : Bool
  status : String
  baseline_status : String
  notes : Array[String]
  failures : Array[String]
}

///|
/// Stable description of the deterministic scoring rule recorded in reports.
pub fn rubric_scoring_rule() -> String {
  "grade_to_0_100_linear|weighted_sum|median_over_runs|population_variance|no_imputation_for_unscored"
}

///|
fn expected_match(actual : Double?, expected : Double?) -> Bool {
  match (actual, expected) {
    (None, None) => true
    (Some(a), Some(e)) => (a - e).abs() < 0.0001
    _ => false
  }
}

///|
/// Serialize a dimension report object.
fn dimension_report_json(dim : RubricDimensionReport) -> String {
  "{\"id\":" +
  json_str(dim.id) +
  ",\"weight\":" +
  dim.weight.to_string() +
  ",\"median_grade\":" +
  json_opt_num(dim.median_grade) +
  ",\"score\":" +
  json_opt_num(dim.score) +
  "}"
}

///|
/// Serialize a page report object.
fn page_report_json(page : RubricPageReport) -> String {
  let mut dims = ""
  let mut first = true
  for dim in page.dimensions {
    if !first {
      dims = dims + ","
    }
    first = false
    dims = dims + dimension_report_json(dim)
  }
  "{\"page_id\":" +
  json_str(page.page_id) +
  ",\"scored\":" +
  bool_str(page.scored) +
  ",\"run_scores\":" +
  json_opt_num_list(page.run_scores) +
  ",\"score\":" +
  json_opt_num(page.score) +
  ",\"variance\":" +
  json_opt_num(page.variance) +
  ",\"samples\":" +
  page.samples.to_string() +
  ",\"unscored\":" +
  page.unscored.to_string() +
  ",\"expected_score\":" +
  json_opt_num(page.expected_score) +
  ",\"expected_variance\":" +
  json_opt_num(page.expected_variance) +
  ",\"matches_expected\":" +
  bool_str(page.matches_expected) +
  ",\"dimensions\":[" +
  dims +
  "],\"reasons\":" +
  json_str_list(page.reasons) +
  "}"
}

///|
/// Serialize the L3 rubric report as a single-line JSON object.
pub fn RubricReport::to_json(self : RubricReport) -> String {
  let mut pages = ""
  let mut first = true
  for page in self.pages {
    if !first {
      pages = pages + ","
    }
    first = false
    pages = pages + page_report_json(page)
  }
  "{\"kind\":\"rubric_judge\",\"fixture\":" +
  json_str(self.fixture) +
  ",\"rubric_id\":" +
  json_str(self.rubric_id) +
  ",\"rubric_version\":" +
  json_str(self.rubric_version) +
  ",\"judge_model\":" +
  json_str(self.judge.model) +
  ",\"judge_revision\":" +
  json_str(self.judge.revision) +
  ",\"judge_temperature\":" +
  json_num(self.judge.temperature) +
  ",\"judge_prompt_version\":" +
  json_str(self.judge.prompt_version) +
  ",\"judge_fingerprint\":" +
  json_str(self.judge_fingerprint) +
  ",\"runs\":" +
  self.runs.to_string() +
  ",\"page_count\":" +
  self.page_count.to_string() +
  ",\"scoring_rule\":" +
  json_str(self.scoring_rule) +
  ",\"pages\":[" +
  pages +
  "],\"aggregate_run_scores\":" +
  json_opt_num_list(self.aggregate_run_scores) +
  ",\"aggregate_score\":" +
  json_opt_num(self.aggregate_score) +
  ",\"aggregate_variance\":" +
  json_opt_num(self.aggregate_variance) +
  ",\"expected_aggregate_score\":" +
  json_opt_num(self.expected_aggregate_score) +
  ",\"aggregate_matches_expected\":" +
  bool_str(self.aggregate_matches_expected) +
  ",\"unscored_pages\":" +
  self.unscored_pages.to_string() +
  ",\"cache_hits\":" +
  self.cache_hits.to_string() +
  ",\"cache_misses\":" +
  self.cache_misses.to_string() +
  ",\"cache_invalidations\":" +
  json_str_list(self.cache_invalidations) +
  ",\"judge_usage\":{\"input_tokens\":" +
  self.judge_input_tokens.to_string() +
  ",\"output_tokens\":" +
  self.judge_output_tokens.to_string() +
  ",\"estimated\":" +
  bool_str(self.judge_usage_estimated) +
  "},\"passed\":" +
  bool_str(self.passed) +
  ",\"status\":" +
  json_str(self.status) +
  ",\"baseline_status\":" +
  json_str(self.baseline_status) +
  ",\"notes\":" +
  json_str_list(self.notes) +
  ",\"failures\":" +
  json_str_list(self.failures) +
  "}"
}

// ---------------------------------------------------------------------------
// Run harness
// ---------------------------------------------------------------------------

///|
/// Find a dimension grade in a parsed sample (None if absent).
fn find_dimension_grade(
  grades : Array[DimensionGrade],
  dimension_id : String,
) -> Int32? {
  for grade in grades {
    if grade.id == dimension_id {
      return Some(grade.grade)
    }
  }
  None
}

///|
/// Score one page over its repeated judge samples. Unparseable or invalid
/// outputs are recorded as unscored samples with a reason; no zero imputation.
fn build_page_report(
  rubric : Rubric,
  page : RubricFixturePage,
  outputs : Array[String],
) -> RubricPageReport {
  let run_scores : Array[Double?] = []
  let parsed_runs : Array[Array[DimensionGrade]?] = []
  let reasons : Array[String] = []
  let mut index = 0
  for text in outputs {
    let prefix = "run " + index.to_string() + ": "
    match parse_rubric_judge_output(rubric, text) {
      Err(reason) => {
        run_scores.push(None)
        parsed_runs.push(None)
        reasons.push(prefix + reason)
      }
      Ok(grades) =>
        match rubric_score(rubric, grades) {
          Err(error) => {
            run_scores.push(None)
            parsed_runs.push(None)
            reasons.push(prefix + error.message())
          }
          Ok(score) => {
            run_scores.push(Some(score))
            parsed_runs.push(Some(grades))
          }
        }
    }
    index = index + 1
  }
  let scored_values : Array[Double] = []
  for sample in run_scores {
    match sample {
      Some(score) => scored_values.push(score)
      None => ()
    }
  }
  let scored = run_scores.length() > 0 &&
    scored_values.length() == run_scores.length()
  let score = if scored { median_of(scored_values) } else { None }
  let variance = if scored { population_variance(scored_values) } else { None }
  let dimensions : Array[RubricDimensionReport] = []
  for dim in rubric.dimensions {
    let grades : Array[Double] = []
    for parsed in parsed_runs {
      match parsed {
        Some(sample_grades) =>
          match find_dimension_grade(sample_grades, dim.id) {
            Some(grade) => grades.push(grade.to_double())
            None => ()
          }
        None => ()
      }
    }
    let median_grade = median_of(grades)
    let dimension_score = match median_grade {
      Some(grade) => Some(grade_value_to_score(rubric, grade))
      None => None
    }
    dimensions.push(RubricDimensionReport::{
      id: dim.id,
      weight: dim.weight,
      median_grade,
      score: dimension_score,
    })
  }
  let score_ok = match page.expected_score {
    None => true
    Some(expected) => expected_match(score, Some(expected))
  }
  let variance_ok = match page.expected_variance {
    None => true
    Some(expected) => expected_match(variance, Some(expected))
  }
  RubricPageReport::{
    page_id: page.page_id,
    scored,
    run_scores,
    score,
    variance,
    samples: run_scores.length(),
    unscored: run_scores.length() - scored_values.length(),
    expected_score: page.expected_score,
    expected_variance: page.expected_variance,
    matches_expected: score_ok && variance_ok,
    dimensions,
    reasons,
  }
}

///|
/// Run the fixed rubric judge for `runs` repetitions per page against every page
/// in `fixture`, using the injected provider. `cache` is caller-owned; a fresh
/// cache means no cache hits.
pub fn[M : @spi.ModelProvider] run_rubric_with_provider(
  fixture : RubricFixture,
  rubric : Rubric,
  config : JudgeConfig,
  runs : Int32,
  provider : M,
  cache : JudgeCache,
  budget? : JudgeBudget,
) -> Result[RubricReport, JudgeError] {
  if runs < 1 {
    return Err(InvalidConfig("runs must be >= 1"))
  }
  if fixture.pages.length() == 0 {
    return Err(InvalidFixture("rubric fixture has no pages: " + fixture.name))
  }
  if rubric.weight_total() <= 0 {
    return Err(InvalidRubric("rubric weights must be positive"))
  }
  let fingerprint = rubric_judge_fingerprint(config, rubric)
  let cache_invalidations = cache_prepare(cache, fingerprint)
  let mut cache_hits = 0
  let mut cache_misses = 0
  let mut judge_input_tokens = 0
  let mut judge_output_tokens = 0
  let mut judge_usage_estimated = false
  let page_reports : Array[RubricPageReport] = []
  for page in fixture.pages {
    let key = cache_key(fingerprint, page.page_id, page.markdown)
    let outputs = match cache_lookup(cache, key, fingerprint, runs) {
      Some(cached) => {
        cache_hits = cache_hits + 1
        cached
      }
      None => {
        cache_misses = cache_misses + 1
        let collected : Array[String] = []
        let mut run_index = 0
        while run_index < runs {
          let request = match
            make_rubric_judge_request(
              rubric,
              config,
              fingerprint,
              page.page_id,
              page.markdown,
              run_index,
            ) {
            Ok(value) => value
            Err(error) => return Err(error)
          }
          let response = match call_judge(provider, request, budget?) {
            Ok(value) => value
            Err(error) => return Err(error)
          }
          judge_input_tokens = judge_input_tokens +
            response.usage().input_tokens()
          judge_output_tokens = judge_output_tokens +
            response.usage().output_tokens()
          if response.usage_estimated() {
            judge_usage_estimated = true
          }
          collected.push(response.text())
          run_index = run_index + 1
        }
        cache_put(cache, key, fingerprint, collected)
        collected
      }
    }
    page_reports.push(build_page_report(rubric, page, outputs))
  }
  // Aggregate: one mean per run over the pages scored in that run, then the
  // median and population variance of those per-run aggregates.
  let aggregate_run_scores : Array[Double?] = []
  let mut run_index = 0
  while run_index < runs {
    let per_page : Array[Double] = []
    for page in page_reports {
      match page.run_scores[run_index] {
        Some(score) => per_page.push(score)
        None => ()
      }
    }
    if per_page.length() == 0 {
      aggregate_run_scores.push(None)
    } else {
      let mut sum = 0.0
      for value in per_page {
        sum = sum + value
      }
      aggregate_run_scores.push(Some(sum / per_page.length().to_double()))
    }
    run_index = run_index + 1
  }
  let aggregate_values : Array[Double] = []
  for sample in aggregate_run_scores {
    match sample {
      Some(value) => aggregate_values.push(value)
      None => ()
    }
  }
  let aggregate_score = median_of(aggregate_values)
  let aggregate_variance = population_variance(aggregate_values)
  let aggregate_matches_expected = match fixture.expected_aggregate {
    None => true
    Some(expected) => expected_match(aggregate_score, Some(expected))
  }
  let failures : Array[String] = []
  let mut unscored_pages = 0
  for page in page_reports {
    if page.unscored > 0 {
      unscored_pages = unscored_pages + 1
      for reason in page.reasons {
        failures.push("page " + page.page_id + " " + reason)
      }
    }
    if !page.matches_expected {
      failures.push(
        "page " +
        page.page_id +
        " score mismatch: expected " +
        json_opt_num(page.expected_score) +
        " got " +
        json_opt_num(page.score),
      )
    }
  }
  if !aggregate_matches_expected {
    failures.push(
      "aggregate score mismatch: expected " +
      json_opt_num(fixture.expected_aggregate) +
      " got " +
      json_opt_num(aggregate_score),
    )
  }
  let notes : Array[String] = [
    "offline calibration: the judge is an injected Recording/Replay provider over fixed scripted outputs; no real judge API was called",
    "baseline comparison is unverified; publicly published competitor numbers are single runs and are not treated as an industry average",
  ]
  let passed = unscored_pages == 0 &&
    failures.length() == 0 &&
    aggregate_matches_expected
  Ok(RubricReport::{
    fixture: fixture.name,
    rubric_id: rubric.id,
    rubric_version: rubric.version,
    judge: config,
    judge_fingerprint: fingerprint,
    runs,
    page_count: page_reports.length(),
    scoring_rule: rubric_scoring_rule(),
    pages: page_reports,
    aggregate_run_scores,
    aggregate_score,
    aggregate_variance,
    expected_aggregate_score: fixture.expected_aggregate,
    aggregate_matches_expected,
    unscored_pages,
    cache_hits,
    cache_misses,
    cache_invalidations,
    judge_input_tokens,
    judge_output_tokens,
    judge_usage_estimated,
    passed,
    status: "unverified_offline_fixture",
    baseline_status: "unverified",
    notes,
    failures,
  })
}
