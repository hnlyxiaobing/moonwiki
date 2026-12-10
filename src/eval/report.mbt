// eval report: machine-parseable outcome of an offline eval run.
//
// The report is intentionally flat JSON (one object, no nesting beyond the
// `failures` string array) so a harness can grep fields without a JSON parser.
// All counts come from the Session run's progress events / GenerateReport;
// nothing here reaches a model, the network, or the clock.

///|
/// Errors raised by the eval driver. `kind` is a stable machine-readable tag;
/// `message` is a human-readable detail.
pub(all) enum EvalError {
  InvalidFixture(String)
  RecordFailed(String)
  ReplayFailed(String)
  RecordingFile(String)
}

///|
pub fn EvalError::kind(self : EvalError) -> String {
  match self {
    InvalidFixture(_) => "invalid_fixture"
    RecordFailed(_) => "record_failed"
    ReplayFailed(_) => "replay_failed"
    RecordingFile(_) => "recording_file"
  }
}

///|
pub fn EvalError::message(self : EvalError) -> String {
  match self {
    InvalidFixture(m) => m
    RecordFailed(m) => m
    ReplayFailed(m) => m
    RecordingFile(m) => m
  }
}

///|
/// Machine-parseable single-line JSON object for an eval error. The CLI writes
/// this to stderr so stdout stays clean NDJSON.
pub fn EvalError::to_json(self : EvalError) -> String {
  "{\"kind\":\"" +
  json_escape(self.kind()) +
  "\",\"message\":\"" +
  json_escape(self.message()) +
  "\"}"
}

///|
/// Machine-parseable outcome of an offline eval run.
pub(all) struct EvalReport {
  fixture : String
  passed : Bool
  deterministic : Bool
  output_hash : String
  runs : Int32
  page_count : Int32
  event_count : Int32
  model_requests : Int32
  tokens_input : Int32
  tokens_output : Int32
  tokens_total : Int32
  committed_tokens : Int64
  failures : Array[String]
}

///|
fn json_escape(s : String) -> String {
  let mut out = ""
  for c in s {
    match c {
      '"' => out = out + "\\\""
      '\\' => out = out + "\\\\"
      '\n' => out = out + "\\n"
      '\r' => out = out + "\\r"
      '\t' => out = out + "\\t"
      _ => out = out + c.to_string()
    }
  }
  out
}

///|
fn bool_str(b : Bool) -> String {
  if b {
    "true"
  } else {
    "false"
  }
}

///|
/// Serialize the report as a single-line JSON object (no trailing newline).
pub fn EvalReport::to_json(self : EvalReport) -> String {
  let mut fail = ""
  let mut first = true
  for f in self.failures {
    if !first {
      fail = fail + ","
    }
    first = false
    fail = fail + "\"" + json_escape(f) + "\""
  }
  "{" +
  "\"fixture\":\"" +
  json_escape(self.fixture) +
  "\"," +
  "\"passed\":" +
  bool_str(self.passed) +
  "," +
  "\"deterministic\":" +
  bool_str(self.deterministic) +
  "," +
  "\"output_hash\":\"" +
  json_escape(self.output_hash) +
  "\"," +
  "\"runs\":" +
  self.runs.to_string() +
  "," +
  "\"page_count\":" +
  self.page_count.to_string() +
  "," +
  "\"event_count\":" +
  self.event_count.to_string() +
  "," +
  "\"model_requests\":" +
  self.model_requests.to_string() +
  "," +
  "\"tokens_input\":" +
  self.tokens_input.to_string() +
  "," +
  "\"tokens_output\":" +
  self.tokens_output.to_string() +
  "," +
  "\"tokens_total\":" +
  self.tokens_total.to_string() +
  "," +
  "\"committed_tokens\":" +
  self.committed_tokens.to_string() +
  "," +
  "\"failures\":[" +
  fail +
  "]" +
  "}"
}
