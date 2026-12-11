// platform/model_azure: wire mapping and failure classification.
//
// The request body matches the OpenAI Chat Completions shape used by Azure
// OpenAI (`messages`, optional `temperature`, optional `max_tokens`, and
// `response_format: {"type":"json_object"}` when a schema is requested).
// `revision` and `language` are deliberately not sent: they are local
// provenance/locale metadata and Azure has no counterpart for them.
//
// Responses: `choices[0].message.content` (a string, or an ordered array of
// `{"type":"text","text":...}` parts which are concatenated) becomes the
// response text; `finish_reason` maps onto the frozen `FinishReason`; `usage`
// maps onto `Usage`. Missing or malformed usage sets `usage_estimated = true`
// with zero counts instead of inventing a heuristic token estimate.
//
// Failures: a non-2xx status is classified with the frozen
// `@local.classify_status` mapping and encoded as
// `<class>|<http_status>|<retry_after_ms>|<redacted_detail>` in
// `SpiError::Provider`. The detail keeps only the HTTP status and, when it is
// a safe token, the server's `error.code`; it never echoes the response body,
// the request headers, the API key or the full URL. Malformed success JSON is
// `fatal_protocol` with the same encoding. Everything stays a `Result`.

///|
/// Serialize the Chat Completions request body.
///
/// The body is a single JSON object with `messages` and the optional fields
/// that the request actually carries. The model is not repeated in the body:
/// Azure routes by the deployment in the URL.
fn request_body_json(request : @spi.ModelRequest) -> String {
  let messages : Array[@json.Json] = []
  for message in request.messages() {
    let fields : Map[String, @json.Json] = Map([])
    fields.set("role", @json.Json::string(message.role().to_string()))
    fields.set("content", @json.Json::string(message.content()))
    // `name` is forwarded only for the roles that accept it on the OpenAI chat
    // schema; a tool message is sent as `role` + `content` because the frozen
    // SPI message carries no `tool_call_id` and OpenAI/Azure do not accept
    // `name` on a tool message (the same conservative shape as the sibling
    // `model_openai` adapter).
    match message.name() {
      Some(name) =>
        match message.role() {
          @spi.MessageRole::Tool => ()
          _ => fields.set("name", @json.Json::string(name))
        }
      None => ()
    }
    messages.push(@json.Json::object(fields))
  }
  let body : Map[String, @json.Json] = Map([])
  body.set("messages", @json.Json::array(messages))
  match request.temperature() {
    Some(temperature) =>
      body.set("temperature", @json.Json::number(temperature))
    None => ()
  }
  match request.max_output_tokens() {
    Some(max_tokens) =>
      body.set("max_tokens", @json.Json::number(max_tokens.to_double()))
    None => ()
  }
  // Conservative structured-output form: Azure/OpenAI JSON mode is requested
  // with `json_object`; the schema text itself is not put on the wire (the
  // frozen SPI schema value is a local contract, and semantic validation of the
  // returned JSON belongs to the app layer).
  match request.schema() {
    Some(_) => {
      let response_format : Map[String, @json.Json] = Map([])
      response_format.set("type", @json.Json::string("json_object"))
      body.set("response_format", @json.Json::object(response_format))
    }
    None => ()
  }
  @json.Json::object(body).stringify()
}

// ---------------------------------------------------------------------------
// Response parsing
// ---------------------------------------------------------------------------

