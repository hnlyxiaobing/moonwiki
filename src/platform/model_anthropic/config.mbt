// platform/model_anthropic: in-memory configuration for the Anthropic Messages
// API adapter.
//
// The configuration is deliberately not `Debug`-derived: `api_key` is an
// in-memory secret that must never reach a log line, an argv, a cache key or a
// URL. `network` (base URL / timeout / proxy / CA bundle) and `capabilities`
// come from user-level trusted configuration; nothing in this file is read from
// a repository file, and no model name or price is hardcoded here.

///|
/// Configuration for [`AnthropicProvider`].
///
/// * `network` -- the already-validated `platform:local` network configuration.
///   The request URL is derived from `network.base_url()`, which may include a
///   path prefix; only the configured origin is ever targeted.
/// * `api_key` -- the Anthropic API key, held in memory only. `None` sends no
///   `x-api-key` header (an authenticating gateway may inject it); `Some("")`
///   is rejected by `AnthropicProvider::new`.
/// * `default_model` -- optional model id used only when the incoming
///   [`@spi.ModelRequest`] carries an empty model id. The SPI rejects an empty
///   model at construction, so this is a defensive fallback: a request model
///   always wins.
/// * `capabilities` -- declared model limits read from trusted configuration
///   (`context_window` / `max_input_tokens` / `max_output_tokens`). The adapter
///   never hardcodes model names, revisions or prices.
///
/// This type intentionally does not derive `Debug`.
pub struct AnthropicConfig {
  priv network : @local.NetworkConfig
  priv api_key : String?
  priv default_model : String?
  priv capabilities : @spi.ModelCapabilities
}

///|
/// Build a configuration value.
pub fn AnthropicConfig::make(
  network : @local.NetworkConfig,
  api_key : String?,
  default_model : String?,
  capabilities : @spi.ModelCapabilities,
) -> AnthropicConfig {
  AnthropicConfig::{ network, api_key, default_model, capabilities, }
}

///|
/// The validated network configuration (base URL / timeout / proxy / CA bundle).
pub fn AnthropicConfig::network(self : AnthropicConfig) -> @local.NetworkConfig {
  self.network
}

///|
/// Whether an in-memory API key is configured.
///
/// The key value is deliberately **not** readable through the public surface:
/// a plain getter would let any downstream code (or a log/format path) obtain
/// the credential. Callers that need to know whether the adapter will send the
/// `x-api-key` header can use this predicate; the value itself stays inside
/// this package and only ever reaches the in-memory request header.
pub fn AnthropicConfig::has_api_key(self : AnthropicConfig) -> Bool {
  self.api_key is Some(_)
}

///|
/// The optional fallback model id.
pub fn AnthropicConfig::default_model(self : AnthropicConfig) -> String? {
  self.default_model
}

///|
/// The declared model limits. [`AnthropicProvider`] reports these limits but
/// never claims capabilities the wire format cannot deliver.
pub fn AnthropicConfig::capabilities(
  self : AnthropicConfig,
) -> @spi.ModelCapabilities {
  self.capabilities
}
