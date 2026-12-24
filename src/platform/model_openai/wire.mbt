// platform/model_openai: OpenAI-compatible Chat Completions wire mapping.
//
// This file is pure protocol translation: it builds the request JSON body and
// decodes a successful response JSON body. It never performs I/O, never reads a
// credential and never retries. Only `choices[0].message.content` (or
// `tool_calls` when the content is JSON null) is consumed; prompt assembly,
// JSON-schema semantic validation and cache fingerprinting belong to the upper
// layers.
//
// Wire privacy: an error string contains only fixed redacted descriptions. It
// never includes an API key, an `Authorization` header, request headers, the
// request URL, a response body excerpt or a provider error message.

// ---------------------------------------------------------------------------
// Request encoding
// ---------------------------------------------------------------------------

///|
/// The fixed Chat Completions endpoint for the configured base URL.
///
/// `base_url` may carry a path prefix (`https://api.openai.com/v1`) and
/// trailing slashes; they are preserved (minus the trailing `/`) and the fixed
/// `/chat/completions` suffix is appended. The request always targets the same
/// origin as the configured base URL.
fn chat_completions_url(network : @local.NetworkConfig) -> String {
  trim_trailing_slashes(network.base_url()) + "/chat/completions"
}

///|
/// Remove trailing `/` characters from a base URL.
fn trim_trailing_slashes(value : String) -> String {
  let mut end = value.length()
  while end > 0 && value.at(end - 1) == '/' {
    end = end - 1
  }
  value[:end].to_owned()
}

///|
/// Build the request headers.
///
/// `Authorization: Bearer <key>` is present only when an in-memory key was
/// configured; the key is never placed in a URL.
fn request_headers(api_key : String?) -> Array[(String, String)] {
  let headers : Array[(String, String)] = []
  match api_key {
    Some(key) => headers.push(("Authorization", "Bearer " + key))
    None => ()
  }
  headers.push(("Content-Type", "application/json"))
  headers.push(("Accept", "application/json"))
  headers
}

///|
/// Encode the Chat Completions request body (ADR-043 config-aware).
///
/// Sent: `model`, `messages`, and `temperature` / `max_tokens` (or
/// `max_completion_tokens`) / `response_format` only when the request or
/// explicit trusted config supplies them. Deliberately NOT sent: `revision`
/// and `language` (they belong to cache fingerprinting and prompt assembly in
/// the upper layers; neither field exists on the wire) and the schema text
/// itself. When a schema is present the adapter sends the conservative
/// `response_format: {"type":"json_object"}`; the unverified full
/// `json_schema` form is never emitted. Reasoning/thinking keys are omitted
/// when all reasoning options are `None` (legacy-identical payload).
fn encode_chat_request_with_options(
  request : @spi.ModelRequest,
  model : String,
  reasoning_effort : String?,
  max_completion_tokens : Int32?,
  thinking_type : String?,
) -> String {
  let fields : Map[String, @json.Json] = Map([])
  fields["model"] = @json.Json::string(model)
  let messages : Array[@json.Json] = []
  for message in request.messages() {
    messages.push(encode_message(message))
  }
  fields["messages"] = @json.Json::array(messages)
  match request.temperature() {
    Some(temperature) => fields["temperature"] = @json.Json::number(temperature)
    None => ()
  }
  match max_completion_tokens {
    Some(mct) =>
      fields["max_completion_tokens"] = @json.Json::number(mct.to_double())
    None =>
      match request.max_output_tokens() {
        Some(max_tokens) =>
          fields["max_tokens"] = @json.Json::number(max_tokens.to_double())
        None => ()
      }
  }
  match reasoning_effort {
    Some(effort) => fields["reasoning_effort"] = @json.Json::string(effort)
    None => ()
  }
  match thinking_type {
    Some(tt) => {
      let thinking : Map[String, @json.Json] = Map([])
      thinking["type"] = @json.Json::string(tt)
      fields["thinking"] = @json.Json::object(thinking)
    }
    None => ()
  }
  match request.schema() {
    Some(_) => {
      let response_format : Map[String, @json.Json] = Map([])
      response_format["type"] = @json.Json::string("json_object")
      fields["response_format"] = @json.Json::object(response_format)
    }
    None => ()
  }
  @json.Json::object(fields).stringify()
}

