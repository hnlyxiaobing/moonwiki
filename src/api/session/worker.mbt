// ADR-029 opt-in native multi-process page workers.
//
// The worker entry is an internal implementation detail (`mw __worker`): it is
// launched only by the parent process with an absolute executable path and
// inherited environment variables. The job payload travels over stdin/stdout
// JSON; credentials never appear in argv, the payload, files, logs or reports.
// The parent remains the single authority for planning, DAG scheduling, budget
// reservation, event sequence allocation and publishing; a worker runs only one
// synchronous provider completion through the existing provider bridge.

///|
const WORKER_SUBCOMMAND : String = "__worker"

///|
const WORKER_PROTOCOL : String = "moonwiki-worker@1"

///|
const WORKER_AUTH : String = "moonwiki-worker-auth@1"

///|
const WORKER_AUTH_ENV : String = "MOONWIKI_WORKER_AUTH"

///|
const WORKER_PROXY_USER_ENV : String = "MOONWIKI_WORKER_PROXY_USER"

///|
const WORKER_PROXY_PASSWORD_ENV : String = "MOONWIKI_WORKER_PROXY_PASSWORD"

///|
const WORKER_BIN_ENV : String = "MOONWIKI_WORKER_BIN"

///|
const WORKER_TIMEOUT_ENV : String = "MOONWIKI_WORKER_TIMEOUT_MS"

///|
priv struct WorkerProviderConfig {
  kind : String
  model : String
  base_url : String
  proxy : String?
  ca_bundle : String?
  timeout_ms : Int32
  token_env : String?
  capabilities : @spi.ModelCapabilities
  api_version : String
  deployment : String?
  proxy_username : String?
  proxy_password : String?
  reasoning_effort : String?
}

///|
priv struct WorkerJob {
  auth : String
  config : WorkerProviderConfig
  request : @spi.ModelRequest
}

///|
/// Project trusted ProviderSettings into the credential-free worker config.
/// Proxy userinfo is split out and carried separately in memory only (passed to
/// the child via inherited environment variables, never serialized).
fn worker_config_of_settings(
  settings : ProviderSettings,
  capabilities : @spi.ModelCapabilities,
) -> WorkerProviderConfig {
  let (clean_proxy, embedded) = match settings.network.proxy {
    Some(proxy) => {
      let (clean, credentials) = split_proxy_userinfo(proxy)
      (Some(clean), credentials)
    }
    None => (None, None)
  }
  let (proxy_username, proxy_password) = match embedded {
    Some((username, password)) => (Some(username), Some(password))
    None => (settings.network.proxy_username, settings.network.proxy_password)
  }
  let timeout_ms = if settings.network.timeout_ms > 0 {
    settings.network.timeout_ms
  } else {
    @local.default_response_timeout_ms()
  }
  WorkerProviderConfig::{
    kind: settings.kind.to_string(),
    model: settings.model,
    base_url: settings.network.base_url,
    proxy: clean_proxy,
    ca_bundle: settings.network.ca_bundle,
    timeout_ms,
    token_env: settings.token_env,
    capabilities,
    api_version: settings.api_version,
    deployment: settings.deployment,
    proxy_username,
    proxy_password,
    reasoning_effort: resolve_reasoning_effort(settings),
  }
}

// ---------------------------------------------------------------------------
// JSON helpers (strict, content-free protocol errors)
// ---------------------------------------------------------------------------

///|
fn wjson_obj(fields : Array[(String, Json)]) -> Json {
  let map : Map[String, Json] = Map(fields)
  Json::object(map)
}

///|
fn wjson_number(value : Int32) -> Json {
  Json::number(value.to_double())
}

///|
fn wjson_object_map(value : Json) -> Result[Map[String, Json], String] {
  match value {
    Json::Object(map) => Ok(map)
    _ => Err("expected json object")
  }
}

