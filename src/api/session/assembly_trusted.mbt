///|
pub(all) enum ProviderKind {
  OpenAiCompatible
  Anthropic
  Gemini
  Ollama
  Azure
}

///|
pub fn ProviderKind::parse(name : String) -> Result[ProviderKind, String] {
  if name == "openai-compatible" {
    Ok(OpenAiCompatible)
  } else if name == "anthropic" {
    Ok(Anthropic)
  } else if name == "gemini" {
    Ok(Gemini)
  } else if name == "ollama" {
    Ok(Ollama)
  } else if name == "azure" {
    Ok(Azure)
  } else {
    Err(
      "unknown provider: " +
      name +
      " (expected openai-compatible|anthropic|gemini|ollama|azure)",
    )
  }
}

///|
pub fn ProviderKind::to_string(self : ProviderKind) -> String {
  match self {
    OpenAiCompatible => "openai-compatible"
    Anthropic => "anthropic"
    Gemini => "gemini"
    Ollama => "ollama"
    Azure => "azure"
  }
}

///|
pub(all) struct NetworkSettings {
  base_url : String
  proxy : String?
  no_proxy : String?
  ca_bundle : String?
  timeout_ms : Int32
  proxy_username : String?
  proxy_password : String?
  allow_insecure_http : Bool
}

///|
pub fn NetworkSettings::make(base_url : String) -> NetworkSettings {
  NetworkSettings::{
    base_url,
    proxy: None,
    no_proxy: None,
    ca_bundle: None,
    timeout_ms: 0,
    proxy_username: None,
    proxy_password: None,
    allow_insecure_http: false,
  }
}

///|
pub fn NetworkSettings::with_proxy(
  self : NetworkSettings,
  proxy : String,
) -> NetworkSettings {
  { ..self, proxy: Some(proxy), }
}

///|
pub fn NetworkSettings::with_no_proxy(
  self : NetworkSettings,
  hosts : String,
) -> NetworkSettings {
  { ..self, no_proxy: Some(hosts), }
}

///|
pub fn NetworkSettings::with_allow_insecure_http(
  self : NetworkSettings,
) -> NetworkSettings {
  { ..self, allow_insecure_http: true, }
}

///|
pub fn NetworkSettings::with_ca_bundle(
  self : NetworkSettings,
  path : String,
) -> NetworkSettings {
  { ..self, ca_bundle: Some(path), }
}

///|
pub fn NetworkSettings::with_timeout_ms(
  self : NetworkSettings,
  timeout_ms : Int32,
) -> NetworkSettings {
  { ..self, timeout_ms, }
}

///|
pub fn NetworkSettings::with_proxy_credentials(
  self : NetworkSettings,
  username : String?,
  password : String?,
) -> NetworkSettings {
  { ..self, proxy_username: username, proxy_password: password, }
}

///|
struct ProviderSettings {
  kind : ProviderKind
  model : String
  network : NetworkSettings
  token_env : String?
  capabilities : @spi.ModelCapabilities?
  api_version : String
  deployment : String?
  reasoning_effort : String?
}

///|
pub fn ProviderSettings::make(
  kind : ProviderKind,
  model : String,
  network : NetworkSettings,
) -> ProviderSettings {
  ProviderSettings::{
    kind,
    model,
    network,
    token_env: None,
    capabilities: None,
    api_version: "",
    deployment: None,
    reasoning_effort: None,
  }
}

///|
pub fn ProviderSettings::with_reasoning_effort(
  self : ProviderSettings,
  reasoning_effort : String,
) -> ProviderSettings {
  { ..self, reasoning_effort: Some(reasoning_effort), }
}

///|
fn resolve_reasoning_effort(settings : ProviderSettings) -> String? {
  if !(settings.kind is ProviderKind::OpenAiCompatible) {
    return None
  }
  match settings.reasoning_effort {
    Some(e) => Some(e)
    None => @model.model_profile_for(settings.model).reasoning_effort()
  }
}

