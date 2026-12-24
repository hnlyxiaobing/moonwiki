// Trusted assembly factories (additive to api:session@v2, task-10).
//
// This file is the credential / network boundary of the product (architecture
// §9.1 / §9.2). It is the ONLY place where:
//   * an environment variable is read for a credential (`--token-env`);
//   * a provider API key enters memory;
//   * `platform:local` `NetworkConfig` and `platform:git` `RemoteGitConfig` are
//     constructed from trusted CLI/user values.
//
// Design constraints honoured here:
//   * No new replaceable "Port" surface: the five concrete `platform:model_*`
//     adapters are dispatched by a package-private enum, and callers only see
//     the concrete `ModelDispatcher` type plus factory functions.
//   * Nothing here hardcodes a model name or a price. Capabilities are supplied
//     by the caller (`--provider`-independent trusted config) and fall back to
//     a conservative, model-name-independent default.
//   * `api:spi` and the existing `Session::open` / `open_default` / facade
//     signatures are untouched; this file only adds new public functions/types.
//   * Credentials never enter a URL, argv, log line, cache key or report: the
//     env value is read into a local string, handed to the adapter's in-memory
//     configuration, and is not reachable through any public accessor. Proxy
//     userinfo embedded in `--proxy` is split into memory-only credentials so
//     the proxy URL itself stays credential-free.

// ---------------------------------------------------------------------------
// Provider / network value types
// ---------------------------------------------------------------------------

///|
/// The five model provider families supported by v0.1 (product-spec §10.1).
pub(all) enum ProviderKind {
  /// OpenAI-compatible chat completions (OpenAI, DeepSeek, Qwen, gateways...).
  OpenAiCompatible
  /// Anthropic native Messages API.
  Anthropic
  /// Google Gemini native `generateContent`.
  Gemini
  /// Local / self-hosted Ollama.
  Ollama
  /// Azure OpenAI deployment.
  Azure
}

///|
/// Parse the `--provider` spelling. An unknown name is a configuration error
/// (cli maps it to exit code 2); no provider is guessed.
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
/// The canonical `--provider` spelling.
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
/// Trusted transport values for one provider (product-spec §6.2/§6.5).
///
/// The repository-level `.moonwiki.toml` must never supply these; they arrive
/// from user-level trusted configuration or explicit CLI flags, and are passed
/// to `platform:local` which validates them (absolute http(s) base URL, proxy
/// without embedded userinfo, CA bundle path, timeout range).
pub(all) struct NetworkSettings {
  /// Absolute `http(s)` base URL of the provider endpoint.
  base_url : String
  /// Optional HTTP(S) proxy URL (may carry userinfo, which is split into
  /// memory-only credentials before the URL is stored).
  proxy : String?
  /// Optional `NO_PROXY`-style bypass list.
  no_proxy : String?
  /// Optional trust bundle (PEM path).
  ca_bundle : String?
  /// Request timeout in ms; `0` means "platform default" (300 000 ms).
  timeout_ms : Int32
  /// Memory-only proxy credentials (used by the worker assembly when the
  /// parent passes proxy userinfo through inherited environment variables).
  proxy_username : String?
  proxy_password : String?
}

///|
/// Build trusted network settings with deterministic defaults (no proxy, no
/// custom CA, platform default timeout).
pub fn NetworkSettings::make(base_url : String) -> NetworkSettings {
  NetworkSettings::{
    base_url,
    proxy: None,
    no_proxy: None,
    ca_bundle: None,
    timeout_ms: 0,
    proxy_username: None,
    proxy_password: None,
  }
}

///|
/// Attach a proxy URL (userinfo is split into memory-only credentials by the
/// assembly factory; it never stays in the stored URL).
pub fn NetworkSettings::with_proxy(
  self : NetworkSettings,
  proxy : String,
) -> NetworkSettings {
  { ..self, proxy: Some(proxy), }
}

///|
/// Attach a `NO_PROXY` bypass list.
pub fn NetworkSettings::with_no_proxy(
  self : NetworkSettings,
  hosts : String,
) -> NetworkSettings {
  { ..self, no_proxy: Some(hosts), }
}

///|
/// Attach a custom CA bundle path.
pub fn NetworkSettings::with_ca_bundle(
  self : NetworkSettings,
  path : String,
) -> NetworkSettings {
  { ..self, ca_bundle: Some(path), }
}