///|
/// Parse a 2xx Azure Chat Completions response into the frozen `ModelResponse`.
///
/// Malformed JSON, a non-object root, a missing/empty `choices` array, a
/// non-object choice/message, a missing or unsupported `content` shape and a
/// non-string `finish_reason` are all `fatal_protocol`.
fn parse_response(
  response : @local.HttpResponse,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  let status = response.status()
  if !response.is_success() {
    return Err(http_status_failure(response))
  }
  let parsed = @json.parse(response.body()) catch {
    _ => return Err(protocol_failure(status, "response body is not valid JSON"))
  }
  let root = match parsed {
    @json.Object(fields) => fields
    _ =>
      return Err(protocol_failure(status, "response root is not a JSON object"))
  }
  let choices = match root.get("choices") {
    Some(@json.Array(items)) => items
    _ => return Err(protocol_failure(status, "response has no choices array"))
  }
  if choices.length() == 0 {
    return Err(protocol_failure(status, "response choices array is empty"))
  }
  let choice = match choices[0] {
    @json.Object(fields) => fields
    _ =>
      return Err(
        protocol_failure(status, "response choice is not a JSON object"),
      )
  }
  let message = match choice.get("message") {
    Some(@json.Object(fields)) => fields
    _ =>
      return Err(
        protocol_failure(status, "response choice has no message object"),
      )
  }
  let text = match message.get("content") {
    Some(@json.String(text)) => text
    Some(@json.Array(parts)) =>
      match content_parts_text(parts) {
        Ok(text) => text
        Err(reason) => return Err(protocol_failure(status, reason))
      }
    _ =>
      return Err(
        protocol_failure(
          status, "response message content is missing or unsupported",
        ),
      )
  }
  let finish_reason = match choice.get("finish_reason") {
    Some(@json.String(reason)) => finish_reason_from_wire(reason)
    Some(@json.Null) => @spi.FinishReason::Other("unknown")
    None => @spi.FinishReason::Other("unknown")
    _ =>
      return Err(
        protocol_failure(status, "response finish_reason is not a string"),
      )
  }
  let (usage, usage_estimated) = match exact_usage(root.get("usage")) {
    Some(usage) => (usage, false)
    None =>
      // Missing/invalid usage is reported as estimated zero usage: the adapter
      // never fabricates a token count heuristic.
      match @spi.Usage::make(0, 0, 0) {
        Ok(usage) => (usage, true)
        Err(_) =>
          return Err(
            protocol_failure(status, "could not represent estimated usage"),
          )
      }
  }
  Ok(@spi.ModelResponse::make(text, finish_reason, usage, usage_estimated))
}

///|
/// Concatenate the text of an ordered content-part array.
///
/// Every element must be a JSON object with a string `text` field; an empty
/// array is a valid empty text. Any other shape is rejected so a malformed
/// response can never be silently treated as an empty success.
fn content_parts_text(parts : Array[@json.Json]) -> Result[String, String] {
  let builder = StringBuilder()
  for part in parts {
    match part {
      @json.Object(fields) =>
        match fields.get("text") {
          Some(@json.String(text)) => builder.write_string(text)
          _ => return Err("response content part has no text field")
        }
      _ => return Err("response content array element is not a JSON object")
    }
  }
  Ok(builder.to_string())
}

///|
/// Map the wire `finish_reason` onto the frozen `FinishReason`.
///
/// The OpenAI tokens are mapped one-to-one; any other server token becomes
/// `FinishReason::Other(token)` so information is not lost and no false
/// "stopped cleanly" claim is made.
fn finish_reason_from_wire(reason : String) -> @spi.FinishReason {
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
}

///|
/// Extract exact token usage when `usage` is a complete, non-negative,
/// integral object; otherwise `None` (the caller marks the usage estimated).
fn exact_usage(value : @json.Json?) -> @spi.Usage? {
  let fields = match value {
    Some(@json.Object(fields)) => fields
    _ => return None
  }
  let input_tokens = match fields.get("prompt_tokens") {
    Some(value) =>
      match non_negative_int(value) {
        Some(tokens) => tokens
        None => return None
      }
    None => return None
  }
  let output_tokens = match fields.get("completion_tokens") {
    Some(value) =>
      match non_negative_int(value) {
        Some(tokens) => tokens
        None => return None
      }
    None => return None
  }
  let total_tokens = match fields.get("total_tokens") {
    Some(value) =>
      match non_negative_int(value) {
        Some(tokens) => tokens
        None => return None
      }
    None => return None
  }
  match @spi.Usage::make(input_tokens, output_tokens, total_tokens) {
    Ok(usage) => Some(usage)
    Err(_) => None
  }
}

///|
/// A non-negative integral JSON number as `Int32`, or `None`.
fn non_negative_int(value : @json.Json) -> Int32? {
  match value {
    @json.Number(number, ..) =>
      if number >= 0.0 && number <= 2147483647.0 && number == number.floor() {
        Some(number.to_int())
      } else {
        None
      }
    _ => None
  }
}

// ---------------------------------------------------------------------------
// Failure classification
// ---------------------------------------------------------------------------