///|
pub fn ProviderSettings::with_token_env(
  self : ProviderSettings,
  token_env : String,
) -> ProviderSettings {
  { ..self, token_env: Some(token_env), }
}

///|
pub fn ProviderSettings::with_capabilities(
  self : ProviderSettings,
  capabilities : @spi.ModelCapabilities,
) -> ProviderSettings {
  { ..self, capabilities: Some(capabilities), }
}

///|
pub fn ProviderSettings::with_max_output_tokens(
  self : ProviderSettings,
  max_output_tokens : Int32,
) -> ProviderSettings {
  let base = match self.capabilities {
    Some(c) => c
    None => conservative_provider_capabilities()
  }
  let cap = if max_output_tokens < 0 { 0 } else { max_output_tokens }
  {
    ..self,
    capabilities: Some(@spi.ModelCapabilities::{
      max_input_tokens: base.max_input_tokens,
      max_output_tokens: cap,
      context_window: base.context_window,
      supports_tools: base.supports_tools,
      supports_structured_output: base.supports_structured_output,
    }),
  }
}

///|
pub fn ProviderSettings::with_azure(
  self : ProviderSettings,
  api_version : String,
  deployment : String?,
) -> ProviderSettings {
  { ..self, api_version, deployment, }
}

///|
priv enum ProviderImpl {
  OpenAi(@model_openai.OpenAiProvider)
  Anthropic(@model_anthropic.AnthropicProvider)
  Gemini(@model_gemini.GeminiProvider)
  Ollama(@model_ollama.OllamaProvider)
  Azure(@model_azure.AzureProvider)
}

///|
struct ModelDispatcher {
  inner : ProviderImpl
  provider_name : String
  model_name : String
  has_key : Bool
  network_description : String
  cache_endpoint : String
  api_version : String
  deployment : String
  worker_config : WorkerProviderConfig
  reasoning_effort : String?
  reasoning_slot : Array[Int32?]
}

///|
fn conservative_provider_capabilities() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 8192,
    max_output_tokens: 0,
    context_window: 8192,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
fn url_host_lower(url : String) -> String {
  let lowered = url.to_lower()
  let rest = if lowered.has_prefix("https://") {
    url[8:].to_owned()
  } else if lowered.has_prefix("http://") {
    url[7:].to_owned()
  } else {
    url
  }
  let mut end = 0
  while end < rest.length() {
    let c = rest.at(end)
    if c == '/' || c == '?' || c == '#' {
      break
    }
    end = end + 1
  }
  let mut authority = rest[:end].to_owned()
  match authority.find("@") {
    Some(pos) => authority = authority[pos + 1:].to_owned()
    None => ()
  }
  let host = if authority.has_prefix("[") {
    match authority.find("]") {
      Some(close) => authority[1:close].to_owned()
      None => authority
    }
  } else {
    match authority.find(":") {
      Some(colon) => authority[:colon].to_owned()
      None => authority
    }
  }
  host.to_lower()
}

///|
fn host_is_loopback(host : String) -> Bool {
  host == "localhost" ||
  host == "127.0.0.1" ||
  host == "::1" ||
  host.has_prefix("127.")
}

///|
fn non_loopback_plaintext_http(url : String) -> Bool {
  url.to_lower().has_prefix("http://") && !host_is_loopback(url_host_lower(url))
}

///|
fn provider_error(e : @spi.SpiError) -> SessionError {
  UseCase(@usecases.from_spi(e))
}

