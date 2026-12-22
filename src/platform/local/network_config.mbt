// platform/local: HTTP/TLS client configuration (no handshake here).
//
// This module only *validates and holds* the network configuration; the
// synchronous HTTP client that consumes it lives in `http.mbt` (`send_http`
// reads the timeout, proxy and CA bundle from here). This file never connects,
// never performs a TLS handshake and never reads a credential value from the
// environment. Secrets are only accepted through in-memory setters and are
// excluded from `describe`/errors, so they cannot leak into logs, argv or cache
// keys.
//
// Trust boundary (architecture §4.1, product spec §13): `base_url`, proxy, CA
// bundle and the API-key *environment variable name* come from user-level
// trusted configuration (or explicit CLI flags), never from repository files.

///|
/// Errors returned by the [`NetworkConfig`] builders.
///
/// No variant echoes a credential: a URL that embeds `user:password@` is
/// rejected with a message that names the problem, not the secret.
#derive(Eq, Debug)
pub enum HttpConfigError {
  /// The base URL is not an absolute `http://` / `https://` URL with a host.
  InvalidBaseUrl(String)
  /// A URL embeds user info (`user:password@host`); secrets must stay in memory.
  CredentialsInUrl
  /// The proxy URL is not an absolute `http://` / `https://` URL with a host.
  InvalidProxy(String)
  /// The CA bundle path is empty or contains an illegal character.
  InvalidCaBundle(String)
  /// The timeout is outside `1..=600000` milliseconds.
  InvalidTimeout(Int32)
  /// The connect/TLS timeout is outside `1..=600000` milliseconds.
  InvalidConnectTimeout(Int32)
  /// The API-key environment variable name is not a valid identifier.
  InvalidApiKeyEnv(String)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn HttpConfigError::message(self : HttpConfigError) -> String {
  match self {
    InvalidBaseUrl(reason) => "invalid base URL: " + reason
    CredentialsInUrl =>
      "URL must not embed credentials; use in-memory secrets instead"
    InvalidProxy(reason) => "invalid proxy URL: " + reason
    InvalidCaBundle(reason) => "invalid CA bundle path: " + reason
    InvalidTimeout(ms) =>
      "timeout must be within 1..=600000 ms, got " + ms.to_string()
    InvalidConnectTimeout(ms) =>
      "connect timeout must be within 1..=600000 ms, got " + ms.to_string()
    InvalidApiKeyEnv(name) =>
      "invalid API-key environment variable name: " + name
  }
}

///|

///|
/// The default response/header/generation timeout for model calls: 300 000 ms
/// (5 minutes). Slow models such as `doubao-seed-2.1-pro` have produced
/// multi-minute completions, so the former 30 s default systematically killed
/// valid generations. It stays inside the validated `1..=600000` range.
pub fn default_response_timeout_ms() -> Int32 {
  300000
}

///|
/// The default connect/TLS timeout: 15 000 ms so an unreachable endpoint fails
/// quickly before the longer response/generation timeout starts.
pub fn default_connect_timeout_ms() -> Int32 {
  15000
}

///|
/// Validated HTTP client configuration.
///
/// `timeout_ms` is the response/header/generation deadline (default 300 000 ms);
/// `connect_timeout_ms` is the shorter TCP/TLS connect deadline (default
/// 15 000 ms). `proxy_password` is a memory-only secret: it is never rendered
/// by [`NetworkConfig::describe`] and never included in error messages. This
/// type intentionally does not derive `Debug`.
pub struct NetworkConfig {
  priv base_url : String
  priv proxy : String?
  priv ca_bundle : String?
  priv timeout_ms : Int32
  priv connect_timeout_ms : Int32
  priv api_key_env : String?
  priv proxy_username : String?
  priv proxy_password : String?
}

///|
/// Create a configuration for `base_url` with deterministic defaults
/// (no proxy, no CA bundle, no API-key env, 300 000 ms response timeout,
/// 15 000 ms connect/TLS timeout).
///
/// `base_url` must be an absolute `http://` or `https://` URL with a non-empty
/// host and no embedded credentials and no fragment.
pub fn NetworkConfig::new(
  base_url : String,
) -> Result[NetworkConfig, HttpConfigError] {
  match validate_http_url(base_url, true) {
    Ok(_) => ()
    Err(issue) => return Err(base_url_issue(issue))
  }
  Ok(NetworkConfig::{
    base_url,
    proxy: None,
    ca_bundle: None,
    timeout_ms: default_response_timeout_ms(),
    connect_timeout_ms: default_connect_timeout_ms(),
    api_key_env: None,
    proxy_username: None,
    proxy_password: None,
  })
}

///|
/// Set the proxy URL (absolute `http://` / `https://`, no embedded
/// credentials; proxy authentication is supplied separately in memory).
pub fn NetworkConfig::with_proxy(
  self : NetworkConfig,
  proxy_url : String,
) -> Result[NetworkConfig, HttpConfigError] {
  match validate_http_url(proxy_url, false) {
    Ok(_) => Ok({ ..self, proxy: Some(proxy_url), })
    Err(issue) => Err(proxy_issue(issue))
  }
}

///|
/// Set the CA bundle path (a filesystem path to a PEM trust bundle).
///
/// Only the path is stored; the bundle is loaded by the HTTP client at
/// connection time (L2, unverified offline).
pub fn NetworkConfig::with_ca_bundle(
  self : NetworkConfig,
  path : String,
) -> Result[NetworkConfig, HttpConfigError] {
  match validate_local_path(path) {
    Ok(_) => Ok({ ..self, ca_bundle: Some(path), })
    Err(e) => Err(e)
  }
}

///|
/// Set the response/header/generation timeout in milliseconds (`1..=600000`).
pub fn NetworkConfig::with_timeout_ms(
  self : NetworkConfig,
  timeout_ms : Int32,
) -> Result[NetworkConfig, HttpConfigError] {
  if timeout_ms <= 0 || timeout_ms > 600000 {
    return Err(InvalidTimeout(timeout_ms))
  }
  Ok({ ..self, timeout_ms, })
}

///|
/// Set the connect/TLS timeout in milliseconds (`1..=600000`). The effective
/// connect deadline is capped by the response timeout so a shorter explicit
/// `--timeout-ms` still bounds the whole exchange.
pub fn NetworkConfig::with_connect_timeout_ms(
  self : NetworkConfig,
  connect_timeout_ms : Int32,
) -> Result[NetworkConfig, HttpConfigError] {
  if connect_timeout_ms <= 0 || connect_timeout_ms > 600000 {
    return Err(InvalidConnectTimeout(connect_timeout_ms))
  }
  Ok({ ..self, connect_timeout_ms, })
}

///|
/// Set the *name* of the environment variable that holds the API key.
///
/// The value is never read here, so the secret stays in the caller's
/// credential boundary. The name must be a valid environment identifier.
pub fn NetworkConfig::with_api_key_env(
  self : NetworkConfig,
  name : String,
) -> Result[NetworkConfig, HttpConfigError] {
  if !is_env_name(name) {
    return Err(InvalidApiKeyEnv(name))
  }
  Ok({ ..self, api_key_env: Some(name), })
}

///|
/// Supply the proxy user name in memory (never from the URL).
///
/// Additive M2 extension: the proxy password alone cannot authenticate against
/// an enterprise proxy that requires `user:password`. The value is memory-only
/// and deliberately absent from `describe` and every error.
pub fn NetworkConfig::with_proxy_username(
  self : NetworkConfig,
  username : String,
) -> NetworkConfig {
  { ..self, proxy_username: Some(username), }
}

///|
/// Supply the proxy password in memory (never from the URL).
///
/// The value is returned by [`NetworkConfig::proxy_password`] for the HTTP
/// client and is deliberately absent from `describe` and every error.
pub fn NetworkConfig::with_proxy_password(
  self : NetworkConfig,
  password : String,
) -> NetworkConfig {
  { ..self, proxy_password: Some(password), }
}

///|
/// The validated base URL.
pub fn NetworkConfig::base_url(self : NetworkConfig) -> String {
  self.base_url
}

///|
/// The configured proxy URL, if any.
pub fn NetworkConfig::proxy(self : NetworkConfig) -> String? {
  self.proxy
}

///|
/// The configured CA bundle path, if any.
pub fn NetworkConfig::ca_bundle(self : NetworkConfig) -> String? {
  self.ca_bundle
}

///|
/// The configured response/header/generation timeout in milliseconds.
pub fn NetworkConfig::timeout_ms(self : NetworkConfig) -> Int32 {
  self.timeout_ms
}

///|
/// The configured connect/TLS timeout in milliseconds.
pub fn NetworkConfig::connect_timeout_ms(self : NetworkConfig) -> Int32 {
  self.connect_timeout_ms
}

///|
/// The configured API-key environment variable name, if any.
pub fn NetworkConfig::api_key_env(self : NetworkConfig) -> String? {
  self.api_key_env
}

///|
/// The in-memory proxy user name for authentication.
///
/// This value is only used to build the proxy Basic-auth header; it is never
/// logged and never used in a cache key.
pub fn NetworkConfig::proxy_username(self : NetworkConfig) -> String? {
  self.proxy_username
}

///|
/// Whether an in-memory proxy user name is configured.
pub fn NetworkConfig::has_proxy_username(self : NetworkConfig) -> Bool {
  match self.proxy_username {
    Some(_) => true
    None => false
  }
}

///|
/// The in-memory proxy password for authentication.
///
/// This is a secret: never log it, never put it in argv and never use it in a
/// cache key.
pub fn NetworkConfig::proxy_password(self : NetworkConfig) -> String? {
  self.proxy_password
}

///|
/// Whether an in-memory proxy password is configured.
pub fn NetworkConfig::has_proxy_password(self : NetworkConfig) -> Bool {
  match self.proxy_password {
    Some(_) => true
    None => false
  }
}

///|
/// A redacted one-line description safe for logs and `doctor` output.
///
/// It never contains the proxy password and never echoes a URL that was
/// rejected. Only the base URL, flags and numeric settings are shown.
pub fn NetworkConfig::describe(self : NetworkConfig) -> String {
  let proxy_state = match self.proxy {
    Some(_) => "proxy=on"
    None => "proxy=off"
  }
  let ca_state = match self.ca_bundle {
    Some(_) => "ca_bundle=set"
    None => "ca_bundle=none"
  }
  let auth_state = match self.proxy_password {
    Some(_) => "proxy_auth=memory"
    None => "proxy_auth=none"
  }
  let key_state = match self.api_key_env {
    Some(name) => "api_key_env=" + name
    None => "api_key_env=none"
  }
  self.base_url +
  " (" +
  proxy_state +
  ", " +
  ca_state +
  ", " +
  auth_state +
  ", timeout_ms=" +
  self.timeout_ms.to_string() +
  ", connect_timeout_ms=" +
  self.connect_timeout_ms.to_string() +
  ", " +
  key_state +
  ")"
}

///|
/// Internal URL validation issue, translated to the public error by the
/// caller so base-URL and proxy failures keep distinct variants.
#derive(Eq, Debug)
enum UrlIssue {
  Bad(String)
  Credentials
}

///|
fn base_url_issue(issue : UrlIssue) -> HttpConfigError {
  match issue {
    Bad(reason) => InvalidBaseUrl(reason)
    Credentials => CredentialsInUrl
  }
}

///|
fn proxy_issue(issue : UrlIssue) -> HttpConfigError {
  match issue {
    Bad(reason) => InvalidProxy(reason)
    Credentials => CredentialsInUrl
  }
}

///|
/// Validate an absolute HTTP(S) URL.
///
/// `is_base` additionally rejects fragments (a base URL identifies a service,
/// not a document). User info before the host is always rejected.
fn validate_http_url(url : String, is_base : Bool) -> Result[Unit, UrlIssue] {
  if url.length() == 0 {
    return Err(Bad("URL is empty"))
  }
  if url.contains_code_unit(0) {
    return Err(Bad("URL contains a NUL byte"))
  }
  let lowered = url.to_lower()
  let scheme_end = if lowered.has_prefix("https://") {
    8
  } else if lowered.has_prefix("http://") {
    7
  } else {
    return Err(Bad("URL must start with http:// or https://"))
  }
  let rest = url[scheme_end:].to_owned()
  if rest.length() == 0 {
    return Err(Bad("URL has no host"))
  }
  let mut end = 0
  while end < rest.length() {
    let c = rest.at(end)
    // '/' '?' '#' terminate the authority component
    if c == 47 || c == 63 || c == 35 {
      break
    }
    end = end + 1
  }
  let authority = rest[:end].to_owned()
  let tail = rest[end:].to_owned()
  if authority.length() == 0 {
    return Err(Bad("URL has no host"))
  }
  if authority.contains_char('@') {
    return Err(Credentials)
  }
  for c in authority {
    if c.to_int() <= 0x20 || c == '\\' {
      return Err(Bad("host contains a whitespace or illegal char"))
    }
  }
  if authority.has_prefix(":") || authority.has_suffix(":") {
    return Err(Bad("host is empty"))
  }
  if is_base && tail.contains_char('#') {
    return Err(Bad("base URL must not carry a fragment"))
  }
  if is_base && tail.contains_char('?') {
    // Query strings frequently carry credentials; a base URL is a service
    // endpoint, so reject queries outright and keep `describe` log-safe.
    return Err(Bad("base URL must not carry a query string"))
  }
  Ok(())
}

///|
/// Validate a filesystem path kept in the configuration (CA bundle).
fn validate_local_path(path : String) -> Result[Unit, HttpConfigError] {
  if path.length() == 0 {
    return Err(InvalidCaBundle("path is empty"))
  }
  if path.contains_code_unit(0) {
    return Err(InvalidCaBundle("path contains a NUL byte"))
  }
  for c in path {
    if c.to_int() < 0x20 {
      return Err(InvalidCaBundle("path contains a control character"))
    }
  }
  Ok(())
}

///|
/// Whether `name` is a portable environment variable name
/// (`[A-Za-z_][A-Za-z0-9_]*`).
fn is_env_name(name : String) -> Bool {
  if name.length() == 0 {
    return false
  }
  let mut first = true
  for c in name {
    let code = c.to_int()
    let is_upper = code >= 65 && code <= 90
    let is_lower = code >= 97 && code <= 122
    let is_digit = code >= 48 && code <= 57
    if first {
      if !(is_upper || is_lower || code == 95) {
        return false
      }
      first = false
    } else if !(is_upper || is_lower || is_digit || code == 95) {
      return false
    }
  }
  true
}

///|
/// The canonical endpoint identity of the configured base URL.
///
/// Architecture §7.3: the endpoint identity includes the normalized scheme,
/// host, port and base path, and never includes userinfo, tokens or a query.
/// The input was already validated by [`NetworkConfig::new`]; this helper is
/// deliberately defensive (it strips any userinfo/query/fragment and drops a
/// trailing slash or duplicate path slashes) so it remains credential-free
/// even if called directly.
pub fn NetworkConfig::canonical_endpoint(self : NetworkConfig) -> String {
  canonical_endpoint_of(self.base_url)
}

///|
/// Canonicalize an absolute http(s) endpoint for cache identity purposes.
fn canonical_endpoint_of(url : String) -> String {
  let lowered = url.to_lower()
  let (scheme, rest) = if lowered.has_prefix("https://") {
    ("https", url[8:].to_owned())
  } else if lowered.has_prefix("http://") {
    ("http", url[7:].to_owned())
  } else {
    // Should be unreachable after NetworkConfig validation; keep the value
    // credential-free by dropping any userinfo prefix defensively below.
    ("http", url)
  }
  // The authority ends at the first '/', '?' or '#'; query/fragment are not
  // part of the endpoint identity.
  let mut end = 0
  while end < rest.length() {
    let c = rest.at(end)
    if c == '/' || c == '?' || c == '#' {
      break
    }
    end = end + 1
  }
  let authority = rest[:end].to_owned()
  let tail = rest[end:].to_owned()
  // Defensive userinfo stripping: never let a credential reach a cache key.
  let mut host_port = authority
  let mut at = -1
  let mut i = 0
  while i < host_port.length() {
    if host_port.at(i) == '@' {
      at = i
    }
    i = i + 1
  }
  if at >= 0 {
    host_port = host_port[at + 1:].to_owned()
  }
  let mut host = host_port
  let mut port = ""
  if host_port.has_prefix("[") {
    match host_port.find("]") {
      Some(close) => {
        host = host_port[:close + 1].to_owned()
        let after = host_port[close + 1:].to_owned()
        if after.has_prefix(":") {
          port = after[1:].to_owned()
        }
      }
      None => ()
    }
  } else {
    match host_port.find(":") {
      Some(colon) => {
        host = host_port[:colon].to_owned()
        port = host_port[colon + 1:].to_owned()
      }
      None => ()
    }
  }
  host = host.to_lower()
  let default_port = if scheme == "https" { 443 } else { 80 }
  let mut port_text = ""
  if port.length() > 0 {
    let mut digits_only = true
    for c in port {
      let code = c.to_int()
      if code < 48 || code > 57 {
        digits_only = false
        break
      }
    }
    if digits_only {
      let mut normalized_port = port
      while normalized_port.length() > 1 && normalized_port.at(0) == 48 {
        normalized_port = normalized_port[1:].to_owned()
      }
      let mut parsed_value : Int32 = 0
      if normalized_port.length() <= 9 {
        for c in normalized_port {
          parsed_value = parsed_value * 10 + (c.to_int() - 48)
        }
      } else {
        parsed_value = -1
      }
      let parsed = parsed_value
      if parsed != default_port {
        port_text = ":" + normalized_port
      }
    } else {
      port_text = ":" + port.to_lower()
    }
  }
  // Path: remove query/fragment, collapse duplicate separators and drop a
  // trailing slash. Path case is significant and therefore preserved.
  let path_end = match (tail.find("?"), tail.find("#")) {
    (Some(q), Some(h)) => if q < h { q } else { h }
    (Some(q), None) => q
    (None, Some(h)) => h
    (None, None) => tail.length()
  }
  let raw_path = tail[:path_end].to_owned()
  let mut path = ""
  let mut previous_slash = false
  for c in raw_path {
    if c == '/' {
      if !previous_slash {
        path = path + "/"
      }
      previous_slash = true
    } else {
      path = path + c.to_string()
      previous_slash = false
    }
  }
  while path.has_suffix("/") {
    path = path[:path.length() - 1].to_owned()
  }
  if path.length() > 0 && !path.has_prefix("/") {
    path = "/" + path
  }
  scheme + "://" + host + port_text + path
}
