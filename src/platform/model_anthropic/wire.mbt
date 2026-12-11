// platform/model_anthropic: Anthropic Messages API wire mapping.
//
// Request (`POST {base_url}/v1/messages`):
//   * `model`       -- `ModelRequest::model()`, falling back to the configured
//                      default model when the request model is empty.
//   * `max_tokens`  -- mandatory for the Messages API. It is
//                      `ModelRequest::max_output_tokens()` when positive, else
//                      `capabilities.max_output_tokens`; a request that leaves
//                      both unavailable is rejected before any network I/O.
//   * `system`      -- every System-role message, joined in order with a blank
//                      line (two newlines). The key is omitted when the request
//                      has no System message.
//   * `messages`    -- only user/assistant turns. Tool-role messages are mapped
//                      to user text: the SPI carries no tool definitions or
//                      tool-call ids, so there is no assistant `tool_use` block
//                      a `tool_result` content block could attach to. The
//                      tool payload content is forwarded verbatim as user
//                      context (documented mapping, covered by L0 tests).
//   * `temperature` -- optional; the key is omitted when the request has none.
//
// The Anthropic Messages API has no native JSON mode. `schema` is therefore
// ignored here and `supports_structured_output` is always reported as `false`:
// the usecases layer wraps the strict page JSON in a fenced prompt and validates
// it against the same schema (architecture 5.3). `revision` and `language` are
// SPI metadata for recording/replay/fingerprints; they are not part of the
// Messages wire format and are never sent.
//
// Response mapping: `content[]` blocks with `type == "text"` are concatenated
// in order (other block types, e.g. `tool_use`, are ignored); `stop_reason`
// maps onto `FinishReason`; `usage.input_tokens` / `usage.output_tokens` map
// onto `Usage` with `total_tokens = input + output`. A missing or malformed
// counter is reported as `usage_estimated = true` rather than failing the whole
// response, so a budget settle never sees fabricated exact numbers.
//
// Failure handling: a non-2xx status or a malformed response is encoded as
// `SpiError::Provider(encode_provider_failure(...))`. Response bodies, request
// headers and the API key are never echoed into an error detail.

///|
/// Build the Messages API request body as compact JSON.
fn build_request_body(
  model : String,
  max_tokens : Int32,
  system : String,
  messages : Array[(String, String)],
  temperature : Double?,
) -> String {
  let fields : Map[String, @json.Json] = Map([])
  fields["model"] = @json.Json::string(model)
  fields["max_tokens"] = @json.Json::number(max_tokens.to_double())
  if system.length() > 0 {
    fields["system"] = @json.Json::string(system)
  }
  let wire_messages : Array[@json.Json] = []
  for entry in messages {
    let (role, content) = entry
    wire_messages.push(
      @json.Json::object({
        "role": @json.Json::string(role),
        "content": @json.Json::string(content),
      }),
    )
  }
  fields["messages"] = @json.Json::array(wire_messages)
  match temperature {
    Some(value) => fields["temperature"] = @json.Json::number(value)
    None => ()
  }
  @json.Json::object(fields).stringify()
}

///|
/// Join every System-role message, in request order, with a blank line.
///
/// Returns the empty string when the request has no System message (the
/// top-level `system` key is then omitted from the wire body).
fn join_system_messages(messages : ArrayView[@spi.Message]) -> String {
  let builder = StringBuilder()
  let mut first = true
  for message in messages {
    match message.role() {
      @spi.MessageRole::System => {
        if first {
          first = false
        } else {
          builder.write_string("\n\n")
        }
        builder.write_string(message.content())
      }
      _ => ()
    }
  }
  builder.to_string()
}

///|
/// Project the SPI message list onto Anthropic `(role, content)` pairs.
///
/// Only user/assistant roles are native. Tool-role messages become user text
/// (see the file header for why). System-role messages are removed here; they
/// are carried by the top-level `system` string instead.
fn collect_wire_messages(
  messages : ArrayView[@spi.Message],
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for message in messages {
    match message.role() {
      @spi.MessageRole::System => ()
      @spi.MessageRole::User => out.push(("user", message.content()))
      @spi.MessageRole::Assistant => out.push(("assistant", message.content()))
      @spi.MessageRole::Tool => out.push(("user", message.content()))
    }
  }
  out
}