///|
pub fn ModelDispatcher::make(
  settings : ProviderSettings,
  on_reasoning_tokens? : (Int32) -> Unit,
) -> Result[ModelDispatcher, SessionError] {
  match settings.reasoning_effort {
    Some(e) => {
      if !(settings.kind is ProviderKind::OpenAiCompatible) {
        return Err(
          InvalidInput(
            "reasoning_effort is only supported for openai-compatible provider",
          ),
        )
      }
      if !@model_openai.is_valid_reasoning_effort(e) {
        return Err(
          InvalidInput(
            "reasoning_effort must be one of none, minimal, low, medium, high",
          ),
        )
      }
    }
    None => ()
  }
  let token = match settings.token_env {
    Some(name) =>
      match @env.get_env_var(name) {
        Some(value) => Some(value)
        None =>
          return Err(
            InvalidInput(
              "environment variable " +
              name +
              " is not set (required by --token-env)",
            ),
          )
      }
    None => None
  }
  if token is Some(_) &&
    !settings.network.allow_insecure_http &&
    non_loopback_plaintext_http(settings.network.base_url) {
    return Err(
      InvalidInput(
        "refusing to send a bearer token over plaintext HTTP to a non-loopback host; use https:// or pass --allow-insecure-http to opt in explicitly",
      ),
    )
  }
  let network = match build_network_config(settings.network) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let network_description = network.describe()
  let cache_endpoint = network.canonical_endpoint()
  let cache_api_version = settings.api_version
  let cache_deployment = match settings.deployment {
    Some(value) => value
    None => ""
  }
  let capabilities = match settings.capabilities {
    Some(c) => c
    None => conservative_provider_capabilities()
  }
  let model = settings.model
  let provider_name = settings.kind.to_string()
  let has_key = token is Some(_)
  let worker_config = worker_config_of_settings(settings, capabilities)
  let reasoning_effort = resolve_reasoning_effort(settings)
  let reasoning_slot : Array[Int32?] = [None]
  match settings.kind {
    OpenAiCompatible => {
      let mut config = match token {
        Some(key) =>
          @model_openai.OpenAiConfig::new(
            network,
            api_key=key,
            default_model=model,
            capabilities~,
          )
        None =>
          @model_openai.OpenAiConfig::new(
            network,
            default_model=model,
            capabilities~,
          )
      }
      match reasoning_effort {
        Some(effort) => config = config.with_reasoning_effort(effort)
        None => ()
      }
      config = config.with_on_reasoning_tokens(fn(rt : Int32) {
        reasoning_slot[0] = Some(rt)
        match on_reasoning_tokens {
          Some(notify) => notify(rt)
          None => ()
        }
      })
      match @model_openai.OpenAiProvider::new(config) {
        Ok(p) =>
          Ok(ModelDispatcher::{
            inner: OpenAi(p),
            provider_name,
            model_name: model,
            has_key,
            network_description,
            cache_endpoint,
            api_version: cache_api_version,
            deployment: cache_deployment,
            worker_config,
            reasoning_effort,
            reasoning_slot,
          })
        Err(e) => Err(provider_error(e))
      }
    }
    Anthropic => {
      let config = @model_anthropic.AnthropicConfig::make(
        network,
        token,
        Some(model),
        capabilities,
      )
      match @model_anthropic.AnthropicProvider::new(config) {
        Ok(p) =>
          Ok(ModelDispatcher::{
            inner: Anthropic(p),
            provider_name,
            model_name: model,
            has_key,
            network_description,
            cache_endpoint,
            api_version: cache_api_version,
            deployment: cache_deployment,
            worker_config,
            reasoning_effort,
            reasoning_slot,
          })
        Err(e) => Err(provider_error(e))
      }
    }
    Gemini => {
      let key = match token {
        Some(k) => k
        None =>
          return Err(InvalidInput("gemini provider requires --token-env <ENV>"))
      }
      let config = @model_gemini.GeminiConfig::make(
        network,
        Some(key),
        Some(model),
        capabilities,
      )
      match @model_gemini.GeminiProvider::new(config) {
        Ok(p) =>
          Ok(ModelDispatcher::{
            inner: Gemini(p),
            provider_name,
            model_name: model,
            has_key,
            network_description,
            cache_endpoint,
            api_version: cache_api_version,
            deployment: cache_deployment,
            worker_config,
            reasoning_effort,
            reasoning_slot,
          })
        Err(e) => Err(provider_error(e))
      }
    }
    Ollama => {
      let config = @model_ollama.OllamaConfig::new(network, capabilities).with_default_model(
        model,
      )
      let config = match token {
        Some(t) => config.with_bearer_token(t)
        None => config
      }
      match @model_ollama.OllamaProvider::new(config) {
        Ok(p) =>
          Ok(ModelDispatcher::{
            inner: Ollama(p),
            provider_name,
            model_name: model,
            has_key,
            network_description,
            cache_endpoint,
            api_version: cache_api_version,
            deployment: cache_deployment,
            worker_config,
            reasoning_effort,
            reasoning_slot,
          })
        Err(e) => Err(provider_error(e))
      }
    }
    Azure => {
      let key = match token {
        Some(k) => k
        None =>
          return Err(InvalidInput("azure provider requires --token-env <ENV>"))
      }
      let config = @model_azure.AzureConfig::make(
        network,
        Some(key),
        settings.deployment,
        settings.api_version,
        Some(model),
        capabilities,
      )
      match @model_azure.AzureProvider::new(config) {
        Ok(p) =>
          Ok(ModelDispatcher::{
            inner: Azure(p),
            provider_name,
            model_name: model,
            has_key,
            network_description,
            cache_endpoint,
            api_version: cache_api_version,
            deployment: cache_deployment,
            worker_config,
            reasoning_effort,
            reasoning_slot,
          })
        Err(e) => Err(provider_error(e))
      }
    }
  }
}

