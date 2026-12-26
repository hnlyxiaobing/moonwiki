///|
pub let model_cache_key_version : String = "moonwiki-model-cache-key@2"

///|
pub let model_cache_schema_version : Int32 = 1

///|
pub let model_cache_redaction_policy_version : String = "sensitive-scan@1:redact_except_private_key_skip"

///|
struct ModelCacheIdentity {
  provider : String
  endpoint : String
  api_version : String
  deployment : String
  reasoning_effort : String?
}

///|
pub fn ModelCacheIdentity::make(
  provider : String,
  endpoint : String,
  api_version : String,
  deployment : String,
  reasoning_effort? : String,
) -> Result[ModelCacheIdentity, SessionError] {
  if provider.length() == 0 {
    return Err(InvalidInput("model cache identity provider is empty"))
  }
  if endpoint.length() == 0 ||
    endpoint.contains_char('@') ||
    endpoint.contains_char('?') ||
    endpoint.contains_char('#') {
    return Err(
      InvalidInput(
        "model cache identity endpoint must be a credential-free canonical URL",
      ),
    )
  }
  match reasoning_effort {
    Some(e) =>
      if !@model_openai.is_valid_reasoning_effort(e) {
        return Err(
          InvalidInput(
            "model cache identity reasoning_effort must be one of none, minimal, low, medium, high",
          ),
        )
      }
    None => ()
  }
  Ok(ModelCacheIdentity::{
    provider,
    endpoint,
    api_version,
    deployment,
    reasoning_effort,
  })
}

///|
fn mc_json_optional(value : String?) -> String {
  state_json_optional(value)
}

///|
fn mc_json_optional_int(value : Int32?) -> String {
  match value {
    Some(n) => n.to_string()
    None => "null"
  }
}

///|
fn mc_json_optional_double(value : Double?) -> String {
  match value {
    Some(d) => d.to_string()
    None => "null"
  }
}

///|
fn model_cache_identity_payload(
  identity : ModelCacheIdentity,
  request : @spi.ModelRequest,
) -> String {
  let mut out = "{\"key_version\":" +
    state_json_string(model_cache_key_version) +
    ",\"redaction_policy_version\":" +
    state_json_string(model_cache_redaction_policy_version) +
    ",\"generation_protocol\":" +
    state_json_string(@document.OutputFormat::PageJson.protocol_version()) +
    ",\"provider\":" +
    state_json_string(identity.provider) +
    ",\"endpoint\":" +
    state_json_string(identity.endpoint) +
    ",\"provider_params\":{\"api_version\":" +
    state_json_string(identity.api_version) +
    ",\"deployment\":" +
    state_json_string(identity.deployment) +
    ",\"reasoning_effort\":" +
    mc_json_optional(identity.reasoning_effort) +
    "},\"request\":{\"model\":" +
    state_json_string(request.model()) +
    ",\"revision\":" +
    mc_json_optional(request.revision()) +
    ",\"schema\":" +
    mc_json_optional(request.schema()) +
    ",\"language\":" +
    mc_json_optional(request.language()) +
    ",\"temperature\":" +
    mc_json_optional_double(request.temperature()) +
    ",\"max_output_tokens\":" +
    mc_json_optional_int(request.max_output_tokens()) +
    ",\"messages\":["
  let messages = request.messages()
  let mut i = 0
  while i < messages.length() {
    if i > 0 {
      out = out + ","
    }
    let message = messages[i]
    out = out +
      "{\"role\":" +
      state_json_string(message.role().to_string()) +
      ",\"name\":" +
      mc_json_optional(message.name()) +
      ",\"content\":" +
      state_json_string(message.content()) +
      "}"
    i = i + 1
  }
  out = out + "]}}"
  out
}

///|
fn model_cache_record_body(
  identity_key : String,
  response : @spi.ModelResponse,
) -> String {
  let usage = response.usage()
  "{\"schema_version\":" +
  model_cache_schema_version.to_string() +
  ",\"key\":" +
  state_json_string(identity_key) +
  ",\"response\":{\"text\":" +
  state_json_string(response.text()) +
  ",\"finish_reason\":" +
  state_json_string(response.finish_reason().to_string()) +
  ",\"usage\":{\"input_tokens\":" +
  usage.input_tokens().to_string() +
  ",\"output_tokens\":" +
  usage.output_tokens().to_string() +
  ",\"total_tokens\":" +
  usage.total_tokens().to_string() +
  "},\"usage_estimated\":" +
  state_json_bool(response.usage_estimated()) +
  "}}"
}