///|
fn wjson_required_string(
  map : Map[String, Json],
  key : String,
) -> Result[String, String] {
  match map.get(key) {
    Some(Json::String(value)) => Ok(value)
    Some(_) => Err("field must be a string: " + key)
    None => Err("missing field: " + key)
  }
}

///|
fn wjson_optional_string(
  map : Map[String, Json],
  key : String,
) -> Result[String?, String] {
  match map.get(key) {
    None | Some(Json::Null) => Ok(None)
    Some(Json::String(value)) => Ok(Some(value))
    Some(_) => Err("field must be a string: " + key)
  }
}

///|
fn wjson_required_int(
  map : Map[String, Json],
  key : String,
) -> Result[Int32, String] {
  match map.get(key) {
    Some(Json::Number(number, ..)) =>
      if number < 0.0 || number > 2147483647.0 {
        Err("field out of range: " + key)
      } else {
        Ok(number.to_int())
      }
    Some(_) => Err("field must be a number: " + key)
    None => Err("missing field: " + key)
  }
}

///|
fn wjson_optional_int(
  map : Map[String, Json],
  key : String,
) -> Result[Int32?, String] {
  match map.get(key) {
    None | Some(Json::Null) => Ok(None)
    Some(Json::Number(number, ..)) =>
      if number < 0.0 || number > 2147483647.0 {
        Err("field out of range: " + key)
      } else {
        Ok(Some(number.to_int()))
      }
    Some(_) => Err("field must be a number: " + key)
  }
}

///|
fn wjson_optional_double(
  map : Map[String, Json],
  key : String,
) -> Result[Double?, String] {
  match map.get(key) {
    None | Some(Json::Null) => Ok(None)
    Some(Json::Number(number, ..)) => Ok(Some(number))
    Some(_) => Err("field must be a number: " + key)
  }
}

///|
fn wjson_required_bool(
  map : Map[String, Json],
  key : String,
) -> Result[Bool, String] {
  match map.get(key) {
    Some(Json::True) => Ok(true)
    Some(Json::False) => Ok(false)
    Some(_) => Err("field must be a boolean: " + key)
    None => Err("missing field: " + key)
  }
}

///|
fn wjson_optional_bool(
  map : Map[String, Json],
  key : String,
) -> Result[Bool?, String] {
  match map.get(key) {
    None | Some(Json::Null) => Ok(None)
    Some(Json::True) => Ok(Some(true))
    Some(Json::False) => Ok(Some(false))
    Some(_) => Err("field must be a boolean: " + key)
  }
}

///|
fn wjson_required_array(
  map : Map[String, Json],
  key : String,
) -> Result[Array[Json], String] {
  match map.get(key) {
    Some(Json::Array(items)) => Ok(items)
    Some(_) => Err("field must be an array: " + key)
    None => Err("missing field: " + key)
  }
}

///|
fn wjson_required_object(
  map : Map[String, Json],
  key : String,
) -> Result[Map[String, Json], String] {
  match map.get(key) {
    Some(Json::Object(inner)) => Ok(inner)
    Some(_) => Err("field must be an object: " + key)
    None => Err("missing field: " + key)
  }
}

///|
fn parse_worker_json(text : String) -> Result[Json, String] {
  let value = @json.parse(text, reject_duplicate_keys=true) catch {
    _ => return Err("invalid json")
  }
  Ok(value)
}

// ---------------------------------------------------------------------------
// Protocol encode/decode
// ---------------------------------------------------------------------------

///|
fn encode_worker_capabilities(caps : @spi.ModelCapabilities) -> Json {
  wjson_obj([
    ("max_input_tokens", wjson_number(caps.max_input_tokens)),
    ("max_output_tokens", wjson_number(caps.max_output_tokens)),
    ("context_window", wjson_number(caps.context_window)),
    ("supports_tools", Json::boolean(caps.supports_tools)),
    (
      "supports_structured_output",
      Json::boolean(caps.supports_structured_output),
    ),
  ])
}

