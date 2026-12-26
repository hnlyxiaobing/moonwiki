///|
const GEMINI_MODELS_PATH : String = "/v1beta/models/"

///|
const GEMINI_GENERATE_SUFFIX : String = ":generateContent"

///|
const MAX_MODEL_NAME_LENGTH : Int32 = 200

///|
struct GeminiConfig {
  network : @local.NetworkConfig
  api_key : String?
  default_model : String?
  capabilities : @spi.ModelCapabilities
}

///|
pub fn GeminiConfig::make(
  network : @local.NetworkConfig,
  api_key : String?,
  default_model : String?,
  capabilities : @spi.ModelCapabilities,
) -> GeminiConfig {
  GeminiConfig::{ network, api_key, default_model, capabilities, }
}

///|
struct GeminiProvider {
  config : GeminiConfig
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
pub fn GeminiProvider::new(
  config : GeminiConfig,
) -> Result[GeminiProvider, @spi.SpiError] {
  GeminiProvider::new_with_transport(config, fn(
    network : @local.NetworkConfig,
    request : @local.HttpRequest,
    is_cancelled : (() -> Bool)?,
  ) {
    @local.send_http(network, request, is_cancelled)
  })
}

///|
fn GeminiProvider::new_with_transport(
  config : GeminiConfig,
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ],
) -> Result[GeminiProvider, @spi.SpiError] {
  match validate_config(config) {
    Ok(_) => Ok(GeminiProvider::{ config, transport, })
    Err(error) => Err(error)
  }
}

///|
fn validate_config(config : GeminiConfig) -> Result[Unit, @spi.SpiError] {
  match config.api_key {
    Some(key) =>
      if !is_usable_api_key(key) {
        return Err(
          @spi.InvalidArgument(
            "gemini api_key must be a non-empty in-memory value without whitespace or control characters",
          ),
        )
      }
    None => return Err(@spi.InvalidArgument("gemini api_key is required"))
  }
  match config.default_model {
    Some(model) =>
      match normalize_model_name(model) {
        Ok(_) => ()
        Err(reason) =>
          return Err(@spi.InvalidArgument("gemini default_model " + reason))
      }
    None => ()
  }
  Ok(())
}

///|
fn is_usable_api_key(key : String) -> Bool {
  if key.length() == 0 {
    return false
  }
  for c in key {
    let code = c.to_int()
    if code <= 0x20 || code == 0x7f {
      return false
    }
  }
  true
}

///|
pub fn GeminiProvider::capabilities(
  self : GeminiProvider,
) -> @spi.ModelCapabilities {
  self.config.capabilities
}

///|
pub impl @spi.ModelProvider for GeminiProvider with fn capabilities(
  self : GeminiProvider,
) -> @spi.ModelCapabilities {
  GeminiProvider::capabilities(self)
}