///|
pub fn ModelDispatcher::take_reasoning_tokens(self : ModelDispatcher) -> Int32? {
  let out = self.reasoning_slot[0]
  self.reasoning_slot[0] = None
  out
}

///|
pub fn ModelDispatcher::clear_reasoning_tokens(self : ModelDispatcher) -> Unit {
  self.reasoning_slot[0] = None
}

///|
pub fn ModelDispatcher::provider_name(self : ModelDispatcher) -> String {
  self.provider_name
}

///|
pub fn ModelDispatcher::model(self : ModelDispatcher) -> String {
  self.model_name
}

///|
pub fn ModelDispatcher::has_api_key(self : ModelDispatcher) -> Bool {
  self.has_key
}

///|
pub fn ModelDispatcher::cache_identity(
  self : ModelDispatcher,
) -> ModelCacheIdentity {
  ModelCacheIdentity::{
    provider: self.provider_name,
    endpoint: self.cache_endpoint,
    api_version: self.api_version,
    deployment: self.deployment,
    reasoning_effort: self.reasoning_effort,
  }
}

///|
pub fn ModelDispatcher::describe(self : ModelDispatcher) -> String {
  self.provider_name +
  "(model=" +
  self.model_name +
  ", " +
  self.network_description +
  ")"
}

///|
pub fn ModelDispatcher::capabilities(
  self : ModelDispatcher,
) -> @spi.ModelCapabilities {
  match self.inner {
    OpenAi(p) => provider_capabilities(p)
    Anthropic(p) => provider_capabilities(p)
    Gemini(p) => provider_capabilities(p)
    Ollama(p) => provider_capabilities(p)
    Azure(p) => provider_capabilities(p)
  }
}

///|
fn[M : @spi.ModelProvider] provider_capabilities(
  provider : M,
) -> @spi.ModelCapabilities {
  provider.capabilities()
}

///|
fn[T : @spi.CancellationToken, M : @spi.ModelProvider] provider_complete(
  provider : M,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  provider.complete(request, cancel)
}

///|
pub impl @spi.ModelProvider for ModelDispatcher with fn capabilities(
  self : ModelDispatcher,
) -> @spi.ModelCapabilities {
  ModelDispatcher::capabilities(self)
}

///|
pub impl @spi.ModelProvider for ModelDispatcher with fn[
  T : @spi.CancellationToken,
] complete(self : ModelDispatcher, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  match self.inner {
    OpenAi(p) => provider_complete(p, request, cancel)
    Anthropic(p) => provider_complete(p, request, cancel)
    Gemini(p) => provider_complete(p, request, cancel)
    Ollama(p) => provider_complete(p, request, cancel)
    Azure(p) => provider_complete(p, request, cancel)
  }
}