///|
fn encode_worker_config(config : WorkerProviderConfig) -> Json {
  let fields : Array[(String, Json)] = [
    ("kind", Json::string(config.kind)),
    ("model", Json::string(config.model)),
    ("base_url", Json::string(config.base_url)),
    ("timeout_ms", wjson_number(config.timeout_ms)),
    ("capabilities", encode_worker_capabilities(config.capabilities)),
    ("api_version", Json::string(config.api_version)),
  ]
  match config.proxy {
    Some(proxy) => fields.push(("proxy", Json::string(proxy)))
    None => ()
  }
  match config.ca_bundle {
    Some(ca) => fields.push(("ca_bundle", Json::string(ca)))
    None => ()
  }
  match config.token_env {
    Some(name) => fields.push(("token_env", Json::string(name)))
    None => ()
  }
  match config.deployment {
    Some(deployment) => fields.push(("deployment", Json::string(deployment)))
    None => ()
  }
  match config.reasoning_effort {
    Some(effort) => fields.push(("reasoning_effort", Json::string(effort)))
    None => ()
  }
  wjson_obj(fields)
}

///|
fn encode_worker_message(message : @spi.Message) -> Json {
  let fields : Array[(String, Json)] = [
    ("role", Json::string(message.role().to_string())),
    ("content", Json::string(message.content())),
  ]
  match message.name() {
    Some(name) => fields.push(("name", Json::string(name)))
    None => ()
  }
  wjson_obj(fields)
}

///|
fn encode_worker_request(request : @spi.ModelRequest) -> Json {
  let fields : Array[(String, Json)] = [
    ("request_id", Json::string(request.request_id())),
    ("model", Json::string(request.model())),
  ]
  match request.revision() {
    Some(value) => fields.push(("revision", Json::string(value)))
    None => ()
  }
  match request.schema() {
    Some(value) => fields.push(("schema", Json::string(value)))
    None => ()
  }
  match request.language() {
    Some(value) => fields.push(("language", Json::string(value)))
    None => ()
  }
  match request.temperature() {
    Some(value) => fields.push(("temperature", Json::number(value)))
    None => ()
  }
  match request.max_output_tokens() {
    Some(value) => fields.push(("max_output_tokens", wjson_number(value)))
    None => ()
  }
  let messages : Array[Json] = []
  for message in request.messages() {
    messages.push(encode_worker_message(message))
  }
  fields.push(("messages", Json::array(messages)))
  wjson_obj(fields)
}

///|
fn encode_worker_job(
  auth : String,
  config : WorkerProviderConfig,
  request : @spi.ModelRequest,
) -> String {
  let job = wjson_obj([
    ("protocol", Json::string(WORKER_PROTOCOL)),
    ("auth", Json::string(auth)),
    ("config", encode_worker_config(config)),
    ("request", encode_worker_request(request)),
  ])
  job.stringify()
}

///|
fn parse_worker_role(text : String) -> Result[@spi.MessageRole, String] {
  match text {
    "system" => Ok(@spi.MessageRole::System)
    "user" => Ok(@spi.MessageRole::User)
    "assistant" => Ok(@spi.MessageRole::Assistant)
    "tool" => Ok(@spi.MessageRole::Tool)
    _ => Err("unknown message role")
  }
}

///|
fn decode_worker_capabilities(
  map : Map[String, Json],
) -> Result[@spi.ModelCapabilities, String] {
  let max_input = match wjson_required_int(map, "max_input_tokens") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let max_output = match wjson_required_int(map, "max_output_tokens") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let context = match wjson_required_int(map, "context_window") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let tools = match wjson_required_bool(map, "supports_tools") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let structured = match
    wjson_required_bool(map, "supports_structured_output") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok(@spi.ModelCapabilities::{
    max_input_tokens: max_input,
    max_output_tokens: max_output,
    context_window: context,
    supports_tools: tools,
    supports_structured_output: structured,
  })
}