///|
/// Map a failed HTTP exchange onto `SpiError`.
///
/// Cancellation is reported as `SpiError::Cancelled` (never encoded, never
/// retried); every other exchange error uses the frozen
/// `HttpError::provider_message()` encoding, which carries only redacted
/// diagnostics.
fn map_http_error(error : @local.HttpError) -> @spi.SpiError {
  match error {
    @local.Cancelled => @spi.Cancelled
    _ => @spi.Provider(error.provider_message())
  }
}

///|
/// Build the `SpiError::Provider` for a non-2xx response.
///
/// The retry class comes from the frozen `@local.classify_status` mapping
/// (429 => retryable_rate_limit, 5xx => retryable_server except 501,
/// 401/403 => fatal_auth, other 4xx => fatal_request). `retry_after_ms`
/// prefers the Azure `retry-after-ms` header and falls back to the standard
/// `Retry-After` parsing in `@local.HttpResponse::retry_after_ms()`.
fn http_status_failure(response : @local.HttpResponse) -> @spi.SpiError {
  let status = response.status()
  let class = @local.classify_status(status)
  let retry_after_ms = effective_retry_after_ms(response)
  let detail = match safe_error_code(response.body()) {
    Some(code) => "Azure OpenAI request failed (error code " + code + ")"
    None => "Azure OpenAI request failed"
  }
  @spi.Provider(
    @local.encode_provider_failure(class, status, retry_after_ms, detail),
  )
}

///|
/// Encode a malformed-response failure as `fatal_protocol`.
fn protocol_failure(status : Int32, detail : String) -> @spi.SpiError {
  @spi.Provider(
    @local.encode_provider_failure(@local.FatalProtocol, status, 0, detail),
  )
}

///|
/// The server-requested retry delay for a failed response.
///
/// Azure sends `retry-after-ms` (milliseconds) while the standard header is
/// `Retry-After` (delta-seconds). `@local.HttpResponse::retry_after_ms()` only
/// understands the standard header, so this adapter reads `retry-after-ms`
/// first and only falls back to the frozen helper. Values are bounded to the
/// same 60 000 ms cap the frozen helper uses, so a server cannot request an
/// unbounded delay.
fn effective_retry_after_ms(response : @local.HttpResponse) -> Int32 {
  match response.header("retry-after-ms") {
    Some(raw) =>
      match parse_delta_ms(raw) {
        Some(delay_ms) => delay_ms
        None => response.retry_after_ms()
      }
    None => response.retry_after_ms()
  }
}

///|
/// Parse a non-negative delta in milliseconds, capped at 60 000 ms. Non-numeric
/// input yields `None` so the caller can fall back to `Retry-After`.
fn parse_delta_ms(raw : String) -> Int32? {
  let text = raw.trim()
  if text.length() == 0 {
    return None
  }
  let mut value : Int64 = 0
  for c in text {
    let code = c.to_int()
    if code < 48 || code > 57 {
      return None
    }
    value = value * 10 + (code - 48).to_int64()
    if value >= 60000 {
      return Some(60000)
    }
  }
  Some(value.to_int())
}

///|
/// Extract a safe `error.code` token from a failure body, if one is present.
///
/// Response bodies are untrusted and may echo request data, so only a short
/// identifier-shaped code is surfaced; the message/body text is never included
/// in an error string.
fn safe_error_code(body : String) -> String? {
  let parsed = @json.parse(body) catch { _ => return None }
  let root = match parsed {
    @json.Object(fields) => fields
    _ => return None
  }
  let error = match root.get("error") {
    Some(@json.Object(fields)) => fields
    _ => return None
  }
  let code = match error.get("code") {
    Some(@json.String(code)) => code
    _ => return None
  }
  if is_safe_error_code(code) {
    Some(code)
  } else {
    None
  }
}

///|
/// Whether a server error code is safe to surface: 1..=64 identifier
/// characters (letters, digits, `.`, `-`, `_`).
fn is_safe_error_code(code : String) -> Bool {
  if code.length() == 0 || code.length() > 64 {
    return false
  }
  for c in code {
    let char_code = c.to_int()
    let is_alpha = (char_code >= 65 && char_code <= 90) ||
      (char_code >= 97 && char_code <= 122)
    let is_digit = char_code >= 48 && char_code <= 57
    if is_alpha || is_digit {
      continue
    }
    if c == '.' || c == '-' || c == '_' {
      continue
    }
    return false
  }
  true
}