///|
fn split_proxy_userinfo(proxy : String) -> (String, (String, String)?) {
  let n = proxy.length()
  let mut scheme_end = 0
  let mut i = 0
  while i + 2 < n {
    if proxy.at(i) == ':' && proxy.at(i + 1) == '/' && proxy.at(i + 2) == '/' {
      scheme_end = i + 3
      break
    }
    i = i + 1
  }
  let mut at = -1
  let mut j = scheme_end
  while j < n {
    let c = proxy.at(j)
    if c == '/' || c == '?' || c == '#' {
      break
    }
    if c == '@' {
      at = j
    }
    j = j + 1
  }
  if at < 0 {
    return (proxy, None)
  }
  let userinfo = proxy[scheme_end:at].to_owned()
  let host = proxy[at + 1:].to_owned()
  let clean = if scheme_end == 0 {
    host
  } else {
    proxy[:scheme_end].to_owned() + host
  }
  let colon = match userinfo.find(":") {
    Some(pos) => pos
    None => -1
  }
  if colon < 0 {
    (clean, Some((userinfo, "")))
  } else {
    (
      clean,
      Some((userinfo[:colon].to_owned(), userinfo[colon + 1:].to_owned())),
    )
  }
}

///|
fn build_network_config(
  settings : NetworkSettings,
) -> Result[@local.NetworkConfig, SessionError] {
  let mut config = match @local.NetworkConfig::new(settings.base_url) {
    Ok(c) => c
    Err(e) => return Err(InvalidInput(e.message()))
  }
  match settings.proxy {
    Some(proxy) => {
      let (clean_url, credentials) = split_proxy_userinfo(proxy)
      config = match @local.NetworkConfig::with_proxy(config, clean_url) {
        Ok(c) => c
        Err(e) => return Err(InvalidInput(e.message()))
      }
      match credentials {
        Some((username, password)) => {
          config = config.with_proxy_username(username)
          config = config.with_proxy_password(password)
        }
        None =>
          match (settings.proxy_username, settings.proxy_password) {
            (Some(username), password_opt) => {
              config = config.with_proxy_username(username)
              match password_opt {
                Some(password) => config = config.with_proxy_password(password)
                None => ()
              }
            }
            (None, _) => ()
          }
      }
    }
    None => ()
  }
  match settings.no_proxy {
    Some(hosts) =>
      config = match @local.NetworkConfig::with_no_proxy(config, hosts) {
        Ok(c) => c
        Err(e) => return Err(InvalidInput(e.message()))
      }
    None => ()
  }
  match settings.ca_bundle {
    Some(path) =>
      config = match @local.NetworkConfig::with_ca_bundle(config, path) {
        Ok(c) => c
        Err(e) => return Err(InvalidInput(e.message()))
      }
    None => ()
  }
  if settings.timeout_ms > 0 {
    config = match
      @local.NetworkConfig::with_timeout_ms(config, settings.timeout_ms) {
      Ok(c) => c
      Err(e) => return Err(InvalidInput(e.message()))
    }
  }
  Ok(config)
}

///|
pub(all) struct RemoteSettings {
  proxy : String?
  no_proxy : String?
  ca_bundle : String?
  token_env : String?
  username : String?
  command_timeout_ms : Int32
}

///|
pub fn RemoteSettings::none() -> RemoteSettings {
  RemoteSettings::{
    proxy: None,
    no_proxy: None,
    ca_bundle: None,
    token_env: None,
    username: None,
    command_timeout_ms: 0,
  }
}

///|
pub fn RemoteSettings::with_proxy(
  self : RemoteSettings,
  proxy : String,
) -> RemoteSettings {
  { ..self, proxy: Some(proxy), }
}

///|
pub fn RemoteSettings::with_no_proxy(
  self : RemoteSettings,
  hosts : String,
) -> RemoteSettings {
  { ..self, no_proxy: Some(hosts), }
}