///|
fn decode_worker_config(
  map : Map[String, Json],
) -> Result[WorkerProviderConfig, String] {
  let kind = match wjson_required_string(map, "kind") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let model = match wjson_required_string(map, "model") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let base_url = match wjson_required_string(map, "base_url") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let timeout_ms = match wjson_required_int(map, "timeout_ms") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  if timeout_ms <= 0 {
    return Err("invalid worker timeout")
  }
  let capabilities_map = match wjson_required_object(map, "capabilities") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let capabilities = match decode_worker_capabilities(capabilities_map) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let proxy = match wjson_optional_string(map, "proxy") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let ca_bundle = match wjson_optional_string(map, "ca_bundle") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let token_env = match wjson_optional_string(map, "token_env") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let api_version = match wjson_optional_string(map, "api_version") {
    Ok(Some(value)) => value
    Ok(None) => ""
    Err(error) => return Err(error)
  }
  let deployment = match wjson_optional_string(map, "deployment") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let reasoning_effort = match wjson_optional_string(map, "reasoning_effort") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  match reasoning_effort {
    Some(e) =>
      if !@model_openai.is_valid_reasoning_effort(e) {
        return Err("invalid reasoning_effort")
      }
    None => ()
  }
  Ok(WorkerProviderConfig::{
    kind,
    model,
    base_url,
    proxy,
    ca_bundle,
    timeout_ms,
    token_env,
    capabilities,
    api_version,
    deployment,
    proxy_username: None,
    proxy_password: None,
    reasoning_effort,
  })
}

///|
fn decode_worker_message(value : Json) -> Result[@spi.Message, String] {
  let map = match wjson_object_map(value) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let role_text = match wjson_required_string(map, "role") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let role = match parse_worker_role(role_text) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let content = match wjson_required_string(map, "content") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let name = match wjson_optional_string(map, "name") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  match @spi.Message::make(role, content, name) {
    Ok(message) => Ok(message)
    Err(_) => Err("invalid message")
  }
}

///|
fn decode_worker_request(
  map : Map[String, Json],
) -> Result[@spi.ModelRequest, String] {
  let request_id = match wjson_required_string(map, "request_id") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let model = match wjson_required_string(map, "model") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let revision = match wjson_optional_string(map, "revision") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let schema = match wjson_optional_string(map, "schema") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let language = match wjson_optional_string(map, "language") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let temperature = match wjson_optional_double(map, "temperature") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let max_output = match wjson_optional_int(map, "max_output_tokens") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let raw_messages = match wjson_required_array(map, "messages") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let messages : Array[@spi.Message] = []
  for item in raw_messages {
    let message = match decode_worker_message(item) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    messages.push(message)
  }
  match
    @spi.ModelRequest::make(
      request_id, model, revision, schema, language, temperature, max_output, messages,
    ) {
    Ok(request) => Ok(request)
    Err(_) => Err("invalid request")
  }
}

///|
fn decode_worker_job(text : String) -> Result[WorkerJob, String] {
  let parsed = match parse_worker_json(text) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let root = match wjson_object_map(parsed) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let protocol = match wjson_required_string(root, "protocol") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  if protocol != WORKER_PROTOCOL {
    return Err("protocol mismatch")
  }
  let auth = match wjson_required_string(root, "auth") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let config_map = match wjson_required_object(root, "config") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let config = match decode_worker_config(config_map) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let request_map = match wjson_required_object(root, "request") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let request = match decode_worker_request(request_map) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok(WorkerJob::{ auth, config, request, })
}

///|
fn encode_worker_usage(usage : @spi.Usage) -> Json {
  wjson_obj([
    ("input_tokens", wjson_number(usage.input_tokens())),
    ("output_tokens", wjson_number(usage.output_tokens())),
    ("total_tokens", wjson_number(usage.total_tokens())),
  ])
}

