///|
fn hex2(code : Int32) -> String {
  let digits : Array[String] = [
    "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f",
  ]
  digits[code / 16] + digits[code % 16]
}

///|
fn json_escape(s : String) -> String {
  let mut out = ""
  for c in s {
    let code = c.to_int()
    if c == '"' {
      out = out + "\\\""
    } else if c == '\\' {
      out = out + "\\\\"
    } else if code < 32 {
      out = out + "\\u00" + hex2(code)
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
pub fn json_string(s : String) -> String {
  "\"" + json_escape(s) + "\""
}

///|
pub fn json_object(pairs : Array[(String, String)]) -> String {
  let mut out = "{"
  let mut first = true
  for (k, v) in pairs {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(k) + ":" + v
  }
  out = out + "}"
  out
}

///|
pub fn json_bool(b : Bool) -> String {
  if b {
    "true"
  } else {
    "false"
  }
}

///|
fn json_string_array(items : Array[String]) -> String {
  let mut out = "["
  let mut first = true
  for s in items {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(s)
  }
  out = out + "]"
  out
}

///|
pub fn ndjson_of_event(event : @spi.RunEvent) -> String {
  ndjson_of_event_with(
    event.kind(),
    event.run_id(),
    event.sequence(),
    event.payload(),
    event.timestamp_ns(),
  )
}

///|
fn ndjson_of_event_with(
  kind : String,
  run_id : String,
  seq : Int32,
  payload : @spi.RunEventPayload,
  ts_ns : Int64?,
) -> String {
  let payload_json = match payload {
    @spi.RunEventPayload::Text(s) =>
      json_object([("type", json_string("text")), ("text", json_string(s))])
    @spi.RunEventPayload::Stage(s) =>
      json_object([("type", json_string("stage")), ("stage", json_string(s))])
    @spi.RunEventPayload::Usage(u) =>
      json_object([
        ("type", json_string("usage")),
        ("input_tokens", u.input_tokens().to_string()),
        ("output_tokens", u.output_tokens().to_string()),
        ("total_tokens", u.total_tokens().to_string()),
      ])
    @spi.RunEventPayload::Metric(name, value) =>
      json_object([
        ("type", json_string("metric")),
        ("name", json_string(name)),
        ("value", value.to_string()),
      ])
    @spi.RunEventPayload::Error(s) =>
      json_object([("type", json_string("error")), ("message", json_string(s))])
  }
  let ts = match ts_ns {
    Some(t) => t.to_string()
    None => "null"
  }
  json_object([
    ("kind", json_string(kind)),
    ("run_id", json_string(run_id)),
    ("seq", seq.to_string()),
    ("ts", ts),
    ("payload", payload_json),
  ])
}

///|
pub fn generate_finished_json(
  run_id : String,
  command : String,
  exit_status : Int32,
  accepted : Int32,
  failed : Int32,
  chunks_built : Int32,
  partial : Bool,
  committed_tokens : Int64,
  committed_cost_cents : Int64,
  plan_total : Int32,
  plan_included : Int32,
  warnings : Array[String],
) -> String {
  json_object([
    ("kind", json_string("run_finished")),
    ("run_id", json_string(run_id)),
    ("command", json_string(command)),
    ("exit_status", exit_status.to_string()),
    ("pages_accepted", accepted.to_string()),
    ("pages_failed", failed.to_string()),
    ("chunks_built", chunks_built.to_string()),
    ("partial", json_bool(partial)),
    ("committed_tokens", committed_tokens.to_string()),
    ("committed_cost_cents", committed_cost_cents.to_string()),
    ("plan_total", plan_total.to_string()),
    ("plan_included", plan_included.to_string()),
    ("warnings", json_string_array(warnings)),
  ])
}

///|
pub fn generate_finished_json_with_scope(
  run_id : String,
  command : String,
  exit_status : Int32,
  accepted : Int32,
  failed : Int32,
  chunks_built : Int32,
  partial : Bool,
  committed_tokens : Int64,
  committed_cost_cents : Int64,
  plan_total : Int32,
  plan_included : Int32,
  warnings : Array[String],
  scope_contracted : Bool,
  listed_packages : Array[String],
) -> String {
  json_object([
    ("kind", json_string("run_finished")),
    ("run_id", json_string(run_id)),
    ("command", json_string(command)),
    ("exit_status", exit_status.to_string()),
    ("pages_accepted", accepted.to_string()),
    ("pages_failed", failed.to_string()),
    ("chunks_built", chunks_built.to_string()),
    ("partial", json_bool(partial)),
    ("committed_tokens", committed_tokens.to_string()),
    ("committed_cost_cents", committed_cost_cents.to_string()),
    ("plan_total", plan_total.to_string()),
    ("plan_included", plan_included.to_string()),
    ("warnings", json_string_array(warnings)),
    ("scope_contracted", json_bool(scope_contracted)),
    ("listed_packages", json_string_array(listed_packages)),
  ])
}

///|
pub fn update_finished_json_with_scope(
  run_id : String,
  command : String,
  exit_status : Int32,
  accepted : Int32,
  failed : Int32,
  chunks_built : Int32,
  partial : Bool,
  committed_tokens : Int64,
  committed_cost_cents : Int64,
  plan_total : Int32,
  plan_included : Int32,
  warnings : Array[String],
  scope_contracted : Bool,
  listed_packages : Array[String],
  no_change : Bool,
  affected_pages : Array[String],
) -> String {
  json_object([
    ("kind", json_string("run_finished")),
    ("run_id", json_string(run_id)),
    ("command", json_string(command)),
    ("exit_status", exit_status.to_string()),
    ("pages_accepted", accepted.to_string()),
    ("pages_failed", failed.to_string()),
    ("chunks_built", chunks_built.to_string()),
    ("partial", json_bool(partial)),
    ("committed_tokens", committed_tokens.to_string()),
    ("committed_cost_cents", committed_cost_cents.to_string()),
    ("plan_total", plan_total.to_string()),
    ("plan_included", plan_included.to_string()),
    ("warnings", json_string_array(warnings)),
    ("scope_contracted", json_bool(scope_contracted)),
    ("listed_packages", json_string_array(listed_packages)),
    ("no_change", json_bool(no_change)),
    ("affected_pages", json_string_array(affected_pages)),
  ])
}

///|
pub fn validate_finished_json(
  run_id : String,
  is_ok : Bool,
  unverified : Bool,
  page_count : Int32,
  error_pages : Int32,
  exit_status : Int32,
) -> String {
  json_object([
    ("kind", json_string("run_finished")),
    ("run_id", json_string(run_id)),
    ("command", json_string("validate")),
    ("exit_status", exit_status.to_string()),
    ("is_ok", json_bool(is_ok)),
    ("unverified", json_bool(unverified)),
    ("pages", page_count.to_string()),
    ("error_pages", error_pages.to_string()),
  ])
}

///|
pub fn validate_finished_json_with_warnings(
  run_id : String,
  is_ok : Bool,
  unverified : Bool,
  page_count : Int32,
  error_pages : Int32,
  exit_status : Int32,
  warnings : Array[String],
) -> String {
  json_object([
    ("kind", json_string("run_finished")),
    ("run_id", json_string(run_id)),
    ("command", json_string("validate")),
    ("exit_status", exit_status.to_string()),
    ("is_ok", json_bool(is_ok)),
    ("unverified", json_bool(unverified)),
    ("pages", page_count.to_string()),
    ("error_pages", error_pages.to_string()),
    ("warnings", json_string_array(warnings)),
  ])
}

///|
pub fn search_finished_json(
  run_id : String,
  query : String,
  hit_count : Int32,
  index_chunk_count : Int32,
  partial : Bool,
) -> String {
  json_object([
    ("kind", json_string("run_finished")),
    ("run_id", json_string(run_id)),
    ("command", json_string("search")),
    ("query", json_string(query)),
    ("hits", hit_count.to_string()),
    ("index_chunk_count", index_chunk_count.to_string()),
    ("partial", json_bool(partial)),
  ])
}

///|
pub fn index_finished_json(
  run_id : String,
  chunk_count : Int32,
  files_indexed : Int32,
  files_eligible : Int32,
  partial : Bool,
) -> String {
  json_object([
    ("kind", json_string("run_finished")),
    ("run_id", json_string(run_id)),
    ("command", json_string("index rebuild")),
    ("chunk_count", chunk_count.to_string()),
    ("files_indexed", files_indexed.to_string()),
    ("files_eligible", files_eligible.to_string()),
    ("partial", json_bool(partial)),
  ])
}

///|
pub struct JsonProgressSink {
  out : (String) -> Unit
  clock : (() -> Int64)?
  mut last_seq : Int32
}

///|
pub fn JsonProgressSink::make_clocked(
  out : (String) -> Unit,
  clock : () -> Int64,
) -> JsonProgressSink {
  JsonProgressSink::{ out, clock: Some(clock), last_seq: -1, }
}

///|
pub fn JsonProgressSink::make(out : (String) -> Unit) -> JsonProgressSink {
  JsonProgressSink::{ out, clock: None, last_seq: -1, }
}

///|
impl @spi.ProgressSink for JsonProgressSink with fn emit(
  self : JsonProgressSink,
  event : @spi.RunEvent,
) -> Result[Unit, @spi.SpiError] {
  let incoming = event.sequence()
  let seq = if incoming <= self.last_seq { self.last_seq + 1 } else { incoming }
  self.last_seq = seq
  let ts_ns : Int64? = match self.clock {
    None => event.timestamp_ns()
    Some(clock) => Some(clock() * 1_000_000L)
  }
  (self.out)(
    ndjson_of_event_with(
      event.kind(),
      event.run_id(),
      seq,
      event.payload(),
      ts_ns,
    ),
  )
  Ok(())
}
