///|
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
fn protocol_failure(status : Int32, detail : String) -> @spi.SpiError {
  @spi.SpiError::Provider(
    @local.encode_provider_failure(@local.FatalProtocol, status, 0, detail),
  )
}

///|
fn json_string_field(fields : Map[String, @json.Json], key : String) -> String? {
  match fields.get(key) {
    Some(@json.Json::String(value)) => Some(value)
    _ => None
  }
}

///|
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