///|
pub fn[T : @spi.CancellationToken] GeminiProvider::complete(
  self : GeminiProvider,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let model = match resolve_model_name(self.config, request.model()) {
    Ok(model) => model
    Err(error) => return Err(error)
  }
  let body = match build_request_body(request) {
    Ok(body) => body
    Err(error) => return Err(error)
  }
  let key = match self.config.api_key {
    Some(key) => key
    None => return Err(@spi.InvalidArgument("gemini api_key is required"))
  }
  let url = generate_content_url(self.config.network.base_url(), model)
  let headers : Array[(String, String)] = [
    ("content-type", "application/json"),
    ("x-goog-api-key", key),
  ]
  let http_request = match
    @local.HttpRequest::make(@local.Post, url, headers~, body~) {
    Ok(http_request) => http_request
    Err(error) => return Err(@spi.Provider(error.provider_message()))
  }
  let response = match
    (self.transport)(
      self.config.network,
      http_request,
      Some(fn() -> Bool { cancel.is_cancelled() }),
    ) {
    Ok(response) => response
    Err(@local.Cancelled) => return Err(@spi.Cancelled)
    Err(error) => return Err(@spi.Provider(error.provider_message()))
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  if !response.is_success() {
    return Err(provider_failure(response))
  }
  parse_success_response(response)
}

///|
pub impl @spi.ModelProvider for GeminiProvider with fn[
  T : @spi.CancellationToken,
] complete(self : GeminiProvider, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  GeminiProvider::complete(self, request, cancel)
}

///|
fn resolve_model_name(
  config : GeminiConfig,
  requested : String,
) -> Result[String, @spi.SpiError] {
  let raw = if requested.length() > 0 {
    requested
  } else {
    match config.default_model {
      Some(model) => model
      None =>
        return Err(
          @spi.InvalidArgument(
            "gemini model name is empty and no default_model is configured",
          ),
        )
    }
  }
  match normalize_model_name(raw) {
    Ok(model) => Ok(model)
    Err(_) =>
      Err(
        @spi.InvalidArgument(
          "gemini model name is not a single safe URL path segment",
        ),
      )
  }
}

///|
fn normalize_model_name(raw : String) -> Result[String, String] {
  let trimmed = raw.trim().to_owned()
  if trimmed.length() == 0 {
    return Err("is empty")
  }
  let stripped = if trimmed.has_prefix("models/") {
    trimmed[7:].to_owned()
  } else {
    trimmed
  }
  if stripped.length() == 0 {
    return Err("is empty after removing the 'models/' prefix")
  }
  if stripped.length() > MAX_MODEL_NAME_LENGTH {
    return Err("is too long")
  }
  if stripped.contains("..") {
    return Err("must not contain '..'")
  }
  for c in stripped {
    let code = c.to_int()
    let is_alphanumeric = (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122)
    if !is_alphanumeric && c != '-' && c != '_' && c != '.' {
      return Err(
        "contains a character that is not allowed in a URL path segment",
      )
    }
  }
  Ok(stripped)
}

///|
fn generate_content_url(base_url : String, model : String) -> String {
  let mut root = base_url
  while root.length() > 0 && root.has_suffix("/") {
    root = root[:root.length() - 1].to_owned()
  }
  root + GEMINI_MODELS_PATH + model + GEMINI_GENERATE_SUFFIX
}

///|
fn build_request_body(
  request : @spi.ModelRequest,
) -> Result[String, @spi.SpiError] {
  let contents : Array[@json.Json] = []
  let system_texts : Array[String] = []
  for message in request.messages() {
    match message.role() {
      @spi.System => system_texts.push(message.content())
      @spi.User => contents.push(gemini_content("user", message.content()))
      @spi.Assistant =>
        contents.push(gemini_content("model", message.content()))
      @spi.Tool =>
        return Err(
          @spi.InvalidArgument("gemini adapter does not support tool messages"),
        )
    }
  }
  if contents.length() == 0 {
    return Err(
      @spi.InvalidArgument(
        "gemini adapter requires at least one user or assistant message",
      ),
    )
  }
  let body : Map[String, @json.Json] = Map([])
  body["contents"] = @json.Json::array(contents)
  if system_texts.length() > 0 {
    let instruction : Map[String, @json.Json] = Map([])
    instruction["parts"] = @json.Json::array([
      gemini_part(join_texts(system_texts, "\n\n")),
    ])
    body["systemInstruction"] = @json.Json::object(instruction)
  }
  let generation : Map[String, @json.Json] = Map([])
  match request.temperature() {
    Some(temperature) =>
      generation["temperature"] = @json.Json::number(temperature)
    None => ()
  }
  match request.max_output_tokens() {
    Some(max_tokens) =>
      generation["maxOutputTokens"] = @json.Json::number(max_tokens.to_double())
    None => ()
  }
  if request.schema() is Some(_) {
    generation["responseMimeType"] = @json.Json::string("application/json")
  }
  if generation.length() > 0 {
    body["generationConfig"] = @json.Json::object(generation)
  }
  Ok(@json.Json::object(body).stringify())
}

///|
fn gemini_content(role : String, text : String) -> @json.Json {
  let content : Map[String, @json.Json] = Map([])
  content["role"] = @json.Json::string(role)
  content["parts"] = @json.Json::array([gemini_part(text)])
  @json.Json::object(content)
}

///|
fn gemini_part(text : String) -> @json.Json {
  let part : Map[String, @json.Json] = Map([])
  part["text"] = @json.Json::string(text)
  @json.Json::object(part)
}

///|
fn join_texts(texts : Array[String], separator : String) -> String {
  let builder = StringBuilder()
  for index, text in texts {
    if index > 0 {
      builder.write_string(separator)
    }
    builder.write_string(text)
  }
  builder.to_string()
}
