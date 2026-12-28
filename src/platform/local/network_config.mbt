///|
#derive(Eq, Debug)
pub enum HttpConfigError {
  InvalidBaseUrl(String)
  CredentialsInUrl
  InvalidProxy(String)
  InvalidCaBundle(String)
  InvalidTimeout(Int32)
  InvalidConnectTimeout(Int32)
  InvalidApiKeyEnv(String)
  InvalidNoProxy(String)
}

///|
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
    InvalidNoProxy(reason) => "invalid no_proxy value: " + reason
  }
}

///|
pub fn default_response_timeout_ms() -> Int32 {
  300000
}

///|
pub fn default_connect_timeout_ms() -> Int32 {
  15000
}

///|
struct NetworkConfig {
  base_url : String
  proxy : String?
  no_proxy : String?
  ca_bundle : String?
  timeout_ms : Int32
  connect_timeout_ms : Int32
  api_key_env : String?
  proxy_username : String?
  proxy_password : String?
}

///|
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
    no_proxy: None,
    ca_bundle: None,
    timeout_ms: default_response_timeout_ms(),
    connect_timeout_ms: default_connect_timeout_ms(),
    api_key_env: None,
    proxy_username: None,
    proxy_password: None,
  })
}

///|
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
pub fn NetworkConfig::with_no_proxy(
  self : NetworkConfig,
  hosts : String,
) -> Result[NetworkConfig, HttpConfigError] {
  if hosts.length() == 0 {
    return Err(InvalidNoProxy("value is empty"))
  }
  if hosts.length() > 2048 {
    return Err(InvalidNoProxy("value is longer than 2048 characters"))
  }
  if hosts.contains_code_unit(0) {
    return Err(InvalidNoProxy("value contains a NUL byte"))
  }
  for c in hosts {
    if c.to_int() < 0x20 || c.to_int() == 0x7f {
      return Err(InvalidNoProxy("value contains a control character"))
    }
  }
  Ok({ ..self, no_proxy: Some(hosts), })
}

///|
pub fn NetworkConfig::no_proxy(self : NetworkConfig) -> String? {
  self.no_proxy
}

///|
pub fn NetworkConfig::proxy_for_url(
  self : NetworkConfig,
  url : String,
) -> String? {
  match self.proxy {
    None => None
    Some(proxy) =>
      if no_proxy_matches(url, self.no_proxy) {
        None
      } else {
        Some(proxy)
      }
  }
}

///|
fn url_host_only(url : String) -> String {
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
fn no_proxy_entry_host(entry : String) -> String {
  let e = entry.to_lower()
  if e.has_prefix("[") {
    match e.find("]") {
      Some(close) => e[1:close].to_owned()
      None => e
    }
  } else {
    match e.find(":") {
      Some(colon) => e[:colon].to_owned()
      None => e
    }
  }
}

///|
fn no_proxy_matches(url : String, no_proxy : String?) -> Bool {
  let host = url_host_only(url)
  if host.length() == 0 {
    return false
  }
  if host == "localhost" ||
    host == "127.0.0.1" ||
    host == "::1" ||
    host.has_prefix("127.") {
    return true
  }
  let hosts = match no_proxy {
    Some(value) => value
    None => return false
  }
  for raw in hosts.split(",") {
    let entry = raw.trim().to_owned().to_lower()
    if entry.length() == 0 {
      continue
    }
    if entry == "*" {
      return true
    }
    let e = no_proxy_entry_host(entry)
    if e.length() == 0 {
      continue
    }
    if e.has_prefix(".") {
      if host.has_suffix(e) {
        return true
      }
    } else if host == e || host.has_suffix("." + e) {
      return true
    }
  }
  false
}

///|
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
pub fn NetworkConfig::with_proxy_username(
  self : NetworkConfig,
  username : String,
) -> NetworkConfig {
  { ..self, proxy_username: Some(username), }
}

///|
pub fn NetworkConfig::with_proxy_password(
  self : NetworkConfig,
  password : String,
) -> NetworkConfig {
  { ..self, proxy_password: Some(password), }
}

///|
pub fn NetworkConfig::base_url(self : NetworkConfig) -> String {
  self.base_url
}

///|
pub fn NetworkConfig::proxy(self : NetworkConfig) -> String? {
  self.proxy
}

///|
pub fn NetworkConfig::ca_bundle(self : NetworkConfig) -> String? {
  self.ca_bundle
}

///|
pub fn NetworkConfig::timeout_ms(self : NetworkConfig) -> Int32 {
  self.timeout_ms
}

///|
pub fn NetworkConfig::connect_timeout_ms(self : NetworkConfig) -> Int32 {
  self.connect_timeout_ms
}

///|
pub fn NetworkConfig::api_key_env(self : NetworkConfig) -> String? {
  self.api_key_env
}

///|
pub fn NetworkConfig::proxy_username(self : NetworkConfig) -> String? {
  self.proxy_username
}

///|
pub fn NetworkConfig::has_proxy_username(self : NetworkConfig) -> Bool {
  match self.proxy_username {
    Some(_) => true
    None => false
  }
}

///|
pub fn NetworkConfig::proxy_password(self : NetworkConfig) -> String? {
  self.proxy_password
}

///|
pub fn NetworkConfig::has_proxy_password(self : NetworkConfig) -> Bool {
  match self.proxy_password {
    Some(_) => true
    None => false
  }
}

///|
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
    return Err(Bad("base URL must not carry a query string"))
  }
  Ok(())
}

///|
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
pub fn NetworkConfig::canonical_endpoint(self : NetworkConfig) -> String {
  canonical_endpoint_of(self.base_url)
}

///|
fn canonical_endpoint_of(url : String) -> String {
  let lowered = url.to_lower()
  let (scheme, rest) = if lowered.has_prefix("https://") {
    ("https", url[8:].to_owned())
  } else if lowered.has_prefix("http://") {
    ("http", url[7:].to_owned())
  } else {
    ("http", url)
  }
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