///|
/// Override the request timeout (`0` = platform default).
pub fn NetworkSettings::with_timeout_ms(
  self : NetworkSettings,
  timeout_ms : Int32,
) -> NetworkSettings {
  { ..self, timeout_ms, }
}

///|
/// Attach in-memory proxy credentials without embedding them in the proxy URL
/// (used by the isolated worker assembly; never serialized to disk).
pub fn NetworkSettings::with_proxy_credentials(
  self : NetworkSettings,
  username : String?,
  password : String?,
) -> NetworkSettings {
  { ..self, proxy_username: username, proxy_password: password, }
}

///|
/// Trusted, in-memory provider configuration.
///
/// Every field is trusted assembly input: `model` comes from `--model`/user
/// config, `token_env` names (never contains) the credential environment
/// variable, and `capabilities` is the declared capability profile. There is no
/// public accessor for the resolved credential.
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
/// Build provider settings for a provider family, model id and transport.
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
/// Set explicit `reasoning_effort` (OpenAI-compatible only; validated in
/// `ModelDispatcher::make` and `OpenAiProvider::new`). Precedence over the
/// calibrated `model_profile_for` default (`ADR-043`).
pub fn ProviderSettings::with_reasoning_effort(
  self : ProviderSettings,
  reasoning_effort : String,
) -> ProviderSettings {
  { ..self, reasoning_effort: Some(reasoning_effort), }
}

///|
/// Effective OpenAI-compatible `reasoning_effort`: explicit settings value
/// first, then calibrated model profile default, else `None`. Non-OpenAI
/// provider families never receive OpenAI wire reasoning keys.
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
/// Read the credential from the named environment variable at assembly time
/// (the only environment read in the product; never from repo config).
pub fn ProviderSettings::with_token_env(
  self : ProviderSettings,
  token_env : String,
) -> ProviderSettings {
  { ..self, token_env: Some(token_env), }
}

///|
/// Supply the declared capability profile. Falling back to the conservative
/// assembly default keeps the product free of model-name / price tables.
pub fn ProviderSettings::with_capabilities(
  self : ProviderSettings,
  capabilities : @spi.ModelCapabilities,
) -> ProviderSettings {
  { ..self, capabilities: Some(capabilities), }
}

///|
/// Declare the provider's real output-token limit (ADR-022, trusted user config
/// `model.max_output_tokens`). This is a capability declaration, not a per-run
/// request override; other limits keep the conservative defaults.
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
/// Azure-only trusted values (`api-version` and optional explicit deployment).
pub fn ProviderSettings::with_azure(
  self : ProviderSettings,
  api_version : String,
  deployment : String?,
) -> ProviderSettings {
  { ..self, api_version, deployment, }
}

// ---------------------------------------------------------------------------
// Private provider dispatcher (concrete type, not a new Port)
// ---------------------------------------------------------------------------

///|
/// Package-private dispatch over the five concrete adapters. A private enum
/// keeps the concrete provider types out of the public contract while still
/// giving the public `ModelDispatcher` a concrete, non-port surface.
priv enum ProviderImpl {
  OpenAi(@model_openai.OpenAiProvider)
  Anthropic(@model_anthropic.AnthropicProvider)
  Gemini(@model_gemini.GeminiProvider)
  Ollama(@model_ollama.OllamaProvider)
  Azure(@model_azure.AzureProvider)
}

///|
/// The assembled model provider: a concrete `@spi.ModelProvider` built from
/// trusted configuration. This is deliberately NOT a replaceable port — the
/// library caller who needs custom providers still uses `Session::open`.
struct ModelDispatcher {
  inner : ProviderImpl
  provider_name : String
  model_name : String
  has_key : Bool
  network_description : String
  // Complete cache endpoint identity (normalized scheme/host/port/base path,
  // credential-free) plus provider-specific parameters (architecture §7.3).
  cache_endpoint : String
  api_version : String
  deployment : String
  // Trusted, credential-free copy used to launch opt-in page workers (ADR-029).
  worker_config : WorkerProviderConfig
  // Effective OpenAI-compatible reasoning_effort (cache identity; ADR-043).
  reasoning_effort : String?
  // Per-dispatcher non-SPI diagnostic slot for the last successful sync call.
  reasoning_slot : Array[Int32?]
}

