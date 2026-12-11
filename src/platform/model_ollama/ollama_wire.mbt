// Wire mapping between the frozen `api:spi` DTOs and Ollama's `/api/chat`
// JSON protocol, plus the shared provider-failure classification.
//
// Everything here is pure: no I/O, no clock, no randomness. Expected failures
// are `Result` values carrying a redacted `SpiError::Provider` encoding; request
// headers, credentials and response bodies are never echoed into an error.
//
// Wire mapping (frozen by task-5 / product spec 10.3):
//   request  { model, messages: [{role, content}], stream: false,
//              options: {temperature?, num_predict?}, format?: "json" }
//   response message.content -> text
//            done_reason stop -> Stop, length -> Length, other -> Other(raw),
//            missing -> Stop iff `done` is true (otherwise Other("incomplete"))
//            prompt_eval_count / eval_count -> Usage (total = sum);
//            a missing count sets usage_estimated = true
//
// `revision`, `language` and `request_id` never go on the wire: Ollama has no
// concept of a model revision, a response language or a request id, and they
// stay in the `ModelRequest` for fingerprinting / Recording-Replay only.

///|
/// Build the JSON request body for one `/api/chat` call.
///
/// The body is deterministic for a given request (no clock/UUID) and uses the
/// stdlib JSON encoder, so arbitrary message content is escaped exactly once.
/// `options` is always present (possibly empty); `format` is `"json"` exactly
/// when the request carries a schema (Ollama's structured-output mode).
fn chat_request_body(model : String, request : @spi.ModelRequest) -> String {
  let messages : Array[@json.Json] = []
  for message in request.messages() {
    let fields : Map[String, @json.Json] = Map([])
    fields["role"] = @json.Json::string(message.role().to_string())
    fields["content"] = @json.Json::string(message.content())
    messages.push(@json.Json::object(fields))
  }
  let options : Map[String, @json.Json] = Map([])
  match request.temperature() {
    Some(temperature) =>
      options["temperature"] = @json.Json::number(temperature)
    None => ()
  }
  match request.max_output_tokens() {
    Some(max_tokens) =>
      options["num_predict"] = @json.Json::number(max_tokens.to_double())
    None => ()
  }
  let payload : Map[String, @json.Json] = Map([])
  payload["model"] = @json.Json::string(model)
  payload["messages"] = @json.Json::array(messages)
  payload["stream"] = @json.Json::boolean(false)
  payload["options"] = @json.Json::object(options)
  match request.schema() {
    Some(_) => payload["format"] = @json.Json::string("json")
    None => ()
  }
  @json.Json::object(payload).stringify()
}

///|
/// Pick the model name that goes on the wire.
///
/// The request model always wins; `default_model` is only a defensive fallback
/// for a request that carries no model (validated `ModelRequest`s reject that).
fn request_model(
  default_model : String?,
  request : @spi.ModelRequest,
) -> Result[String, @spi.SpiError] {
  if request.model().length() > 0 {
    return Ok(request.model())
  }
  match default_model {
    Some(model) =>
      if model.length() > 0 {
        Ok(model)
      } else {
        Err(@spi.SpiError::InvalidArgument("ollama default model is empty"))
      }
    None => Err(@spi.SpiError::InvalidArgument("ollama request model is empty"))
  }
}

///|
/// Parse one successful `/api/chat` response body into a `ModelResponse`.
///
/// `status` is the HTTP status used in the protocol-failure encoding (always
/// 2xx here, because non-2xx responses are classified by [`http_status_failure`]
/// before parsing). A malformed body or a missing/wrongly typed required field
/// is `fatal_protocol`, never a fabricated empty response.
fn parse_chat_response(
  status : Int32,
  body : String,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  let json : @json.Json = @json.parse(body) catch {
    _ => return Err(protocol_failure(status, "response body is not valid JSON"))
  }
  let object = match json {
    @json.Json::Object(object) => object
    _ =>
      return Err(protocol_failure(status, "response body is not a JSON object"))
  }
  let message = match object.get("message") {
    Some(@json.Json::Object(message)) => message
    _ =>
      return Err(
        protocol_failure(status, "response is missing message.content"),
      )
  }
  let text = match message.get("content") {
    Some(@json.Json::String(content)) => content
    _ =>
      return Err(
        protocol_failure(status, "response is missing message.content"),
      )
  }
  let finish_reason = match finish_reason_of(object) {
    Ok(reason) => reason
    Err(detail) => return Err(protocol_failure(status, detail))
  }
  let (usage, usage_estimated) = match usage_of(object) {
    Ok(parsed) => parsed
    Err(detail) => return Err(protocol_failure(status, detail))
  }
  Ok(@spi.ModelResponse::make(text, finish_reason, usage, usage_estimated))
}

