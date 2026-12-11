// Ollama adapter configuration: endpoint normalisation, auth mode, declared
// capabilities and the optional default model.
//
// Trust boundary (architecture 9.1): the `NetworkConfig` is built by the API
// assembly root from user-level trusted configuration; this package only
// consumes it. The bearer token is a memory-only secret.

///|
/// How the Ollama endpoint is authenticated.
///
/// `NoAuth` is the default: a fully offline local Ollama daemon needs no
/// credentials and no `Authorization` header is sent. `Bearer` injects
/// `Authorization: Bearer <token>` in memory for an internal gateway; the token
/// never appears in a URL, an error string, cache key or log line.
///
/// The enum intentionally does not derive `Debug` so a token cannot leak
/// through a debug print of the configuration.
pub(all) enum OllamaAuth {
  /// No credentials (the local, offline Ollama default).
  NoAuth
  /// A memory-only bearer token for an internal gateway.
  Bearer(String)
}

///|
/// Immutable configuration for [`OllamaProvider`].
///
/// Construct with [`OllamaConfig::new`] (network endpoint plus declared
/// capabilities) and refine with [`OllamaConfig::with_auth`] /
/// [`OllamaConfig::with_default_model`].
///
/// Declared capabilities come from trusted configuration (an operator may set a
/// smaller context window on a local model); this adapter never hardcodes a
/// model name, context window or price.
///
/// The type intentionally does not derive `Debug`: it carries the auth mode.
/// Use [`OllamaConfig::describe`] for a log-safe one-line diagnostic.
pub struct OllamaConfig {
  priv network : @local.NetworkConfig
  priv auth : OllamaAuth
  priv default_model : String?
  priv capabilities : @spi.ModelCapabilities
}

///|
/// Build a configuration for `network` with `NoAuth` and no default model.
///
/// `network.base_url()` names the Ollama server root (for example
/// `http://127.0.0.1:11434`) or a gateway path prefix (for example
/// `https://gateway.internal/ollama`). Trailing slashes are ignored; the chat
/// endpoint is `{base_url}/api/chat` (see [`OllamaProvider::new`]).
pub fn OllamaConfig::new(
  network : @local.NetworkConfig,
  capabilities : @spi.ModelCapabilities,
) -> OllamaConfig {
  OllamaConfig::{
    network,
    auth: OllamaAuth::NoAuth,
    default_model: None,
    capabilities,
  }
}

///|
/// Replace the auth mode. `NoAuth` sends no credentials; `Bearer` injects a
/// memory-only `Authorization` header (never the URL or a log line).
pub fn OllamaConfig::with_auth(
  self : OllamaConfig,
  auth : OllamaAuth,
) -> OllamaConfig {
  { ..self, auth, }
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
  match self.auth {
    OllamaAuth::NoAuth => "none"
    OllamaAuth::Bearer(_) => "bearer"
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
/// The configured auth mode (package-internal: the token stays in memory).
fn OllamaConfig::auth(self : OllamaConfig) -> OllamaAuth {
  self.auth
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