///|
/// Conservative, model-name-independent capability default used when the
/// caller declares none. It promises no tools, no structured output and a
/// modest context window; `max_output_tokens = 0` means "unknown" (ADR-022),
/// never a hard 2048-token model limit. It is not derived from a model name
/// and contains no pricing data (a real deployment declares its real output
/// limit through `ProviderSettings::with_max_output_tokens` / `with_capabilities`).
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
/// Map an adapter construction error into the session boundary error. The
/// adapter messages are already redacted (they never echo a credential).
fn provider_error(e : @spi.SpiError) -> SessionError {
  UseCase(@usecases.from_spi(e))
}

///|
/// Build the concrete model provider from trusted settings.
///
/// The credential is resolved here, at the assembly boundary, from the named
/// environment variable. A missing variable for an explicitly requested
/// `--token-env` is a configuration error (exit 2), never a silent fallback.
/// Adapter construction performs no network I/O.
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
/// Consume the reasoning_tokens diagnostic of the most recent synchronous
/// `complete` call (clears on read; `None` after a cache hit or an attempt that
/// did not report reasoning details).
pub fn ModelDispatcher::take_reasoning_tokens(self : ModelDispatcher) -> Int32? {
  let out = self.reasoning_slot[0]
  self.reasoning_slot[0] = None
  out
}

///|
/// Clear the pending per-dispatcher reasoning_tokens slot before a model call.
pub fn ModelDispatcher::clear_reasoning_tokens(self : ModelDispatcher) -> Unit {
  self.reasoning_slot[0] = None
}

///|
/// The provider family name (log-safe, no credential).
pub fn ModelDispatcher::provider_name(self : ModelDispatcher) -> String {
  self.provider_name
}

///|
/// The configured model id (not a credential).
pub fn ModelDispatcher::model(self : ModelDispatcher) -> String {
  self.model_name
}

///|
/// Whether an in-memory credential is configured. The value itself has no
/// public accessor.
pub fn ModelDispatcher::has_api_key(self : ModelDispatcher) -> Bool {
  self.has_key
}

///|
/// The complete cache identity for this assembled provider (architecture
/// §7.3). The endpoint is canonical and credential-free; provider-specific
/// Azure parameters are carried alongside the endpoint.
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
/// A one-line, log-safe description: provider, model and the already-redacted
/// network description. It never contains a credential or a proxy password.
pub fn ModelDispatcher::describe(self : ModelDispatcher) -> String {
  self.provider_name +
  "(model=" +
  self.model_name +
  ", " +
  self.network_description +
  ")"
}

///|
/// The declared capabilities of the configured model.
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
/// Call `ModelProvider::capabilities` through the trait bound. Some adapters
/// (Anthropic) export only the trait impl, so the dispatch goes through the
/// generic bound instead of an inherent method.
fn[M : @spi.ModelProvider] provider_capabilities(
  provider : M,
) -> @spi.ModelCapabilities {
  provider.capabilities()
}

///|
/// Call `ModelProvider::complete` through the trait bound (same reason as
/// `provider_capabilities`).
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

// ---------------------------------------------------------------------------
// Network / proxy assembly
// ---------------------------------------------------------------------------

///|
/// Split a proxy URL that embeds userinfo into a credential-free URL plus the
/// memory-only username/password pair.
///
/// The proxy value the user typed is never stored or logged verbatim: only the
/// clean URL reaches `NetworkConfig::describe`, while the credential pair goes
/// to the in-memory proxy-auth fields. A proxy value without userinfo is
/// returned unchanged with no credentials.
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
/// Build a validated `platform:local` network config from trusted settings.
///
/// Every rejection is a configuration error that maps to exit code 2; the
/// message never echoes a credential (proxy userinfo is removed before any
/// value reaches this function's platform calls).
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

// ---------------------------------------------------------------------------
// Git access assembly (local vs system-remote)
// ---------------------------------------------------------------------------

