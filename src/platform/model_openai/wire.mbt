///|
fn chat_completions_url(network : @local.NetworkConfig) -> String {
  trim_trailing_slashes(network.base_url()) + "/chat/completions"
}

///|
fn trim_trailing_slashes(value : String) -> String {
  let mut end = value.length()
  while end > 0 && value.at(end - 1) == '/' {
    end = end - 1
  }
  value[:end].to_owned()
}

///|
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

///|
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
fn zero_usage(status : Int32) -> Result[(@spi.Usage, Bool), @spi.SpiError] {
  match @spi.Usage::make(0, 0, 0) {
    Ok(usage) => Ok((usage, true))
    Err(_) => Err(protocol_failure(status, "could not build an empty usage"))
  }
}

///|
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

///|
fn json_field(value : @json.Json, name : String) -> @json.Json? {
  match value {
    @json.Json::Object(fields) => fields.get(name)
    _ => None
  }
}

///|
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
