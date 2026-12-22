// Offline zero-model performance profiler (ADR-033 Phase 0).
//
// Runs the real generate pipeline against a local repository with the default
// offline assembly (RecordingModelProvider with an empty script), so the
// non-model phases (source/snapshot/graph/plan/context) execute in full while
// model calls fail immediately without any network or clock dependency in
// product code. Phase timings are derived from the event sink's own clock;
// index export is timed around the additive export facade. The output is one
// deterministic-format JSON line (timings are measured, so values vary by run).

///|
extern "c" fn mw_eval_now_ms() -> Int64 = "moonwiki_eval_now_ms"

///|
struct PerfEvent {
  kind : String
  stage : String
  detail : String
  ts_ms : Int64
}

///|
struct PerfSink {
  events : Array[PerfEvent]
}

///|
pub impl @spi.ProgressSink for PerfSink with fn emit(
  self : PerfSink,
  event : @spi.RunEvent,
) -> Result[Unit, @spi.SpiError] {
  let stage = match event.payload() {
    @spi.RunEventPayload::Stage(s) => s
    _ => ""
  }
  let detail = match event.payload() {
    @spi.RunEventPayload::Metric(name, value) =>
      name + "=" + value.to_int64().to_string()
    @spi.RunEventPayload::Text(text) => text
    _ => ""
  }
  self.events.push(PerfEvent::{
    kind: event.kind(),
    stage,
    detail,
    ts_ms: mw_eval_now_ms(),
  })
  Ok(())
}

///|
fn perf_json_escape(text : String) -> String {
  let out = StringBuilder()
  for c in text {
    if c == '"' {
      out.write_string("\\\"")
    } else if c == '\\' {
      out.write_string("\\\\")
    } else if c.to_int() < 32 {
      out.write_string(" ")
    } else {
      out.write_char(c)
    }
  }
  out.to_string()
}

///|
fn parse_i64_decimal(text : String) -> Int64? {
  if text.length() == 0 {
    return None
  }
  let mut value = 0L
  for c in text {
    let code = c.to_int()
    if code < 48 || code > 57 {
      return None
    }
    value = value * 10L + (code - 48).to_int64()
  }
  Some(value)
}