///|
/// Trusted values for a remote git transport (task-8 wiring point).
///
/// The values come from user-level trusted configuration / CLI flags; the repo
/// `.moonwiki.toml` may not supply proxy, CA or credentials.
pub(all) struct RemoteSettings {
  /// Optional proxy URL (userinfo is split into memory-only credentials).
  proxy : String?
  /// Optional `NO_PROXY` bypass list.
  no_proxy : String?
  /// Optional custom CA bundle path.
  ca_bundle : String?
  /// Optional credential env variable name (read only at assembly time).
  token_env : String?
  /// Optional git username paired with the credential (default `x-access-token`).
  username : String?
  /// Per-command wall-clock cap in ms; `0` means the platform default.
  command_timeout_ms : Int32
}

///|
/// Deterministic remote defaults: no proxy / CA / credential, platform timeout.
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
/// Attach a proxy URL (userinfo is split into memory-only credentials).
pub fn RemoteSettings::with_proxy(
  self : RemoteSettings,
  proxy : String,
) -> RemoteSettings {
  { ..self, proxy: Some(proxy), }
}

///|
/// Attach a `NO_PROXY` bypass list.
pub fn RemoteSettings::with_no_proxy(
  self : RemoteSettings,
  hosts : String,
) -> RemoteSettings {
  { ..self, no_proxy: Some(hosts), }
}

///|
/// Attach a custom CA bundle path.
pub fn RemoteSettings::with_ca_bundle(
  self : RemoteSettings,
  path : String,
) -> RemoteSettings {
  { ..self, ca_bundle: Some(path), }
}

///|
/// Read the git credential from the named environment variable at assembly time.
pub fn RemoteSettings::with_token_env(
  self : RemoteSettings,
  token_env : String,
) -> RemoteSettings {
  { ..self, token_env: Some(token_env), }
}

///|
/// Pair the credential with an explicit git username.
pub fn RemoteSettings::with_username(
  self : RemoteSettings,
  username : String,
) -> RemoteSettings {
  { ..self, username: Some(username), }
}

///|
/// Select the `GitAccess` implementation at the assembly boundary.
///
/// A local source keeps the offline `GitCliAccess::system()` construction
/// (task-8 left this branch untouched); a remote source is wired through
/// `GitCliAccess::system_remote(RemoteGitConfig)` with the trusted proxy / CA /
/// timeout / credential values. Construction performs no network I/O — the
/// clone happens on `prepare`.
pub fn make_git_access(
  source : @spi.Source,
  remote : RemoteSettings,
) -> Result[@git.GitCliAccess, SessionError] {
  if source.is_local() {
    return Ok(@git.GitCliAccess::system())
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

// ---------------------------------------------------------------------------
// Offline model / embedding + sleeper injection
// ---------------------------------------------------------------------------

///|
/// The offline model provider used for dry-run runs: a recording fake with an
/// empty script. Any real model call surfaces `ScriptExhausted` (exit 7), so a
/// dry-run can never silently reach a network.
pub fn make_offline_model() -> @spi.RecordingModelProvider {
  @spi.RecordingModelProvider::make(default_model_caps(), [])
}

///|
/// The offline embedding provider. M2 ships BM25 only (SPEC-6 ruling): this
/// fake is never called by `generate` / `rebuild_index`, and `--embed` is
/// rejected by the CLI as a v0.2 feature rather than silently faked.
pub fn make_offline_embedding() -> @spi.RecordingEmbeddingProvider {
  @spi.RecordingEmbeddingProvider::make(default_emb_caps(), [])
}

///|
/// Install `platform:local`'s blocking sleep as the provider-retry sleeper.
///
/// `app/**` never blocks or reads a clock; the delay is computed by the pure
/// retry policy and only performed here, at the real assembly root. Offline
/// tests keep the default no-op sleeper.
pub fn[G, M, E] inject_real_sleeper(
  session : Session[G, M, E],
) -> Session[G, M, E] {
  session.with_sleeper(fn(delay_ms : Int64) {
    @local.sleep_blocking(delay_ms.to_int())
  })
}

///|
/// Install the resolved-snapshot-commit lookup for the concrete git adapter
/// (ADR-031). `api:spi@v2` is frozen and exposes only an opaque
/// `SnapshotHandle`, so the assembly root queries `GitCliAccess::snapshot_of`
/// after `prepare`: a local Git repository yields its resolved HEAD commit
/// (`SourceKind::Git`), a non-Git local directory yields `None` (stays
/// `LocalDirectory`), and a remote source yields its resolved commit. The
/// adapter copy shares its prepared-snapshot table with the Session's copy.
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
