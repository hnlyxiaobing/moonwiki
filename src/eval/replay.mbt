///|
pub(all) struct RunOutcome {
  report : @usecases.GenerateReport
  event_count : Int32
  model_requests : Array[@spi.ModelRequest]
  tokens_input : Int32
  tokens_output : Int32
  tokens_total : Int32
}

///|
pub(all) struct RecordedExchange {
  key : String
  response : @spi.ModelResponse
}

///|
fn collect_requests(
  view : ArrayView[@spi.ModelRequest],
) -> Array[@spi.ModelRequest] {
  let out : Array[@spi.ModelRequest] = []
  for r in view {
    out.push(r)
  }
  out
}

///|
fn collect_usage(view : ArrayView[@spi.RunEvent]) -> (Int32, Int32, Int32) {
  let mut inp = 0
  let mut out = 0
  let mut tot = 0
  for e in view {
    match e.payload() {
      @spi.RunEventPayload::Usage(u) => {
        inp = inp + u.input_tokens()
        out = out + u.output_tokens()
        tot = tot + u.total_tokens()
      }
      _ => ()
    }
  }
  (inp, out, tot)
}

///|
fn outcome_of(
  report : @usecases.GenerateReport,
  sink : @spi.RecordingProgressSink,
  requests : Array[@spi.ModelRequest],
) -> RunOutcome {
  let (ti, to, tt) = collect_usage(sink.events())
  RunOutcome::{
    report,
    event_count: sink.event_count(),
    model_requests: requests,
    tokens_input: ti,
    tokens_output: to,
    tokens_total: tt,
  }
}

///|
pub fn run_recording(
  script : Array[@spi.ModelResponse],
  opts : @usecases.GenerateOptions,
) -> Result[RunOutcome, EvalError] {
  match make_git() {
    Err(e) => Err(e)
    Ok(git) => {
      let model = @spi.RecordingModelProvider::make(model_caps(), script)
      let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
      let session = @session.Session::open(make_config(), git, model, embedding)
      let sink = @spi.RecordingProgressSink::make()
      let token = @spi.FakeCancellationToken::make()
      let rc = @session.RunControl::make(sink, token)
      let result = session.generate(opts, rc)
      session.close()
      match result {
        Ok(report) => {
          let reqs = collect_requests(model.recorded_requests())
          Ok(outcome_of(report, sink, reqs))
        }
        Err(e) => Err(RecordFailed("generate: " + e.message()))
      }
    }
  }
}

///|
pub fn run_replay(
  replay_model : @spi.ReplayModelProvider,
  opts : @usecases.GenerateOptions,
) -> Result[RunOutcome, EvalError] {
  match make_git() {
    Err(e) => Err(e)
    Ok(git) => {
      let embedding = @spi.ReplayEmbeddingProvider::make(emb_caps())
      let session = @session.Session::open(
        make_config(),
        git,
        replay_model,
        embedding,
      )
      let sink = @spi.RecordingProgressSink::make()
      let token = @spi.FakeCancellationToken::make()
      let rc = @session.RunControl::make(sink, token)
      let result = session.generate(opts, rc)
      session.close()
      match result {
        Ok(report) => Ok(outcome_of(report, sink, []))
        Err(e) => Err(ReplayFailed("generate: " + e.message()))
      }
    }
  }
}

///|
pub fn build_replay_model(
  requests : Array[@spi.ModelRequest],
  script : Array[@spi.ModelResponse],
) -> @spi.ReplayModelProvider {
  let rp = @spi.ReplayModelProvider::make(model_caps())
  let n = requests.length()
  let mut i = 0
  while i < n {
    if i < script.length() {
      rp.add(requests[i].fingerprint(), script[i])
    }
    i = i + 1
  }
  rp
}

///|
pub fn build_replay_from_exchanges(
  exchanges : Array[RecordedExchange],
) -> @spi.ReplayModelProvider {
  let rp = @spi.ReplayModelProvider::make(model_caps())
  for ex in exchanges {
    rp.add(ex.key, ex.response)
  }
  rp
}