///|
fn model_cache_record_for_response(
  identity_key : String,
  response : @spi.ModelResponse,
) -> String {
  let body = model_cache_record_body(identity_key, response)
  let digest = @local.content_digest(body)
  body[:body.length() - 1].to_owned() +
  ",\"checksum\":" +
  state_json_string(digest) +
  "}"
}

///|
priv enum ModelCacheDecode {
  Hit(@spi.ModelResponse)
  Invalid(String)
}

///|
fn mc_exact_object(
  value : StateJsonValue,
  expected_count : Int32,
  label : String,
) -> Result[Array[(String, StateJsonValue)], String] {
  match value {
    JsonObject(fields) =>
      if fields.length() == expected_count {
        Ok(fields)
      } else {
        Err(label + " has unexpected fields")
      }
    _ => Err(label + " must be an object")
  }
}

///|
fn mc_string_field(
  fields : Array[(String, StateJsonValue)],
  name : String,
) -> Result[String, String] {
  match state_field(fields, name) {
    Some(JsonText(text)) => Ok(text)
    Some(_) => Err(name + " must be a string")
    None => Err(name + " is missing")
  }
}

///|
fn mc_non_negative_int_field(
  fields : Array[(String, StateJsonValue)],
  name : String,
) -> Result[Int32, String] {
  match state_field(fields, name) {
    Some(JsonNumber(token)) =>
      match state_parse_int(token) {
        Some(value) =>
          if value >= 0 {
            Ok(value)
          } else {
            Err(name + " must be non-negative")
          }
        None => Err(name + " must be a non-negative integer")
      }
    Some(_) => Err(name + " must be a number")
    None => Err(name + " is missing")
  }
}

///|
fn mc_bool_field(
  fields : Array[(String, StateJsonValue)],
  name : String,
) -> Result[Bool, String] {
  match state_field(fields, name) {
    Some(JsonBool(flag)) => Ok(flag)
    Some(_) => Err(name + " must be a boolean")
    None => Err(name + " is missing")
  }
}

///|
fn mc_parse_finish_reason(text : String) -> @spi.FinishReason? {
  match text {
    "stop" => Some(@spi.FinishReason::Stop)
    "length" => Some(@spi.FinishReason::Length)
    "content_filter" => Some(@spi.FinishReason::ContentFilter)
    "tool_calls" => Some(@spi.FinishReason::ToolCalls)
    _ =>
      if text.has_prefix("other:") {
        Some(@spi.FinishReason::Other(text[6:].to_owned()))
      } else {
        None
      }
  }
}

///|
fn model_cache_decode_record(
  expected_key : String,
  text : String,
) -> ModelCacheDecode {
  let parsed = match state_parse_json(text) {
    Ok(value) => value
    Err(_) => return Invalid("invalid JSON")
  }
  let fields = match mc_exact_object(parsed, 4, "cache record") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let version = match mc_non_negative_int_field(fields, "schema_version") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  if version != model_cache_schema_version {
    return Invalid("unsupported cache record schema version")
  }
  let key = match mc_string_field(fields, "key") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  if key != expected_key {
    return Invalid("cache identity mismatch")
  }
  let checksum = match mc_string_field(fields, "checksum") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let response_value = match state_field(fields, "response") {
    Some(value) => value
    None => return Invalid("response is missing")
  }
  let response_fields = match mc_exact_object(response_value, 4, "response") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let text_value = match mc_string_field(response_fields, "text") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let finish_text = match mc_string_field(response_fields, "finish_reason") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let finish_reason = match mc_parse_finish_reason(finish_text) {
    Some(value) => value
    None => return Invalid("finish_reason is invalid")
  }
  let estimated = match mc_bool_field(response_fields, "usage_estimated") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let usage_value = match state_field(response_fields, "usage") {
    Some(value) => value
    None => return Invalid("usage is missing")
  }
  let usage_fields = match mc_exact_object(usage_value, 3, "usage") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let input_tokens = match
    mc_non_negative_int_field(usage_fields, "input_tokens") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let output_tokens = match
    mc_non_negative_int_field(usage_fields, "output_tokens") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let total_tokens = match
    mc_non_negative_int_field(usage_fields, "total_tokens") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let stored_usage = match
    @spi.Usage::make(input_tokens, output_tokens, total_tokens) {
    Ok(value) => value
    Err(_) => return Invalid("usage is invalid")
  }
  let stored_response = @spi.ModelResponse::make(
    text_value, finish_reason, stored_usage, estimated,
  )
  let body = model_cache_record_body(expected_key, stored_response)
  if @local.content_digest(body) != checksum {
    return Invalid("checksum mismatch")
  }
  let zero_usage = match @spi.Usage::make(0, 0, 0) {
    Ok(value) => value
    Err(_) => return Invalid("zero usage could not be constructed")
  }
  Hit(@spi.ModelResponse::make(text_value, finish_reason, zero_usage, false))
}