///|
fn encode_worker_response(
  result : Result[@spi.ModelResponse, @spi.SpiError],
  reasoning_tokens? : Int32,
  elapsed_ms? : Int64,
) -> String {
  let body = match result {
    Ok(response) => {
      let fields : Array[(String, Json)] = [
        ("status", Json::string("ok")),
        ("text", Json::string(response.text())),
        ("finish_reason", Json::string(response.finish_reason().to_string())),
        ("usage", encode_worker_usage(response.usage())),
        ("usage_estimated", Json::boolean(response.usage_estimated())),
      ]
      match reasoning_tokens {
        Some(rt) =>
          if rt >= 0 && rt <= response.usage().output_tokens() {
            fields.push(("reasoning_tokens", wjson_number(rt)))
          }
        None => ()
      }
      match elapsed_ms {
        Some(ms) =>
          if ms >= 0L {
            fields.push(("elapsed_ms", Json::number(ms.to_double())))
          }
        None => ()
      }
      wjson_obj(fields)
    }
    Err(err) => {
      let (kind, message) = match err {
        @spi.SpiError::Cancelled => ("cancelled", "cancelled")
        @spi.SpiError::Provider(encoded) => ("provider", encoded)
        other => ("other", other.message())
      }
      let fields : Array[(String, Json)] = [
        ("status", Json::string("error")),
        ("kind", Json::string(kind)),
        ("message", Json::string(message)),
      ]
      match elapsed_ms {
        Some(ms) =>
          if ms >= 0L {
            fields.push(("elapsed_ms", Json::number(ms.to_double())))
          }
        None => ()
      }
      wjson_obj(fields)
    }
  }
  body.stringify()
}

///|
fn parse_worker_finish_reason(
  text : String,
) -> Result[@spi.FinishReason, String] {
  match text {
    "stop" => Ok(@spi.FinishReason::Stop)
    "length" => Ok(@spi.FinishReason::Length)
    "content_filter" => Ok(@spi.FinishReason::ContentFilter)
    "tool_calls" => Ok(@spi.FinishReason::ToolCalls)
    _ =>
      if text.has_prefix("other:") {
        Ok(@spi.FinishReason::Other(text[6:].to_owned()))
      } else {
        Err("unknown finish_reason")
      }
  }
}

///|
fn decode_worker_usage(map : Map[String, Json]) -> Result[@spi.Usage, String] {
  let input_tokens = match wjson_required_int(map, "input_tokens") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let output_tokens = match wjson_required_int(map, "output_tokens") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let total_tokens = match wjson_required_int(map, "total_tokens") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  match @spi.Usage::make(input_tokens, output_tokens, total_tokens) {
    Ok(usage) => Ok(usage)
    Err(_) => Err("invalid usage")
  }
}

///|
/// Optional non-negative integer `elapsed_ms` from a worker response.
fn wjson_optional_elapsed_ms(map : Map[String, Json]) -> Result[Int64?, String] {
  match map.get("elapsed_ms") {
    None | Some(Json::Null) => Ok(None)
    Some(Json::Number(number, ..)) =>
      if number < 0.0 || number > 2147483647.0 {
        Err("field out of range: elapsed_ms")
      } else {
        Ok(Some(number.to_int64()))
      }
    Some(_) => Err("field must be a number: elapsed_ms")
  }
}

