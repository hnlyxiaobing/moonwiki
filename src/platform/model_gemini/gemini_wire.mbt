// platform/model_gemini: JSON wire mapping and provider-failure classification
// for the Gemini `generateContent` adapter.
//
// Everything in this file is pure: it parses request-response JSON values and
// builds redacted `SpiError` values. It performs no I/O and adds nothing to the
// public API (all helpers are package-private).

// ---------------------------------------------------------------------------
// Small JSON access helpers
// ---------------------------------------------------------------------------

///|
/// Look up an object field; `None` for a non-object value or a missing field.
fn json_field(value : @json.Json, name : String) -> @json.Json? {
  match value {
    @json.Json::Object(fields) => fields.get(name)
    _ => None
  }
}

///|
/// Look up a string field; `None` for a non-object, a missing field or a
/// non-string value.
fn json_string_field(value : @json.Json, name : String) -> String? {
  match json_field(value, name) {
    Some(@json.Json::String(text)) => Some(text)
    _ => None
  }
}

///|
/// Look up an array field; `None` for a non-object, a missing field or a
/// non-array value.
fn json_array_field(value : @json.Json, name : String) -> Array[@json.Json]? {
  match json_field(value, name) {
    Some(@json.Json::Array(items)) => Some(items)
    _ => None
  }
}

///|
/// Look up a non-negative, integral JSON number field that fits `Int32`.
///
/// Negative, fractional, non-numeric, non-finite or out-of-range values are all
/// reported as missing so the caller can mark the usage as estimated instead of
/// echoing an untrusted number into the accounting layer.
fn json_non_negative_int_field(value : @json.Json, name : String) -> Int32? {
  match json_field(value, name) {
    Some(@json.Json::Number(number, ..)) =>
      if number >= 0.0 && number <= 2147483647.0 && number.floor() == number {
        Some(number.to_int())
      } else {
        None
      }
    _ => None
  }
}

// ---------------------------------------------------------------------------
// Success response parsing
// ---------------------------------------------------------------------------

///|
/// Parse a 2xx `generateContent` response into the frozen SPI response DTO.
///
/// Shape rules (task-frozen):
/// * `candidates` must be a non-empty array of objects, otherwise
///   `fatal_protocol` (a prompt-blocked response reports `promptFeedback` and
///   no candidates).
/// * `candidates[0].content.parts[].text` are concatenated in order. A missing
///   `content` (e.g. a SAFETY-blocked candidate) or `parts` list yields empty
///   text; non-text parts (function calls and similar) are ignored because this
///   adapter does not declare tools. A non-array `parts` value is
///   `fatal_protocol`.
/// * `finishReason` is mapped by [`finish_reason_of`].
/// * `usageMetadata` is mapped by [`usage_of`]; absent/partial metadata yields
///   `usage_estimated = true`.
fn parse_success_response(
  response : @local.HttpResponse,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  let status = response.status()
  let parsed = @json.parse(response.body()) catch {
    _ =>
      return Err(
        protocol_failure(status, "gemini response body is not valid JSON"),
      )
  }
  let candidates = match json_field(parsed, "candidates") {
    Some(@json.Json::Array(items)) => items
    Some(_) =>
      return Err(
        protocol_failure(status, "gemini response candidates is not an array"),
      )
    None =>
      return Err(protocol_failure(status, "gemini response has no candidates"))
  }
  if candidates.length() == 0 {
    return Err(protocol_failure(status, "gemini response has no candidates"))
  }
  let candidate = candidates[0]
  if !(candidate is @json.Json::Object(_)) {
    return Err(
      protocol_failure(status, "gemini response candidate is not an object"),
    )
  }
  let text = match candidate_text(candidate) {
    Ok(text) => text
    Err(reason) => return Err(protocol_failure(status, reason))
  }
  let finish_reason = finish_reason_of(candidate)
  let (usage, usage_estimated) = match usage_of(parsed) {
    Ok(pair) => pair
    Err(reason) => return Err(protocol_failure(status, reason))
  }
  Ok(@spi.ModelResponse::make(text, finish_reason, usage, usage_estimated))
}