///|
/// Run the offline perf profile for `target` and return one JSON line.
pub fn run_perf_profile(target : String) -> Result[String, EvalError] {
  let source = match @session.make_local_source(target, "") {
    Ok(s) => s
    Err(e) => return Err(InvalidFixture("perf source: " + e.kind()))
  }
  let policy = match
    @spi.InventoryPolicy::make([], [".qoder/**"], 50_000, 1_073_741_824) {
    Ok(p) => p
    Err(e) => return Err(InvalidFixture("perf policy: " + e.message()))
  }
  let session = @session.Session::open_default(
    "perf-model", "perf-provider", "zh",
  )
  let sink = PerfSink::{ events: [], }
  let cancel = @spi.FakeCancellationToken::make()
  let base = @session.GenerateOptions::default(
    "perf-generate", source, policy, "perf-model", "perf-provider", "zh", "1970-01-01T00:00:00Z",
  )
  let options = @session.GenerateOptions::{
    ..base,
    tool_version: "moonwiki perf",
  }
  let git = @git.GitCliAccess::system()
  let model = @spi.RecordingModelProvider::make(model_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let marks : Array[(String, Int64)] = []
  let services = @usecases.Services::with_profile_hook(
    @usecases.Services::make(git, model, embedding, sink),
    fn(name : String) { marks.push((name, mw_eval_now_ms())) },
  )
  let generate_start = mw_eval_now_ms()
  let generated = @usecases.generate(services, options, cancel)
  let generate_ok = match generated {
    Ok(_) => true
    Err(_) => false
  }
  let generate_total_ms = mw_eval_now_ms() - generate_start
  let materialization = match generated {
    Ok(report) => report.index_materialization
    Err(_) => None
  }
  // Phase durations from event timestamps (the event sink injects its own
  // monotonic ms clock; product code remains clock-free).
  let phase_starts : Map[String, Int64] = Map([])
  let phase_ms : Map[String, Int64] = Map([])
  let phase_order : Array[String] = []
  let metrics : Map[String, Int64] = Map([])
  let mut pages_started = 0L
  let mut pages_done = 0L
  let mut pages_failed = 0L
  let mut model_attempts = 0L
  for ev in sink.events {
    if ev.kind == "generate.phase.start" {
      phase_starts[ev.stage] = ev.ts_ms
      match phase_ms.get(ev.stage) {
        Some(_) => ()
        None => phase_order.push(ev.stage)
      }
    } else if ev.kind == "generate.phase.done" {
      match phase_starts.get(ev.stage) {
        Some(start) => phase_ms[ev.stage] = ev.ts_ms - start
        None => ()
      }
    } else if ev.kind == "page.start" {
      pages_started += 1L
    } else if ev.kind == "page.done" {
      pages_done += 1L
    } else if ev.kind == "page.failed" {
      pages_failed += 1L
    } else if ev.kind == "model.attempt" {
      model_attempts += 1L
    } else if ev.kind == "generate.metric" || ev.kind == "update.metric" {
      match ev.detail.split_once("=") {
        Some((name, value)) =>
          match parse_i64_decimal(value.to_owned()) {
            Some(v) => metrics[name.to_owned()] = v
            None => ()
          }
        None => ()
      }
    }
  }
  let mut chunks_total = match metrics.get("chunks_total") {
    Some(v) => v
    None => 0L
  }
  let pages_total = match metrics.get("pages_total") {
    Some(v) => v
    None => pages_started
  }
  let mut eligible_files = match metrics.get("eligible_files") {
    Some(v) => v
    None => 0L
  }
  // Shared index export timing.
  let index_start = mw_eval_now_ms()
  let index_ok = match
    session.export_index(
      @session.IndexOptions::{
        run_id: "perf-index",
        source,
        inventory_policy: policy,
      },
      @session.RunControl::make(
        @spi.RecordingProgressSink::make(),
        @spi.FakeCancellationToken::make(),
      ),
    ) {
    Ok(exported) => {
      chunks_total = exported.chunk_count.to_int64()
      eligible_files = exported.files_eligible.to_int64()
      true
    }
    Err(_) => false
  }
  let index_export_ms = mw_eval_now_ms() - index_start
  // Shared-materialization export timing (P0-1 A/B).
  let mut index_export_shared_ok = false
  let mut index_export_shared_ms = 0L
  let materialization_present = materialization is Some(_)
  match materialization {
    Some(mat) => {
      let shared_start = mw_eval_now_ms()
      index_export_shared_ok = match
        session.export_index_reusing(
          @session.IndexOptions::{
            run_id: "perf-index-shared",
            source,
            inventory_policy: policy,
          },
          Some(mat),
          @session.RunControl::make(
            @spi.RecordingProgressSink::make(),
            @spi.FakeCancellationToken::make(),
          ),
        ) {
        Ok(exported) => {
          chunks_total = exported.chunk_count.to_int64()
          eligible_files = exported.files_eligible.to_int64()
          true
        }
        Err(_) => false
      }
      index_export_shared_ms = mw_eval_now_ms() - shared_start
    }
    None => ()
  }
  let mut phases_json = "{"
  let mut first = true
  for stage in phase_order {
    let ms = match phase_ms.get(stage) {
      Some(v) => v
      None => 0L
    }
    if !first {
      phases_json = phases_json + ","
    }
    first = false
    phases_json = phases_json +
      "\"" +
      perf_json_escape(stage) +
      "\":" +
      ms.to_string()
  }
  phases_json = phases_json + "}"
  let mut profile_json = "{"
  let mut first_mark = true
  let mut prev_ms = generate_start
  for mark in marks {
    let (name, ts) = mark
    let delta = if ts >= prev_ms { ts - prev_ms } else { 0L }
    prev_ms = ts
    if !first_mark {
      profile_json = profile_json + ","
    }
    first_mark = false
    profile_json = profile_json +
      "\"" +
      perf_json_escape(name) +
      "\":" +
      delta.to_string()
  }
  profile_json = profile_json + "}"
  Ok(
    "{\"schema_version\":1" +
    ",\"target\":\"" +
    perf_json_escape(target) +
    "\"" +
    ",\"generate_ok\":" +
    (if generate_ok { "true" } else { "false" }) +
    ",\"index_export_ok\":" +
    (if index_ok { "true" } else { "false" }) +
    ",\"materialization_present\":" +
    (if materialization_present { "true" } else { "false" }) +
    ",\"index_export_shared_ok\":" +
    (if index_export_shared_ok { "true" } else { "false" }) +
    ",\"index_export_shared_ms\":" +
    index_export_shared_ms.to_string() +
    ",\"generate_call_ms\":" +
    generate_total_ms.to_string() +
    ",\"phases_ms\":" +
    phases_json +
    ",\"profile_ms\":" +
    profile_json +
    ",\"index_export_ms\":" +
    index_export_ms.to_string() +
    ",\"eligible_files\":" +
    eligible_files.to_string() +
    ",\"chunks_total\":" +
    chunks_total.to_string() +
    ",\"pages_started\":" +
    pages_total.to_string() +
    ",\"pages_done\":" +
    pages_done.to_string() +
    ",\"pages_failed\":" +
    pages_failed.to_string() +
    ",\"model_attempts\":" +
    model_attempts.to_string() +
    ",\"events\":" +
    sink.events.length().to_string() +
    "}",
  )
}
