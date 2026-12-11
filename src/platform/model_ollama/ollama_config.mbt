// Ollama adapter configuration: endpoint normalisation, auth mode, declared
// capabilities and the optional default model.
//
// Trust boundary (architecture 9.1): the `NetworkConfig` is built by the API
// assembly root from user-level trusted configuration; this package only
// consumes it. The bearer token is a memory-only secret.
//
// Credential surface: the token has no public type and no public accessor. It
// is stored in a private field, injected with [`OllamaConfig::with_bearer_token`]
// and is only ever read inside this package to build the single in-memory
// `Authorization` header. [`OllamaConfig::auth_mode`] reports the mode name
// (`"none"` / `"bearer"`) without the value.

///|
/// Immutable configuration for [`OllamaProvider`].
///
/// Construct with [`OllamaConfig::new`] (network endpoint plus declared
/// capabilities) and refine with [`OllamaConfig::with_bearer_token`] /
/// [`OllamaConfig::with_default_model`].
///
/// Declared capabilities come from trusted configuration (an operator may set a
/// smaller context window on a local model); this adapter never hardcodes a
/// model name, context window or price.
///
/// The type intentionally does not derive `Debug`: it carries a memory-only
/// credential. Use [`OllamaConfig::describe`] for a log-safe one-line
/// diagnostic.
pub struct OllamaConfig {
  priv network : @local.NetworkConfig
  priv bearer_token : String?
  priv default_model : String?
  priv capabilities : @spi.ModelCapabilities
}

///|
/// Build an unauthenticated configuration for `network` with no default model.
///
/// This is the local, offline Ollama default: no `Authorization` header is
/// sent. `network.base_url()` names the Ollama server root (for example
/// `http://127.0.0.1:11434`) or a gateway path prefix (for example
/// `https://gateway.internal/ollama`). Trailing slashes are ignored; the chat
/// endpoint is `{base_url}/api/chat` (see [`OllamaProvider::new`]).
pub fn OllamaConfig::new(
  network : @local.NetworkConfig,
  capabilities : @spi.ModelCapabilities,
) -> OllamaConfig {
  OllamaConfig::{
    network,
    bearer_token: None,
    default_model: None,
    capabilities,
  }
}

///|
/// Inject a memory-only bearer token for an internal gateway.
///
/// The token is copied into a private field and only ever placed into the
/// in-memory `Authorization: Bearer <token>` header; it never appears in a URL,
/// an error string, a cache key, `describe()` output or derived `Debug` (the
/// type does not derive it). An empty or control-character token is rejected by
/// [`OllamaProvider::new`], never here.
pub fn OllamaConfig::with_bearer_token(
  self : OllamaConfig,
  token : String,
) -> OllamaConfig {
  { ..self, bearer_token: Some(token), }
}

///|
/// Set the optional fallback model name.
///
/// The `ModelRequest` model always wins; the configured default is only used
/// when a request carries an empty model (which `ModelRequest::make` rejects,
/// so this is a defensive fallback for wiring mistakes). The empty string is
/// rejected by [`OllamaProvider::new`].
pub fn OllamaConfig::with_default_model(
  self : OllamaConfig,
  model : String,
) -> OllamaConfig {
  { ..self, default_model: Some(model), }
}

///|
/// The auth mode name (`"none"` or `"bearer"`) without the credential value,
/// for log-safe diagnostics and tests.
pub fn OllamaConfig::auth_mode(self : OllamaConfig) -> String {
  match self.bearer_token {
    None => "none"
    Some(_) => "bearer"
  }
}

///|
/// The configured fallback model name, if any (never a credential).
pub fn OllamaConfig::default_model(self : OllamaConfig) -> String? {
  self.default_model
}

///|
/// The declared capabilities of the configured model.
pub fn OllamaConfig::capabilities(
  self : OllamaConfig,
) -> @spi.ModelCapabilities {
  self.capabilities
}

///|
/// A one-line, log-safe description of the configuration: it includes the
/// (already redacted) network description and the auth mode, never the token.
pub fn OllamaConfig::describe(self : OllamaConfig) -> String {
  "ollama(" + self.network.describe() + ", auth=" + self.auth_mode() + ")"
}

///|
/// The configured network endpoint (package-internal: consumes, never mutates).
fn OllamaConfig::network(self : OllamaConfig) -> @local.NetworkConfig {
  self.network
}

///|
/// The configured bearer token, if any (package-internal: the token stays in
/// memory and is only used to build the request header).
fn OllamaConfig::bearer_token(self : OllamaConfig) -> String? {
  self.bearer_token
}

///|
/// Normalise a base URL into the Ollama chat endpoint.
///
/// Frozen rule: every trailing `/` is removed, then `/api/chat` is appended.
/// Therefore `http://127.0.0.1:11434`, `http://127.0.0.1:11434/` and
/// `http://127.0.0.1:11434///` all produce
/// `http://127.0.0.1:11434/api/chat`, and a gateway path prefix is preserved:
/// `https://gateway.internal/ollama/` becomes
/// `https://gateway.internal/ollama/api/chat`.
///
/// A `NetworkConfig` base URL can never carry a query string or fragment
/// (validated by `platform/local`), so appending a path is unambiguous.
fn chat_endpoint(base_url : String) -> String {
  let mut trimmed = base_url
  while trimmed.has_suffix("/") {
    trimmed = trimmed[:trimmed.length() - 1].to_owned()
  }
  trimmed + "/api/chat"
}