///|
/// Concatenate the text parts of `candidate.content.parts`.
fn candidate_text(candidate : @json.Json) -> Result[String, String] {
  let parts : Array[@json.Json] = match json_field(candidate, "content") {
    Some(content) =>
      match json_field(content, "parts") {
        Some(@json.Json::Array(parts)) => parts
        Some(_) => return Err("gemini response content.parts is not an array")
        None => []
      }
    None => []
  }
  let builder = StringBuilder()
  for part in parts {
    match json_string_field(part, "text") {
      Some(text) => builder.write_string(text)
      None => ()
    }
  }
  Ok(builder.to_string())
}

///|
/// Map Gemini's `finishReason` string onto the frozen SPI finish reason.
///
/// Frozen mapping: `STOP` -> `Stop`, `MAX_TOKENS` -> `Length`,
/// `SAFETY`/`RECITATION` -> `ContentFilter`, every other token -> `Other(token)`
/// (the raw token is preserved). A missing `finishReason` maps to `Other("")`.
fn finish_reason_of(candidate : @json.Json) -> @spi.FinishReason {
  match json_string_field(candidate, "finishReason") {
    Some("STOP") => @spi.FinishReason::Stop
    Some("MAX_TOKENS") => @spi.FinishReason::Length
    Some("SAFETY") => @spi.FinishReason::ContentFilter
    Some("RECITATION") => @spi.FinishReason::ContentFilter
    Some(other) => @spi.FinishReason::Other(other)
    None => @spi.FinishReason::Other("")
  }
}

///|
/// Map top-level `usageMetadata` onto the SPI usage DTO.
///
/// `usage_estimated = false` only when all three counts are present as
/// non-negative integral numbers. Otherwise every present count is used, a
/// missing `totalTokenCount` is derived as `prompt + candidates` (clamped to
/// `Int32` max) and the result is marked estimated. Absent or malformed metadata
/// yields zero counts marked estimated.
fn usage_of(root : @json.Json) -> Result[(@spi.Usage, Bool), String] {
  let metadata = match json_field(root, "usageMetadata") {
    Some(metadata) => metadata
    None => return zero_usage(true)
  }
  if !(metadata is @json.Json::Object(_)) {
    return zero_usage(true)
  }
  let prompt = json_non_negative_int_field(metadata, "promptTokenCount")
  let candidates = json_non_negative_int_field(metadata, "candidatesTokenCount")
  let total = json_non_negative_int_field(metadata, "totalTokenCount")
  let input_tokens = prompt.unwrap_or(0)
  let output_tokens = candidates.unwrap_or(0)
  let total_tokens = match total {
    Some(total) => total
    None => sum_tokens(input_tokens, output_tokens)
  }
  let estimated = prompt is None || candidates is None || total is None
  match @spi.Usage::make(input_tokens, output_tokens, total_tokens) {
    Ok(usage) => Ok((usage, estimated))
    Err(_) => Err("gemini usage metadata is invalid")
  }
}

///|
/// Zero usage, used when metadata is absent or malformed.
fn zero_usage(estimated : Bool) -> Result[(@spi.Usage, Bool), String] {
  match @spi.Usage::make(0, 0, 0) {
    Ok(usage) => Ok((usage, estimated))
    Err(_) => Err("gemini usage metadata is invalid")
  }
}

///|
/// `Int64` addition clamped to `Int32` max, so deriving a missing total can
/// never overflow.
fn sum_tokens(first : Int32, second : Int32) -> Int32 {
  let sum = first.to_int64() + second.to_int64()
  if sum > 2147483647L {
    2147483647
  } else {
    sum.to_int()
  }
}

// ---------------------------------------------------------------------------
// Non-2xx failure classification
// ---------------------------------------------------------------------------

///|
/// Build the frozen `SpiError::Provider` encoding for a non-2xx response.
///
/// The detail is built only from a sanitised Google error-status token (or a
/// fixed placeholder); the response body itself, request headers and the URL are
/// never echoed.
fn provider_failure(response : @local.HttpResponse) -> @spi.SpiError {
  let status = response.status()
  let class = classify_failure(status, response.body())
  let detail = "gemini generateContent failed: " + failure_kind(response.body())
  @spi.Provider(
    @local.encode_provider_failure(
      class,
      status,
      response.retry_after_ms(),
      detail,
    ),
  )
}