///|
/// Decode worker response plus optional `reasoning_tokens` (ADR-043 additive)
/// and `elapsed_ms` (additive; `moonwiki-worker@1` protocol tag unchanged).
fn decode_worker_response(
  text : String,
) -> Result[(Result[@spi.ModelResponse, @spi.SpiError], Int32?, Int64?), String] {
  let parsed = match parse_worker_json(text) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let root = match wjson_object_map(parsed) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let status = match wjson_required_string(root, "status") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let elapsed_ms = match wjson_optional_elapsed_ms(root) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  if status == "ok" {
    let response_text = match wjson_required_string(root, "text") {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let finish_text = match wjson_required_string(root, "finish_reason") {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let finish_reason = match parse_worker_finish_reason(finish_text) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let usage_map = match wjson_required_object(root, "usage") {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let usage = match decode_worker_usage(usage_map) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let estimated = match wjson_optional_bool(root, "usage_estimated") {
      Ok(Some(value)) => value
      Ok(None) => false
      Err(error) => return Err(error)
    }
    let reasoning = match wjson_optional_int(root, "reasoning_tokens") {
      Ok(Some(value)) =>
        if value >= 0 && value <= usage.output_tokens() {
          Some(value)
        } else {
          None
        }
      Ok(None) => None
      Err(error) => return Err(error)
    }
    Ok(
      (
        Ok(
          @spi.ModelResponse::make(
            response_text, finish_reason, usage, estimated,
          ),
        ),
        reasoning,
        elapsed_ms,
      ),
    )
  } else if status == "error" {
    let kind = match wjson_required_string(root, "kind") {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let message = match wjson_required_string(root, "message") {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    if kind == "cancelled" {
      Ok((Err(@spi.SpiError::Cancelled), None, elapsed_ms))
    } else {
      Ok((Err(@spi.SpiError::Provider(message)), None, elapsed_ms))
    }
  } else {
    Err("unknown response status")
  }
}

// ---------------------------------------------------------------------------
// Worker process entry
// ---------------------------------------------------------------------------

///|
fn build_worker_dispatcher(
  config : WorkerProviderConfig,
) -> Result[ModelDispatcher, String] {
  let kind = match ProviderKind::parse(config.kind) {
    Ok(kind) => kind
    Err(message) => return Err(message)
  }
  let mut network = NetworkSettings::make(config.base_url).with_timeout_ms(
    config.timeout_ms,
  )
  match config.proxy {
    Some(proxy) => network = network.with_proxy(proxy)
    None => ()
  }
  match config.ca_bundle {
    Some(path) => network = network.with_ca_bundle(path)
    None => ()
  }
  let proxy_username = @env.get_env_var(WORKER_PROXY_USER_ENV)
  let proxy_password = @env.get_env_var(WORKER_PROXY_PASSWORD_ENV)
  if proxy_username is Some(_) || proxy_password is Some(_) {
    network = network.with_proxy_credentials(proxy_username, proxy_password)
  }
  let mut settings = ProviderSettings::make(kind, config.model, network)
  match config.token_env {
    Some(name) => settings = settings.with_token_env(name)
    None => ()
  }
  settings = settings.with_capabilities(config.capabilities)
  settings = settings.with_azure(config.api_version, config.deployment)
  match config.reasoning_effort {
    Some(effort) => settings = settings.with_reasoning_effort(effort)
    None => ()
  }
  match ModelDispatcher::make(settings) {
    Ok(dispatcher) => Ok(dispatcher)
    Err(e) => Err(e.message())
  }
}

///|
fn write_worker_stdout(payload : String) -> Unit {
  @async.run_async_main(async fn() {
    @stdio.stdout.write(@encoding/utf8.encode(payload)) catch {
      _ => ()
    }
  })
}

///|
/// Internal `mw __worker` entry (not part of the public CLI surface). Returns
/// the process exit code: 0 for a protocol response (including provider
/// errors), 2 for a malformed/unauthorized job.
pub fn run_worker_main() -> Int32 {
  let expected_auth = match @env.get_env_var(WORKER_AUTH_ENV) {
    Some(value) => value
    None => return 2
  }
  let stdin_slot : Ref[Bytes] = Ref(@encoding/utf8.encode(""))
  @async.run_async_main(async fn() {
    stdin_slot.val = @stdio.stdin.read_all() catch {
      _ => @encoding/utf8.encode("")
    }
  })
  let job_text = @encoding/utf8.decode_lossy(stdin_slot.val)
  let job = match decode_worker_job(job_text) {
    Ok(value) => value
    Err(_) => return 2
  }
  if job.auth != expected_auth || job.auth != WORKER_AUTH {
    return 2
  }
  let response = match build_worker_dispatcher(job.config) {
    Ok(dispatcher) => {
      dispatcher.clear_reasoning_tokens()
      let started_ms = @async.now()
      let result = provider_complete(
        dispatcher,
        job.request,
        @spi.FakeCancellationToken::make(),
      )
      let ended_ms = @async.now()
      let elapsed_ms = if ended_ms >= started_ms {
        ended_ms - started_ms
      } else {
        0L
      }
      let reasoning_tokens = match result {
        Ok(_) => dispatcher.take_reasoning_tokens()
        Err(_) => None
      }
      encode_worker_response(result, reasoning_tokens?, elapsed_ms~)
    }
    Err(message) =>
      encode_worker_response(Err(@spi.SpiError::Provider(message)))
  }
  write_worker_stdout(response)
  0
}

// ---------------------------------------------------------------------------
// Parent-side worker pool assembly
// ---------------------------------------------------------------------------

///|
fn is_absolute_executable(path : String) -> Bool {
  if path.has_prefix("/") {
    return true
  }
  if path.length() >= 3 &&
    path.at(1).to_int() == 58 &&
    (path.at(2) == '/' || path.at(2) == '\\') {
    let c = path.at(0)
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
  }
  false
}

///|
fn has_path_separator(path : String) -> Bool {
  path.contains_char('/') || path.contains_char('\\')
}

///|
fn worker_executable_path() -> String {
  match @env.get_env_var(WORKER_BIN_ENV) {
    Some(value) => if value.length() > 0 { return value }
    None => ()
  }
  let args = @env.args()
  if args.length() == 0 {
    return "mw"
  }
  let argv0 = args[0]
  if is_absolute_executable(argv0) || !has_path_separator(argv0) {
    return argv0
  }
  match @env.current_dir() {
    Some(directory) => directory + "/" + argv0
    None => argv0
  }
}

///|
fn parse_positive_int32_decimal(text : String) -> Int32? {
  if text.length() == 0 || text.length() > 9 {
    return None
  }
  let mut value : Int64 = 0L
  for c in text {
    if c < '0' || c > '9' {
      return None
    }
    value = value * 10L + (c.to_int() - '0'.to_int()).to_int64()
  }
  if value <= 0L || value > 2147483647L {
    None
  } else {
    Some(value.to_int())
  }
}

///|
fn worker_supervision_timeout_ms(config : WorkerProviderConfig) -> Int32 {
  let base = config.timeout_ms + @local.default_connect_timeout_ms() + 30_000
  let clamped = if base < 60_000 {
    60_000
  } else if base > 3_600_000 {
    3_600_000
  } else {
    base
  }
  match @env.get_env_var(WORKER_TIMEOUT_ENV) {
    Some(raw) =>
      match parse_positive_int32_decimal(raw) {
        Some(value) =>
          if value < 1_000 {
            1_000
          } else if value > 3_600_000 {
            3_600_000
          } else {
            value
          }
        None => clamped
      }
    None => clamped
  }
}

///|
fn worker_process_error_to_spi(error : @local.ProcessJobError) -> @spi.SpiError {
  match error {
    @local.ProcessJobError::WorkerCancelled => @spi.SpiError::Cancelled
    @local.ProcessJobError::WorkerSpawnFailed(_) =>
      @spi.SpiError::Provider(
        @local.encode_provider_failure(
          @local.RetryClass::FatalTransport,
          0,
          0,
          "worker-spawn-failed",
        ),
      )
    @local.ProcessJobError::WorkerCrashed(code) =>
      @spi.SpiError::Provider(
        @local.encode_provider_failure(
          @local.RetryClass::FatalTransport,
          0,
          0,
          "worker-crashed code=" + code.to_string(),
        ),
      )
    @local.ProcessJobError::WorkerTimeout(ms) =>
      @spi.SpiError::Provider(
        @local.encode_provider_failure(
          @local.RetryClass::FatalTransport,
          0,
          0,
          "worker-timeout ms=" + ms.to_string(),
        ),
      )
    @local.ProcessJobError::WorkerOutputTooLarge(limit) =>
      @spi.SpiError::Provider(
        @local.encode_provider_failure(
          @local.RetryClass::FatalTransport,
          0,
          0,
          "worker-output-too-large limit=" + limit.to_string(),
        ),
      )
  }
}

///|
/// Build the parent-side opt-in worker runner for this assembled provider.
/// Each batch item is an independent native worker process; parent state is
/// never shared and credential values stay in inherited environment variables.
pub fn ModelDispatcher::page_worker(
  self : ModelDispatcher,
) -> Result[@usecases.PageWorkerRunner, SessionError] {
  let executable = worker_executable_path()
  if executable.length() == 0 {
    return Err(InvalidInput("worker executable path is empty"))
  }
  let config = self.worker_config
  match config.token_env {
    Some(name) =>
      match @env.get_env_var(name) {
        Some(_) => ()
        None =>
          return Err(
            InvalidInput(
              "environment variable " +
              name +
              " is not set (required by --token-env)",
            ),
          )
      }
    None => ()
  }
  let timeout_ms = worker_supervision_timeout_ms(config)
  let auth = WORKER_AUTH
  let batch_reasoning : Ref[Array[Int32?]] = Ref([])
  let batch_elapsed : Ref[Array[Int64?]] = Ref([])
  let runner = @usecases.PageWorkerRunner::make_with_diagnostic_slots(
    fn(
      requests : Array[@spi.ModelRequest],
      concurrency : Int32,
      is_cancelled : () -> Bool,
    ) -> Array[Result[@spi.ModelResponse, @spi.SpiError]] {
      let jobs : Array[String] = []
      for request in requests {
        jobs.push(encode_worker_job(auth, config, request))
      }
      let env : Map[String, String] = Map([(WORKER_AUTH_ENV, auth)])
      match config.proxy_username {
        Some(username) => env.set(WORKER_PROXY_USER_ENV, username)
        None => ()
      }
      match config.proxy_password {
        Some(password) => env.set(WORKER_PROXY_PASSWORD_ENV, password)
        None => ()
      }
      let results = @local.run_process_batch(
        executable,
        [WORKER_SUBCOMMAND],
        jobs,
        env,
        timeout_ms,
        concurrency,
        is_cancelled,
      )
      let out : Array[Result[@spi.ModelResponse, @spi.SpiError]] = []
      let reasons : Array[Int32?] = []
      let elapseds : Array[Int64?] = []
      let mut i = 0
      while i < requests.length() {
        if i >= results.length() {
          out.push(
            Err(
              @spi.SpiError::Provider(
                @local.encode_provider_failure(
                  @local.RetryClass::FatalTransport,
                  0,
                  0,
                  "worker-missing-result",
                ),
              ),
            ),
          )
          reasons.push(None)
          elapseds.push(None)
        } else {
          match results[i] {
            Ok(stdout) =>
              match decode_worker_response(stdout) {
                Ok((inner, rt, el)) => {
                  let ok_rt = match inner {
                    Ok(_) => rt
                    Err(_) => None
                  }
                  out.push(inner)
                  reasons.push(ok_rt)
                  elapseds.push(el)
                }
                Err(_) => {
                  out.push(
                    Err(
                      @spi.SpiError::Provider(
                        @local.encode_provider_failure(
                          @local.RetryClass::FatalTransport,
                          0,
                          0,
                          "worker-protocol-error",
                        ),
                      ),
                    ),
                  )
                  reasons.push(None)
                  elapseds.push(None)
                }
              }
            Err(error) => {
              out.push(Err(worker_process_error_to_spi(error)))
              reasons.push(None)
              elapseds.push(None)
            }
          }
        }
        i = i + 1
      }
      batch_reasoning.val = reasons
      batch_elapsed.val = elapseds
      out
    },
    batch_reasoning,
    batch_elapsed,
  )
  Ok(runner)
}