///|
/// Map an Anthropic `stop_reason` onto the SPI [`@spi.FinishReason`].
///
/// `end_turn` and `stop_sequence` are normal completions; `max_tokens` is a
/// length stop; `tool_use` means the model asked for a tool; `refusal` is a
/// content-filter stop. Anything else (including a missing reason) is carried
/// through as [`@spi.FinishReason::Other`] so the caller can record it verbatim.
fn map_finish_reason(reason : String) -> @spi.FinishReason {
  match reason {
    "end_turn" => @spi.FinishReason::Stop
    "stop_sequence" => @spi.FinishReason::Stop
    "max_tokens" => @spi.FinishReason::Length
    "tool_use" => @spi.FinishReason::ToolCalls
    "refusal" => @spi.FinishReason::ContentFilter
    _ => @spi.FinishReason::Other(reason)
  }
}

///|
/// A `fatal_protocol` provider failure for a malformed response.
fn protocol_failure(status : Int32, detail : String) -> @spi.SpiError {
  @spi.SpiError::Provider(
    @local.encode_provider_failure(@local.FatalProtocol, status, 0, detail),
  )
}

///|
/// Read a JSON object field as a string, or `None` when absent or not a string.
fn json_string_field(fields : Map[String, @json.Json], key : String) -> String? {
  match fields.get(key) {
    Some(@json.Json::String(value)) => Some(value)
    _ => None
  }
}

///|
/// Read a JSON object field as a non-negative integral token count.
///
/// `None` covers a missing field, a non-number, a negative/fractional value and
/// a count outside `0..=1_000_000_000` (so `input + output` can never overflow
/// `Int32`). Such a field makes the usage `estimated`.
fn json_token_count(value : @json.Json?) -> Int32? {
  match value {
    Some(@json.Json::Number(number, ..)) =>
      if number >= 0.0 && number <= 1000000000.0 {
        let count = number.to_int()
        if count.to_double() == number {
          Some(count)
        } else {
          None
        }
      } else {
        None
      }
    _ => None
  }
}

///|
/// Parse a successful (2xx) Messages API response body.
///
/// Expected failures are returned as `fatal_protocol` provider errors; the
/// response body itself is never echoed into the error detail.
fn parse_model_response(
  status : Int32,
  body : String,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  let parsed = @json.parse(body) catch {
    _ =>
      return Err(
        protocol_failure(status, "anthropic response is not valid JSON"),
      )
  }
  let fields = match parsed {
    @json.Json::Object(fields) => fields
    _ =>
      return Err(
        protocol_failure(status, "anthropic response is not a JSON object"),
      )
  }
  let blocks = match fields.get("content") {
    Some(@json.Json::Array(blocks)) => blocks
    Some(_) =>
      return Err(
        protocol_failure(status, "anthropic content field is not an array"),
      )
    None =>
      return Err(
        protocol_failure(status, "anthropic response has no content field"),
      )
  }
  let text = StringBuilder()
  for block in blocks {
    let block_fields = match block {
      @json.Json::Object(fields) => fields
      _ =>
        return Err(
          protocol_failure(status, "anthropic content block is not an object"),
        )
    }
    match json_string_field(block_fields, "type") {
      Some("text") =>
        match json_string_field(block_fields, "text") {
          Some(value) => text.write_string(value)
          None =>
            return Err(
              protocol_failure(
                status, "anthropic text block has no text string",
              ),
            )
        }
      // Non-text blocks (`tool_use`, `thinking`, ...) carry no SPI text.
      _ => ()
    }
  }
  let finish_reason = match fields.get("stop_reason") {
    Some(@json.Json::String(reason)) => map_finish_reason(reason)
    Some(@json.Json::Null) | None => @spi.FinishReason::Other("")
    Some(_) =>
      return Err(
        protocol_failure(status, "anthropic stop_reason is not a string"),
      )
  }
  let usage_fields = match fields.get("usage") {
    Some(@json.Json::Object(usage_fields)) => usage_fields
    _ => Map([])
  }
  let input_tokens = json_token_count(usage_fields.get("input_tokens"))
  let output_tokens = json_token_count(usage_fields.get("output_tokens"))
  let usage_estimated = match (input_tokens, output_tokens) {
    (Some(_), Some(_)) => false
    _ => true
  }
  let input = match input_tokens {
    Some(value) => value
    None => 0
  }
  let output = match output_tokens {
    Some(value) => value
    None => 0
  }
  // Both counters are clamped to <= 1e9, so the sum always fits in Int32; the
  // error branch is defensive and only reachable for an impossible value.
  let usage = match @spi.Usage::make(input, output, input + output) {
    Ok(usage) => usage
    Err(_) =>
      return Err(
        protocol_failure(status, "anthropic usage counters are invalid"),
      )
  }
  Ok(
    @spi.ModelResponse::make(
      text.to_string(),
      finish_reason,
      usage,
      usage_estimated,
    ),
  )
}