///|
/// Build the frozen `SpiError::Provider` encoding for an unparsable/ill-shaped
/// success response.
fn protocol_failure(status : Int32, detail : String) -> @spi.SpiError {
  @spi.Provider(
    @local.encode_provider_failure(
      @local.FatalProtocol,
      status,
      0,
      "gemini response error: " + detail,
    ),
  )
}

///|
/// Deterministic retry classification for a non-2xx status.
///
/// * `429` -> `retryable_rate_limit` (always).
/// * `403` -> `retryable_rate_limit` when the Google error envelope mentions a
///   quota/rate-limit condition (see [`body_indicates_quota`]), otherwise
///   `fatal_auth` (Google reports exhausted quota as 403 RESOURCE_EXHAUSTED
///   instead of 429).
/// * Every other status -> the frozen [`@local.classify_status`] table. Note
///   that this keeps `501` as `fatal_protocol` rather than `retryable_server`
///   (a not-implemented operation cannot be fixed by retrying).
fn classify_failure(status : Int32, body : String) -> @local.RetryClass {
  if status == 429 {
    return @local.RetryableRateLimit
  }
  if status == 403 {
    if body_indicates_quota(body) {
      return @local.RetryableRateLimit
    }
    return @local.FatalAuth
  }
  @local.classify_status(status)
}

///|
/// Whether a 403 error envelope describes an exhausted quota/rate limit.
///
/// Deterministic rule: parse the body as JSON, collect the case-insensitive
/// strings from `error.status`, `error.message` and every
/// `error.details[].reason`, and report a rate-limit condition when any of them
/// contains one of the markers `resource_exhausted`, `quota`, `rate_limit` or
/// `rate limit`. Any other (or unparsable) body is treated as an authentication
/// failure, which is the safe default for a 403.
fn body_indicates_quota(body : String) -> Bool {
  for text in google_error_strings(body) {
    let lowered = text.to_lower()
    if lowered.contains("resource_exhausted") ||
      lowered.contains("quota") ||
      lowered.contains("rate_limit") ||
      lowered.contains("rate limit") {
      return true
    }
  }
  false
}

///|
/// The structured strings of a Google error envelope, for classification only.
fn google_error_strings(body : String) -> Array[String] {
  let out : Array[String] = []
  let parsed = @json.parse(body) catch { _ => return out }
  let error = match json_field(parsed, "error") {
    Some(error) => error
    None => return out
  }
  match json_string_field(error, "status") {
    Some(text) => out.push(text)
    None => ()
  }
  match json_string_field(error, "message") {
    Some(text) => out.push(text)
    None => ()
  }
  match json_array_field(error, "details") {
    Some(details) =>
      for detail in details {
        match json_string_field(detail, "reason") {
          Some(text) => out.push(text)
          None => ()
        }
      }
    None => ()
  }
  out
}

///|
/// A redacted, log-safe failure kind: the Google `error.status` token when it is
/// a plain uppercase identifier, else a fixed placeholder. Never the body.
fn failure_kind(body : String) -> String {
  let parsed = @json.parse(body) catch { _ => return "unstructured error" }
  let error = match json_field(parsed, "error") {
    Some(error) => error
    None => return "unstructured error"
  }
  match json_string_field(error, "status") {
    Some(token) =>
      if is_google_status_token(token) {
        token
      } else {
        "unstructured error"
      }
    None => "unstructured error"
  }
}

///|
/// Whether `token` is a safe-to-log Google error-status token: 1..=64 ASCII
/// uppercase letters, digits or `_`.
fn is_google_status_token(token : String) -> Bool {
  if token.length() == 0 || token.length() > 64 {
    return false
  }
  for c in token {
    let code = c.to_int()
    let is_upper = code >= 65 && code <= 90
    let is_digit = code >= 48 && code <= 57
    if !is_upper && !is_digit && c != '_' {
      return false
    }
  }
  true
}