///|
fn model_cache_hooks_for(
  identity : ModelCacheIdentity,
  root : String,
) -> @usecases.ModelCacheHooks {
  @usecases.ModelCacheHooks::make(
    fn(request) {
      let key = model_cache_identity_payload(identity, request)
      let locator = @local.content_digest(key)
      match @local.model_cache_read(root, locator) {
        Hit(text) =>
          match model_cache_decode_record(key, text) {
            Hit(response) => @usecases.ModelCacheLookup::Hit(response)
            Invalid(reason) => {
              let _ = reason
              @usecases.ModelCacheLookup::WarningMiss(
                "model cache: corrupt or incompatible entry ignored (miss)",
              )
            }
          }
        Miss => @usecases.ModelCacheLookup::Miss
        Corrupt(_) =>
          @usecases.ModelCacheLookup::WarningMiss(
            "model cache: corrupt or incompatible entry ignored (miss)",
          )
        Unavailable(_) =>
          @usecases.ModelCacheLookup::WarningMiss(
            "model cache: cache unavailable; continuing without cache (miss)",
          )
      }
    },
    fn(request, response) {
      let key = model_cache_identity_payload(identity, request)
      let locator = @local.content_digest(key)
      let record = model_cache_record_for_response(key, response)
      match @local.model_cache_write_if_absent(root, locator, record) {
        Stored => @usecases.ModelCacheStore::Stored
        AlreadyExists =>
          @usecases.ModelCacheStore::Conflict(
            "model cache: existing entry kept (put-if-absent conflict)",
          )
        Failed(_) =>
          @usecases.ModelCacheStore::Failed(
            "model cache: could not store response; continuing without cache",
          )
      }
    },
  )
}

///|
pub fn[G, M, E] Session::with_model_cache(
  self : Session[G, M, E],
  identity : ModelCacheIdentity,
  cache_root : String?,
) -> Result[Session[G, M, E], SessionError] {
  let root = match cache_root {
    Some(path) => path
    None =>
      match @local.default_model_cache_root() {
        Ok(path) => path
        Err(e) =>
          return Err(
            InvalidInput("model cache root unavailable: " + e.message()),
          )
      }
  }
  match @local.model_cache_prepare_root(root) {
    Ok(_) => ()
    Err(e) =>
      return Err(InvalidInput("model cache unavailable: " + e.message()))
  }
  self.model_cache[0] = Some(model_cache_hooks_for(identity, root))
  Ok(self)
}

///|
fn[G, M, E, P] services_with_session_cache(
  session : Session[G, M, E],
  services : @usecases.Services[G, M, E, P],
) -> @usecases.Services[G, M, E, P] {
  let services = match session.model_cache[0] {
    Some(hooks) => @usecases.Services::with_model_cache(services, hooks)
    None => services
  }
  let services = match session.deterministic_cache[0] {
    Some(hooks) => @usecases.Services::with_deterministic_cache(services, hooks)
    None => services
  }
  @usecases.Services::with_snapshot_commit_resolver(
    services,
    session.snapshot_commit_resolver[0],
  )
}