///|
/// Encode one chat message.
///
/// `role` and `content` are always sent. `name` is forwarded for
/// `system` / `user` / `assistant` messages only; the OpenAI tool-message shape
/// accepts neither `name` nor the `tool_call_id` that `api:spi@v2` does not
/// carry, so a `tool` message is sent as `role` + `content` and compatibility
/// with a strict OpenAI endpoint is unverified (see the task report).
fn encode_message(message : @spi.Message) -> @json.Json {
  let fields : Map[String, @json.Json] = Map([])
  fields["role"] = @json.Json::string(message.role().to_string())
  fields["content"] = @json.Json::string(message.content())
  match message.name() {
    Some(name) =>
      match message.role() {
        @spi.MessageRole::Tool => ()
        _ => fields["name"] = @json.Json::string(name)
      }
    None => ()
  }
  @json.Json::object(fields)
}

// ---------------------------------------------------------------------------
// Response decoding
// ---------------------------------------------------------------------------

///|
/// Decode a successful (2xx) Chat Completions response body.
///
/// A malformed body, a missing `message`, an empty `choices` array or a message
/// with neither text nor tool calls is a `fatal_protocol` provider failure. A
/// missing/incomplete `usage` object yields a zero usage with
/// `usage_estimated = true`; when only `total_tokens` is missing it is derived
/// from `prompt_tokens + completion_tokens` and the usage stays exact.

///|
/// Decode a successful response together with the optional non-SPI
/// `usage.completion_tokens_details.reasoning_tokens` diagnostic (ADR-043).
/// `reasoning_tokens` is a SUBSET of `output_tokens` — never added to usage.
/// Missing, malformed or inconsistent (negative, fractional, exceeding
/// `completion_tokens`) reasoning details yield `None`, never a failure.
fn parse_chat_response_with_reasoning(
  body : String,
  status : Int32,
) -> Result[(@spi.ModelResponse, Int32?), @spi.SpiError] {
  let parsed = @json.parse(body) catch {
    _ => return Err(protocol_failure(status, "response body is not valid JSON"))
  }
  let choices = match json_array_field(parsed, "choices") {
    Some(choices) => choices
    None =>
      return Err(protocol_failure(status, "response has no choices array"))
  }
  if choices.length() == 0 {
    return Err(
      protocol_failure(status, "response contains no completion choice"),
    )
  }
  let choice = choices[0]
  let message = match json_object_field(choice, "message") {
    Some(message) => message
    None =>
      return Err(
        protocol_failure(status, "completion choice has no message object"),
      )
  }
  let has_tool_calls = match json_array_field(message, "tool_calls") {
    Some(calls) => calls.length() > 0
    None => false
  }
  let (text, finish_reason) = match json_string_field(message, "content") {
    Some(text) =>
      (text, finish_reason_of(json_string_field(choice, "finish_reason")))
    None =>
      if has_tool_calls {
        ("", @spi.FinishReason::ToolCalls)
      } else {
        return Err(
          protocol_failure(
            status, "completion message has neither text content nor tool calls",
          ),
        )
      }
  }
  let (usage, usage_estimated) = match parse_usage(parsed, status) {
    Ok(pair) => pair
    Err(error) => return Err(error)
  }
  let reasoning = if usage_estimated {
    None
  } else {
    parse_reasoning_tokens(parsed, usage.output_tokens())
  }
  Ok(
    (
      @spi.ModelResponse::make(text, finish_reason, usage, usage_estimated),
      reasoning,
    ),
  )
}

///|
/// Read `usage.completion_tokens_details.reasoning_tokens` if present, a
/// non-negative integer and `<= output_tokens`.
fn parse_reasoning_tokens(parsed : @json.Json, output_tokens : Int32) -> Int32? {
  match json_object_field(parsed, "usage") {
    Some(usage_json) =>
      match json_object_field(usage_json, "completion_tokens_details") {
        Some(details) =>
          match json_int_field(details, "reasoning_tokens") {
            Some(rt) => if rt <= output_tokens { Some(rt) } else { None }
            None => None
          }
        None => None
      }
    None => None
  }
}

