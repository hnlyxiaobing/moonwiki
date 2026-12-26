///|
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
fn protocol_failure(status : Int32, detail : String) -> @spi.SpiError {
  @spi.SpiError::Provider(
    @local.encode_provider_failure(@local.FatalProtocol, status, 0, detail),
  )
}

///|
fn map_http_error(error : @local.HttpError) -> @spi.SpiError {
  match error {
    @local.HttpError::Cancelled => @spi.SpiError::Cancelled
    other => @spi.SpiError::Provider(other.provider_message())
  }
}