///|
pub fn RemoteSettings::with_ca_bundle(
  self : RemoteSettings,
  path : String,
) -> RemoteSettings {
  { ..self, ca_bundle: Some(path), }
}

///|
pub fn RemoteSettings::with_token_env(
  self : RemoteSettings,
  token_env : String,
) -> RemoteSettings {
  { ..self, token_env: Some(token_env), }
}

///|
pub fn RemoteSettings::with_username(
  self : RemoteSettings,
  username : String,
) -> RemoteSettings {
  { ..self, username: Some(username), }
}

///|
pub fn validate_remote_username(
  username : String,
) -> Result[Unit, SessionError] {
  match @git.validate_remote_username(username) {
    Ok(_) => Ok(())
    Err(e) => Err(provider_error(e))
  }
}

///|
pub fn make_git_access(
  source : @spi.Source,
  remote : RemoteSettings,
) -> Result[@git.GitCliAccess, SessionError] {
  if source.is_local() {
    return Ok(@git.GitCliAccess::system())
  }
  match remote.username {
    Some(username) =>
      match @git.validate_remote_username(username) {
        Ok(_) => ()
        Err(e) => return Err(provider_error(e))
      }
    None => ()
  }
  let mut config = @git.RemoteGitConfig::make()
  match remote.proxy {
    Some(proxy) => {
      let (clean_url, credentials) = split_proxy_userinfo(proxy)
      config = match config.with_proxy(clean_url) {
        Ok(c) => c
        Err(e) => return Err(provider_error(e))
      }
      match credentials {
        Some((username, password)) =>
          config = match config.with_proxy_credentials(username, password) {
            Ok(c) => c
            Err(e) => return Err(provider_error(e))
          }
        None => ()
      }
    }
    None => ()
  }
  match remote.no_proxy {
    Some(hosts) =>
      config = match config.with_no_proxy(hosts) {
        Ok(c) => c
        Err(e) => return Err(provider_error(e))
      }
    None => ()
  }
  match remote.ca_bundle {
    Some(path) =>
      config = match config.with_ca_bundle(path) {
        Ok(c) => c
        Err(e) => return Err(provider_error(e))
      }
    None => ()
  }
  if remote.command_timeout_ms > 0 {
    config = match config.with_command_timeout_ms(remote.command_timeout_ms) {
      Ok(c) => c
      Err(e) => return Err(provider_error(e))
    }
  }
  match remote.token_env {
    Some(name) =>
      match @env.get_env_var(name) {
        Some(secret) => {
          let username = match remote.username {
            Some(u) => u
            None => "x-access-token"
          }
          let credential = match @git.RemoteCredential::make(username, secret) {
            Ok(c) => c
            Err(e) => return Err(provider_error(e))
          }
          config = config.with_credential(credential)
        }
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
  Ok(@git.GitCliAccess::system_remote(config))
}

///|
pub fn make_offline_model() -> @spi.RecordingModelProvider {
  @spi.RecordingModelProvider::make(default_model_caps(), [])
}

///|
pub fn make_offline_embedding() -> @spi.RecordingEmbeddingProvider {
  @spi.RecordingEmbeddingProvider::make(default_emb_caps(), [])
}

///|
pub fn[G, M, E] inject_real_sleeper(
  session : Session[G, M, E],
) -> Session[G, M, E] {
  session.with_sleeper(fn(delay_ms : Int64) {
    @local.sleep_blocking(delay_ms.to_int())
  })
}

///|
pub fn[G, M, E] Session::with_git_cli_snapshot_metadata(
  self : Session[G, M, E],
  git : @git.GitCliAccess,
) -> Session[G, M, E] {
  self.snapshot_commit_resolver[0] = fn(handle : @spi.SnapshotHandle) {
    match git.snapshot_of(handle) {
      Ok(snapshot) => snapshot.commit()
      Err(_) => None
    }
  }
  self
}