///|
pub fn make_exchanges() -> Result[Array[RecordedExchange], EvalError] {
  let script = builtin_script()
  match make_options("eval-record") {
    Err(e) => Err(e)
    Ok(opts) =>
      match run_recording(script, opts) {
        Err(e) => Err(e)
        Ok(out) => {
          let ex : Array[RecordedExchange] = []
          let n = out.model_requests.length()
          let mut i = 0
          while i < n {
            if i < script.length() {
              ex.push(RecordedExchange::{
                key: out.model_requests[i].fingerprint(),
                response: script[i],
              })
            }
            i = i + 1
          }
          Ok(ex)
        }
      }
  }
}

///|
fn output_hash(report : @usecases.GenerateReport) -> String {
  let mut s = ""
  for p in report.pages {
    s = s + p.page_id + "|" + p.fingerprint + "|" + p.markdown + "\n"
  }
  s = s + "chunks_built=" + report.chunks_built.to_string() + "\n"
  hash_string(s)
}

///|
pub fn assess() -> Result[EvalReport, EvalError] {
  assess_fixture("default")
}

///|
pub fn assess_fixture(name : String) -> Result[EvalReport, EvalError] {
  let script = builtin_script()
  match make_options("eval-" + name) {
    Err(e) => Err(e)
    Ok(opts) =>
      match run_recording(script, opts) {
        Err(e) => Err(e)
        Ok(rec) => {
          let replay_model = build_replay_model(rec.model_requests, script)
          match run_replay(replay_model, opts) {
            Err(e) => Err(e)
            Ok(rep) => {
              let h1 = output_hash(rec.report)
              let h2 = output_hash(rep.report)
              let deterministic = h1 == h2
              let failures : Array[String] = []
              if !deterministic {
                failures.push(
                  "output hash differs: record=" + h1 + " replay=" + h2,
                )
              }
              let rec_pages = rec.report.pages.length()
              let rep_pages = rep.report.pages.length()
              if rec_pages != rep_pages {
                failures.push(
                  "page count differs: record=" +
                  rec_pages.to_string() +
                  " replay=" +
                  rep_pages.to_string(),
                )
              }
              let passed = deterministic && failures.length() == 0
              Ok(EvalReport::{
                fixture: name,
                passed,
                deterministic,
                output_hash: h1,
                runs: 2,
                page_count: rec_pages,
                event_count: rec.event_count,
                model_requests: rec.model_requests.length(),
                tokens_input: rec.tokens_input,
                tokens_output: rec.tokens_output,
                tokens_total: rec.tokens_total,
                committed_tokens: rec.report.committed_tokens,
                failures,
              })
            }
          }
        }
      }
  }
}

///|
pub fn assess_record() -> Result[EvalReport, EvalError] {
  let script = builtin_script()
  match make_options("eval-record") {
    Err(e) => Err(e)
    Ok(opts) =>
      match run_recording(script, opts) {
        Err(e) => Err(e)
        Ok(rec) =>
          Ok(EvalReport::{
            fixture: "default",
            passed: true,
            deterministic: true,
            output_hash: output_hash(rec.report),
            runs: 1,
            page_count: rec.report.pages.length(),
            event_count: rec.event_count,
            model_requests: rec.model_requests.length(),
            tokens_input: rec.tokens_input,
            tokens_output: rec.tokens_output,
            tokens_total: rec.tokens_total,
            committed_tokens: rec.report.committed_tokens,
            failures: [],
          })
      }
  }
}

///|
pub fn assess_replay(
  exchanges : Array[RecordedExchange],
) -> Result[EvalReport, EvalError] {
  match make_options("eval-replay") {
    Err(e) => Err(e)
    Ok(opts) => {
      let replay_model = build_replay_from_exchanges(exchanges)
      match run_replay(replay_model, opts) {
        Err(e) => Err(e)
        Ok(rep) =>
          Ok(EvalReport::{
            fixture: "replay-file",
            passed: true,
            deterministic: true,
            output_hash: output_hash(rep.report),
            runs: 1,
            page_count: rep.report.pages.length(),
            event_count: rep.event_count,
            model_requests: exchanges.length(),
            tokens_input: rep.tokens_input,
            tokens_output: rep.tokens_output,
            tokens_total: rep.tokens_total,
            committed_tokens: rep.report.committed_tokens,
            failures: [],
          })
      }
    }
  }
}