///|
/// Map the provider `finish_reason` string onto the frozen SPI vocabulary.
///
/// Unknown strings become [`@spi.FinishReason::Other`] carrying the provider
/// token; a missing/null value is also `Other("")` (defensive: some gateways
/// omit it) rather than a hard protocol failure.
fn finish_reason_of(value : String?) -> @spi.FinishReason {
  match value {
    Some(reason) =>
      if reason == "stop" {
        @spi.FinishReason::Stop
      } else if reason == "length" {
        @spi.FinishReason::Length
      } else if reason == "content_filter" {
        @spi.FinishReason::ContentFilter
      } else if reason == "tool_calls" {
        @spi.FinishReason::ToolCalls
      } else {
        @spi.FinishReason::Other(reason)
      }
    None => @spi.FinishReason::Other("")
  }
}

///|
/// Decode the optional usage object.
///
/// `prompt_tokens` and `completion_tokens` are required for an exact usage;
/// when either is missing or malformed the adapter reports a zero usage marked
/// as estimated. A supplied usage with impossible (negative/overflowing) counts
/// is a protocol failure rather than a silent zero.
fn parse_usage(
  parsed : @json.Json,
  status : Int32,
) -> Result[(@spi.Usage, Bool), @spi.SpiError] {
  let usage = match json_object_field(parsed, "usage") {
    Some(usage) => usage
    None => return zero_usage(status)
  }
  let input = match json_int_field(usage, "prompt_tokens") {
    Some(value) => value
    None => return zero_usage(status)
  }
  let output = match json_int_field(usage, "completion_tokens") {
    Some(value) => value
    None => return zero_usage(status)
  }
  let total = match json_int_field(usage, "total_tokens") {
    Some(value) => value
    None => input + output
  }
  match @spi.Usage::make(input, output, total) {
    Ok(usage) => Ok((usage, false))
    Err(_) =>
      Err(protocol_failure(status, "response usage token counts are invalid"))
  }
}

///|
/// A zero usage marked as estimated (the provider did not report usage).
fn zero_usage(status : Int32) -> Result[(@spi.Usage, Bool), @spi.SpiError] {
  match @spi.Usage::make(0, 0, 0) {
    Ok(usage) => Ok((usage, true))
    // Unreachable: zero counts are always valid. Expressed as a total fallback
    // instead of a panic so no abort can ever escape the adapter.
    Err(_) => Err(protocol_failure(status, "could not build an empty usage"))
  }
}

///|
/// Encode a malformed/underspecified provider response as a `fatal_protocol`
/// provider failure. `detail` is a fixed redacted description, never a body
/// excerpt.
fn protocol_failure(status : Int32, detail : String) -> @spi.SpiError {
  @spi.Provider(
    @local.encode_provider_failure(
      @local.RetryClass::FatalProtocol,
      status,
      0,
      detail,
    ),
  )
}

// ---------------------------------------------------------------------------
// Redacted JSON helpers (private; also exercised by whitebox tests)
// ---------------------------------------------------------------------------

///|
/// Read a field of a parsed JSON object.
fn json_field(value : @json.Json, name : String) -> @json.Json? {
  match value {
    @json.Json::Object(fields) => fields.get(name)
    _ => None
  }
}

///|
/// Read an object entry that must itself be a JSON object.
fn json_object_field(value : @json.Json, name : String) -> @json.Json? {
  match json_field(value, name) {
    Some(entry) =>
      match entry {
        @json.Json::Object(_) => Some(entry)
        _ => None
      }
    None => None
  }
}

///|
/// Read an object entry that must be a JSON string.
fn json_string_field(value : @json.Json, name : String) -> String? {
  match json_field(value, name) {
    Some(entry) =>
      match entry {
        @json.Json::String(text) => Some(text)
        _ => None
      }
    None => None
  }
}

///|
/// Read an object entry that must be a JSON array.
fn json_array_field(value : @json.Json, name : String) -> Array[@json.Json]? {
  match json_field(value, name) {
    Some(entry) =>
      match entry {
        @json.Json::Array(items) => Some(items)
        _ => None
      }
    None => None
  }
}

///|
/// Read an object entry that must be a non-negative integral JSON number that
/// fits in `Int32` (token counts).
fn json_int_field(value : @json.Json, name : String) -> Int32? {
  match json_field(value, name) {
    Some(entry) =>
      match entry {
        @json.Json::Number(number, ..) =>
          if !(number >= 0.0) || number > 2147483647.0 {
            None
          } else {
            let truncated = number.to_int()
            if truncated.to_double() == number {
              Some(truncated)
            } else {
              None
            }
          }
        _ => None
      }
    None => None
  }
}