///|
/// Map `done_reason` / `done` onto the frozen `FinishReason`.
fn finish_reason_of(
  object : Map[String, @json.Json],
) -> Result[@spi.FinishReason, String] {
  match object.get("done_reason") {
    Some(@json.Json::String(reason)) =>
      Ok(
        match reason {
          "stop" => @spi.FinishReason::Stop
          "length" => @spi.FinishReason::Length
          other => @spi.FinishReason::Other(other)
        },
      )
    Some(_) => Err("done_reason is not a string")
    None =>
      match object.get("done") {
        Some(@json.Json::True) => Ok(@spi.FinishReason::Stop)
        Some(@json.Json::False) => Ok(@spi.FinishReason::Other("incomplete"))
        Some(_) => Err("done is not a boolean")
        None => Err("response is missing done_reason")
      }
  }
}

///|
/// Map `prompt_eval_count` / `eval_count` onto `Usage`.
///
/// Both counts present -> exact usage. Either count missing -> the present one
/// is used, the missing one counts as 0 and `usage_estimated` is true. A
/// present count that is not a non-negative integer is a protocol failure.
fn usage_of(
  object : Map[String, @json.Json],
) -> Result[(@spi.Usage, Bool), String] {
  let prompt_tokens = match optional_token_count(object, "prompt_eval_count") {
    Ok(count) => count
    Err(detail) => return Err(detail)
  }
  let eval_tokens = match optional_token_count(object, "eval_count") {
    Ok(count) => count
    Err(detail) => return Err(detail)
  }
  let input_tokens = prompt_tokens.unwrap_or(0)
  let output_tokens = eval_tokens.unwrap_or(0)
  let total_tokens = input_tokens + output_tokens
  let usage = match
    @spi.Usage::make(input_tokens, output_tokens, total_tokens) {
    Ok(usage) => usage
    Err(_) => return Err("token counts are out of range")
  }
  let estimated = match (prompt_tokens, eval_tokens) {
    (Some(_), Some(_)) => false
    _ => true
  }
  Ok((usage, estimated))
}

///|
/// Read one optional non-negative integer token count.
fn optional_token_count(
  object : Map[String, @json.Json],
  key : String,
) -> Result[Int32?, String] {
  match object.get(key) {
    None => Ok(None)
    Some(@json.Json::Number(value, ..)) => {
      let integral = value.floor() == value
      if !integral || value < 0.0 || value > 2147483647.0 {
        Err(key + " is not a non-negative integer")
      } else {
        Ok(Some(value.to_int()))
      }
    }
    Some(_) => Err(key + " is not a number")
  }
}

///|
/// Classify a non-2xx HTTP response into the frozen provider-failure encoding.
///
/// Detail is a fixed redacted summary: the response body and headers are never
/// echoed (they may contain prompt text, model output or a gateway token).
fn http_status_failure(response : @local.HttpResponse) -> @spi.SpiError {
  let status = response.status()
  @spi.SpiError::Provider(
    @local.encode_provider_failure(
      @local.classify_status(status),
      status,
      response.retry_after_ms(),
      "ollama chat request failed",
    ),
  )
}

///|
/// Encode a malformed/incomplete successful response body as `fatal_protocol`.
fn protocol_failure(status : Int32, detail : String) -> @spi.SpiError {
  @spi.SpiError::Provider(
    @local.encode_provider_failure(@local.FatalProtocol, status, 0, detail),
  )
}

///|
/// Map a transport/config error onto the SPI error.
///
/// Cancellation is the only error that is not a provider failure: it must stay
/// distinguishable so the runner releases its budget instead of retrying.
fn map_http_error(error : @local.HttpError) -> @spi.SpiError {
  match error {
    @local.HttpError::Cancelled => @spi.SpiError::Cancelled
    other => @spi.SpiError::Provider(other.provider_message())
  }
}
