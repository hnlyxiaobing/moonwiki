///|
fn request_body_json(request : @spi.ModelRequest) -> String {
  let messages : Array[@json.Json] = []
  for message in request.messages() {
    let fields : Map[String, @json.Json] = Map([])
    fields.set("role", @json.Json::string(message.role().to_string()))
    fields.set("content", @json.Json::string(message.content()))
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

///|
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

///|
fn map_http_error(error : @local.HttpError) -> @spi.SpiError {
  match error {
    @local.Cancelled => @spi.Cancelled
    _ => @spi.Provider(error.provider_message())
  }
}

///|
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
fn protocol_failure(status : Int32, detail : String) -> @spi.SpiError {
  @spi.Provider(
    @local.encode_provider_failure(@local.FatalProtocol, status, 0, detail),
  )
}

///|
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
