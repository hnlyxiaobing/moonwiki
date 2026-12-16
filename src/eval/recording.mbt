// On-disk recording format for --record / --replay.
//
// A recording is a JSON array of flat entries. We persist a flat projection
// (request key + response text + finish reason + token counts) rather than the
// full SPI ModelResponse: recordings stay inspectable and diffable, and the
// file format is decoupled from SPI internals. The eval binary is both the
// writer (--record) and the reader (--replay) of this format; parse failures
// surface as EvalError::RecordingFile. JSON (de)serialization uses the stdlib
// @json derive; parse/decode errors are caught and converted to Result.
//
// ADR-010: under the sole PageJson protocol the recorded response text is a
// strict PageIr JSON body. The on-disk field keeps its historical name
// `markdown` for format compatibility; a legacy Markdown body still parses,
// but replay can never publish it: its request key misses (ReplayMiss) or the
// PageJson gate withholds it as malformed-json, so record/replay fail closed.

///|
#derive(@json.FromJson, @json.ToJson, Eq)
struct RecordingEntry {
  key : String
  /// Raw model response text (strict PageIr JSON under ADR-010); historical
  /// field name kept for on-disk recording compatibility.
  markdown : String
  finish_reason : String
  input_tokens : Int32
  output_tokens : Int32
}

///|
fn finish_reason_from_string(s : String) -> @spi.FinishReason {
  if s == "Stop" {
    @spi.FinishReason::Stop
  } else if s == "Length" {
    @spi.FinishReason::Length
  } else if s == "ContentFilter" {
    @spi.FinishReason::ContentFilter
  } else if s == "ToolCalls" {
    @spi.FinishReason::ToolCalls
  } else {
    @spi.FinishReason::Other(s)
  }
}

///|
/// Serialize recorded exchanges to the on-disk JSON array (single line).
pub fn exchanges_to_json(exchanges : Array[RecordedExchange]) -> String {
  let entries : Array[RecordingEntry] = []
  for ex in exchanges {
    let usage = ex.response.usage()
    entries.push(RecordingEntry::{
      key: ex.key,
      markdown: ex.response.text(),
      finish_reason: ex.response.finish_reason().to_string(),
      input_tokens: usage.input_tokens(),
      output_tokens: usage.output_tokens(),
    })
  }
  @json.to_json(entries).stringify()
}

///|
/// Parse a recording JSON file back into exchanges, rebuilding ModelResponse
/// from the flat projection. Returns Result so callers (the CLI) can map the
/// error to an exit code without panicking.
pub fn parse_recording(
  text : String,
) -> Result[Array[RecordedExchange], EvalError] {
  let parsed = @json.parse(text) catch {
    _ => return Err(RecordingFile("recording file is not valid JSON"))
  }
  let entries : Array[RecordingEntry] = @json.from_json(parsed) catch {
    _ =>
      return Err(
        RecordingFile("recording JSON does not match the expected shape"),
      )
  }
  let out : Array[RecordedExchange] = []
  for e in entries {
    let total = e.input_tokens + e.output_tokens
    let usage = match @spi.Usage::make(e.input_tokens, e.output_tokens, total) {
      Ok(u) => u
      Err(_) =>
        return Err(
          RecordingFile(
            "invalid token counts in recording entry for key: " + e.key,
          ),
        )
    }
    let resp = @spi.ModelResponse::make(
      e.markdown,
      finish_reason_from_string(e.finish_reason),
      usage,
      false,
    )
    out.push(RecordedExchange::{ key: e.key, response: resp, })
  }
  Ok(out)
}
