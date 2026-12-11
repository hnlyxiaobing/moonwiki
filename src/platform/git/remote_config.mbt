///|
/// Remote git configuration, credential/askpass semantics and failure classes.
///
/// Trust boundary (architecture §9.2): the remote URL comes from the caller's
/// `Source` (never from repository files), the cache lives under the *user* OS
/// cache directory, proxy / CA / timeouts come from trusted configuration, and
/// a credential is only ever handed to the git child through its environment
/// (`GIT_ASKPASS` + env-var indirection). No secret is placed in a URL, `argv`,
/// cache key, log line, error message or report.

// ---------------------------------------------------------------------------
// Failure classes
// ---------------------------------------------------------------------------

///|
/// Distinguishable remote-access failure classes, surfaced inside the frozen
/// `SpiError::InvalidSource` / `SpiError::Provider` message as a stable token
/// (`remote-network-unreachable`, ...) so the CLI layer can map them to the
/// product exit codes 3 (repository access) and 4 (repository limits) without
/// this adapter owning the exit-code table.
pub enum RemoteFailure {
  /// DNS / TCP / TLS failure: the remote could not be reached.
  NetworkUnreachable
  /// The remote rejected the supplied credential (or none was supplied).
  AuthenticationFailed
  /// The remote answered, but the repository (or the requested ref) is absent.
  RepositoryNotFound
  /// The wall-clock cap fired and the process tree was terminated.
  TimedOut
  /// A repository limit (cache bytes / files / captured output) was exceeded.
  LimitExceeded
  /// The URL scheme / plaintext-HTTP policy refused the transport.
  ProtocolRejected
  /// The local cache directory could not be created, moved or measured.
  CacheUnavailable
  /// Any other remote failure that no more specific class covers.
  Other
}

///|
/// Stable machine token embedded in the error message. Never localized and
/// never contains a secret.
pub fn RemoteFailure::token(self : RemoteFailure) -> String {
  match self {
    NetworkUnreachable => "remote-network-unreachable"
    AuthenticationFailed => "remote-authentication-failed"
    RepositoryNotFound => "remote-repository-not-found"
    TimedOut => "remote-timed-out"
    LimitExceeded => "remote-limit-exceeded"
    ProtocolRejected => "remote-protocol-rejected"
    CacheUnavailable => "remote-cache-unavailable"
    Other => "remote-other-failure"
  }
}

///|
/// `true` for the classes that mean "repository access failed" (product exit
/// code 3 when surfaced through `SpiError::InvalidSource`).
pub fn RemoteFailure::is_access_failure(self : RemoteFailure) -> Bool {
  match self {
    NetworkUnreachable | AuthenticationFailed | RepositoryNotFound | TimedOut =>
      true
    ProtocolRejected => true
    LimitExceeded | CacheUnavailable | Other => false
  }
}

///|
/// `true` for the classes that mean "repository limit exceeded" (product exit
/// code 4 at the app/CLI layer).
pub fn RemoteFailure::is_limit_exceeded(self : RemoteFailure) -> Bool {
  match self {
    LimitExceeded => true
    _ => false
  }
}

///|
/// Classify a `SpiError` produced by the remote git path. Returns `None` for
/// errors that are not remote failures (cancellation, invalid arguments, ...).
pub fn classify_remote_failure(error : @spi.SpiError) -> RemoteFailure? {
  let text = error.message()
  let kinds = [
    NetworkUnreachable,
    AuthenticationFailed,
    RepositoryNotFound,
    TimedOut,
    LimitExceeded,
    ProtocolRejected,
    CacheUnavailable,
  ]
  for kind in kinds {
    if text.contains(kind.token()) {
      return Some(kind)
    }
  }
  None
}

///|
/// Build a classified remote failure. Access failures are `InvalidSource`
/// (exit code 3 under the frozen CLI mapping); limit/cache/other failures are
/// `Provider`. `detail` is flattened to one bounded line and its URL userinfo
/// is redacted; callers additionally scrub configured secrets before passing
/// diagnostics that came from a child process.
fn make_remote_failure(kind : RemoteFailure, detail : String) -> @spi.SpiError {
  let message = kind.token() +
    ": " +
    sanitize_diagnostic(redact_userinfo(detail))
  match kind {
    LimitExceeded | CacheUnavailable | Other => @spi.Provider(message)
    _ => @spi.InvalidSource(message)
  }
}

///|
/// Replace every configured secret occurrence in `text` with `***`.
///
/// Defense in depth for child diagnostics: even though a secret is only sent
/// through the child environment, a future git version (or a malicious wrapper)
/// could echo it back in stderr; the adapter must never forward it.
fn scrub_secrets(text : String, secrets : Array[String]) -> String {
  let mut out = text
  for secret in secrets {
    if secret.length() == 0 {
      continue
    }
    out = replace_literal(out, secret, "***")
  }
  out
}

///|
/// Replace every literal occurrence of `needle` with `replacement`.
fn replace_literal(
  text : String,
  needle : String,
  replacement : String,
) -> String {
  let mut out = ""
  let mut offset = 0
  let step = needle.length()
  while offset <= text.length() {
    match find_from(text, offset, needle) {
      Some(index) => {
        out = out + text[offset:index].to_owned() + replacement
        offset = index + step
      }
      None => {
        out = out + text[offset:].to_owned()
        break
      }
    }
  }
  out
}

// ---------------------------------------------------------------------------
// Credentials
// ---------------------------------------------------------------------------

///|
/// An in-memory HTTPS credential (username + token/password).
///
/// The secret is deliberately not rendered by any accessor: it is only exposed
/// to the child-environment builder inside this package. This type does not
/// derive `Debug`, so it cannot be accidentally logged.
pub struct RemoteCredential {
  priv username : String
  priv secret : String
}

///|
/// Build a credential. Values are validated as printable, shell-safe ASCII so
/// the generated askpass helper can echo them verbatim and no quoting/escaping
/// ambiguity can smuggle a command; a rejected value is never echoed.
pub fn RemoteCredential::make(
  username : String,
  secret : String,
) -> Result[RemoteCredential, @spi.SpiError] {
  if username.length() == 0 {
    return Err(@spi.InvalidArgument("credential username is empty"))
  }
  if username.length() > 128 {
    return Err(
      @spi.InvalidArgument("credential username is longer than 128 characters"),
    )
  }
  if !is_token_text(username, true) {
    return Err(
      @spi.InvalidArgument(
        "credential username contains an unsupported character",
      ),
    )
  }
  if secret.length() == 0 {
    return Err(@spi.InvalidArgument("credential secret is empty"))
  }
  if secret.length() > 1024 {
    return Err(
      @spi.InvalidArgument("credential secret is longer than 1024 characters"),
    )
  }
  if !is_token_text(secret, false) {
    return Err(
      @spi.InvalidArgument(
        "credential secret contains an unsupported character",
      ),
    )
  }
  Ok(RemoteCredential::{ username, secret, })
}

///|
/// The credential user name (never a secret).
pub fn RemoteCredential::username(self : RemoteCredential) -> String {
  self.username
}

///|
/// `true` when `text` is printable token text: ASCII alphanumerics plus
/// `-._~+/=` (and, for user names, `@` for `user@host`-style logins).
fn is_token_text(text : String, allow_at : Bool) -> Bool {
  let mut i = 0
  while i < text.length() {
    let c = text.at(i).to_int()
    let alnum = (c >= 48 && c <= 57) ||
      (c >= 65 && c <= 90) ||
      (c >= 97 && c <= 122)
    let allowed = alnum ||
      c == 45 ||
      c == 46 ||
      c == 95 ||
      c == 126 ||
      c == 43 ||
      c == 47 ||
      c == 61 ||
      (allow_at && c == 64)
    if !allowed {
      return false
    }
    i = i + 1
  }
  true
}

// ---------------------------------------------------------------------------
// RemoteGitConfig
// ---------------------------------------------------------------------------

///|
/// Default wall-clock cap for one remote git command (5 minutes).
const DEFAULT_COMMAND_TIMEOUT_MS : Int32 = 300000

///|
/// Default cache size cap (1 GiB); `0` disables the cap.
const DEFAULT_MAX_CACHE_BYTES : Int64 = 1073741824L

///|
/// Default cache file-count cap; `0` disables the cap.
const DEFAULT_MAX_CACHE_FILES : Int32 = 500000

///|
/// Maximum accepted environment-injected override length for CA/proxy/URL
/// values (well below `MAX_ENV_ENTRY`).
const MAX_CONFIG_VALUE : Int32 = 2048

///|
/// Trusted configuration for remote git access.
///
/// Everything here comes from user-level configuration or explicit CLI flags,
/// never from the repository being analyzed. Secrets (`proxy_password`, the
/// credential) are memory-only and never appear in `argv`, cache keys, logs or
/// error text.
pub struct RemoteGitConfig {
  priv cache_root : String?
  priv proxy_url : String?
  priv proxy_username : String?
  priv proxy_password : String?
  priv ca_bundle : String?
  priv no_proxy : String?
  priv credential : RemoteCredential?
  priv allow_insecure_http : Bool
  priv allow_file_protocol : Bool
  priv command_timeout_ms : Int32
  priv max_cache_bytes : Int64
  priv max_cache_files : Int32
}

///|
/// Deterministic defaults: user cache directory, no proxy, no custom CA, no
/// credential, plaintext HTTP and the `file:` protocol disabled, a 5-minute
/// command cap, and a 1 GiB / 500k-file cache cap.
pub fn RemoteGitConfig::make() -> RemoteGitConfig {
  RemoteGitConfig::{
    cache_root: None,
    proxy_url: None,
    proxy_username: None,
    proxy_password: None,
    ca_bundle: None,
    no_proxy: None,
    credential: None,
    allow_insecure_http: false,
    allow_file_protocol: false,
    command_timeout_ms: DEFAULT_COMMAND_TIMEOUT_MS,
    max_cache_bytes: DEFAULT_MAX_CACHE_BYTES,
    max_cache_files: DEFAULT_MAX_CACHE_FILES,
  }
}

///|
/// Override the cache root (must be an absolute, trusted path; validated for
/// NUL / control characters). This is mainly for tests and embedders; the
/// default is `<user cache dir>/moonwiki/git`. A relative root is rejected so
/// the cache can never land inside the directory being analyzed.
pub fn RemoteGitConfig::with_cache_root(
  self : RemoteGitConfig,
  path : String,
) -> Result[RemoteGitConfig, @spi.SpiError] {
  if !is_clean_path(path) {
    return Err(
      @spi.InvalidArgument(
        "cache root must be a non-empty path without control characters",
      ),
    )
  }
  if !is_absolute_path(path) {
    return Err(@spi.InvalidArgument("cache root must be an absolute path"))
  }
  Ok({ ..self, cache_root: Some(path), })
}

///|
/// `true` for an absolute native path: `/x` (POSIX), `C:/x` / `C:\x` (Windows)
/// or a UNC `\\server\share`.
fn is_absolute_path(path : String) -> Bool {
  if path.length() >= 1 && path.at(0) == '/' {
    return true
  }
  if path.length() >= 2 && path.at(0) == '\\' && path.at(1) == '\\' {
    return true
  }
  if path.length() >= 3 {
    let c0 = path.at(0).to_int()
    let letter = (c0 >= 65 && c0 <= 90) || (c0 >= 97 && c0 <= 122)
    let c2 = path.at(2)
    if letter && path.at(1) == ':' && (c2 == '/' || c2 == '\\') {
      return true
    }
  }
  false
}

///|
/// Configure an HTTP(S) proxy. The proxy URL must be absolute and must not
/// embed userinfo; proxy authentication is supplied separately in memory
/// (`with_proxy_credentials`) so it never appears in a URL that could be
/// logged.
pub fn RemoteGitConfig::with_proxy(
  self : RemoteGitConfig,
  proxy_url : String,
) -> Result[RemoteGitConfig, @spi.SpiError] {
  match validate_proxy_url(proxy_url) {
    Ok(_) => Ok({ ..self, proxy_url: Some(proxy_url), })
    Err(e) => Err(e)
  }
}

///|
/// Supply proxy credentials in memory (never in the proxy URL, `argv` or a
/// cache key). Both parts must be set together and use token-safe characters.
pub fn RemoteGitConfig::with_proxy_credentials(
  self : RemoteGitConfig,
  username : String,
  password : String,
) -> Result[RemoteGitConfig, @spi.SpiError] {
  if self.proxy_url is None {
    return Err(
      @spi.InvalidArgument("proxy credentials require a configured proxy URL"),
    )
  }
  if username.length() == 0 || username.length() > 256 {
    return Err(@spi.InvalidArgument("proxy username is empty or too long"))
  }
  if password.length() == 0 || password.length() > 1024 {
    return Err(@spi.InvalidArgument("proxy password is empty or too long"))
  }
  if !is_url_userinfo_text(username) {
    return Err(
      @spi.InvalidArgument("proxy username contains an unsupported character"),
    )
  }
  if !is_url_userinfo_text(password) {
    return Err(
      @spi.InvalidArgument("proxy password contains an unsupported character"),
    )
  }
  Ok({ ..self, proxy_username: Some(username), proxy_password: Some(password), })
}

///|
/// Configure a trusted custom CA bundle path (injected as `GIT_SSL_CAINFO`).
pub fn RemoteGitConfig::with_ca_bundle(
  self : RemoteGitConfig,
  path : String,
) -> Result[RemoteGitConfig, @spi.SpiError] {
  if !is_clean_path(path) {
    return Err(
      @spi.InvalidArgument(
        "CA bundle path must be non-empty without control characters",
      ),
    )
  }
  Ok({ ..self, ca_bundle: Some(path), })
}

///|
/// Configure the `NO_PROXY` bypass list (host suffixes, comma separated).
pub fn RemoteGitConfig::with_no_proxy(
  self : RemoteGitConfig,
  hosts : String,
) -> Result[RemoteGitConfig, @spi.SpiError] {
  if hosts.length() > MAX_CONFIG_VALUE {
    return Err(@spi.InvalidArgument("no_proxy value is too long"))
  }
  if has_control_or_nul(hosts) {
    return Err(
      @spi.InvalidArgument("no_proxy value contains a control character"),
    )
  }
  Ok({ ..self, no_proxy: Some(hosts), })
}

///|
/// Supply the HTTPS credential. It is used only through askpass semantics.
pub fn RemoteGitConfig::with_credential(
  self : RemoteGitConfig,
  credential : RemoteCredential,
) -> RemoteGitConfig {
  { ..self, credential: Some(credential), }
}

///|
/// Explicitly allow plaintext `http://` remotes (default: rejected). Every
/// prepare that uses it records a warning; combined with a credential the
/// warning also states that the credential travels in cleartext.
pub fn RemoteGitConfig::with_insecure_http(
  self : RemoteGitConfig,
  allow : Bool,
) -> RemoteGitConfig {
  { ..self, allow_insecure_http: allow, }
}

///|
/// Explicitly allow the `file:` protocol (default: rejected; used only as an
/// offline test double for a remote in L0/L1 tests).
pub fn RemoteGitConfig::with_file_protocol(
  self : RemoteGitConfig,
  allow : Bool,
) -> RemoteGitConfig {
  { ..self, allow_file_protocol: allow, }
}

///|
/// Set the per-command wall-clock cap (`1..=3600000` ms).
pub fn RemoteGitConfig::with_command_timeout_ms(
  self : RemoteGitConfig,
  timeout_ms : Int32,
) -> Result[RemoteGitConfig, @spi.SpiError] {
  if timeout_ms <= 0 || timeout_ms > MAX_COMMAND_TIMEOUT_MS {
    return Err(
      @spi.InvalidArgument(
        "command timeout must be within 1..=" +
        MAX_COMMAND_TIMEOUT_MS.to_string() +
        " ms",
      ),
    )
  }
  Ok({ ..self, command_timeout_ms: timeout_ms, })
}

///|
/// Set the cache caps (`max_bytes >= 0`, `max_files >= 0`; `0` disables a cap).
/// Exceeding a cap terminates successfully-fetched content, quarantines the
/// cache and returns a classified `LimitExceeded` failure.
pub fn RemoteGitConfig::with_cache_limits(
  self : RemoteGitConfig,
  max_bytes : Int64,
  max_files : Int32,
) -> Result[RemoteGitConfig, @spi.SpiError] {
  if max_bytes < 0L || max_files < 0 {
    return Err(@spi.InvalidArgument("cache limits must be >= 0"))
  }
  Ok({ ..self, max_cache_bytes: max_bytes, max_cache_files: max_files, })
}

///|
/// The per-command wall-clock cap in milliseconds.
pub fn RemoteGitConfig::command_timeout_ms(self : RemoteGitConfig) -> Int32 {
  self.command_timeout_ms
}

///|
/// The cache byte cap (`0` = unlimited).
pub fn RemoteGitConfig::max_cache_bytes(self : RemoteGitConfig) -> Int64 {
  self.max_cache_bytes
}

///|
/// The cache file-count cap (`0` = unlimited).
pub fn RemoteGitConfig::max_cache_files(self : RemoteGitConfig) -> Int32 {
  self.max_cache_files
}

///|
/// Whether plaintext HTTP was explicitly allowed.
pub fn RemoteGitConfig::allows_insecure_http(self : RemoteGitConfig) -> Bool {
  self.allow_insecure_http
}

///|
/// Whether the `file:` protocol was explicitly allowed.
pub fn RemoteGitConfig::allows_file_protocol(self : RemoteGitConfig) -> Bool {
  self.allow_file_protocol
}

///|
/// Resolve the cache root: the explicit override, else
/// `<user cache dir>/moonwiki/git`. Reading the user directories is a boundary
/// operation; a missing home is a classified cache failure, never a panic.
fn resolved_cache_root(self : RemoteGitConfig) -> Result[String, @spi.SpiError] {
  match self.cache_root {
    Some(path) => Ok(trim_trailing_separators(path))
    None =>
      match @local.UserDirs::resolve(None) {
        Ok(dirs) => Ok(dirs.cache_dir() + "/moonwiki/git")
        Err(e) => Err(make_remote_failure(CacheUnavailable, e.message()))
      }
  }
}

///|
/// Every memory-only secret this configuration carries. Used only to scrub
/// child diagnostics; never logged and never put in a cache key.
fn secret_values(self : RemoteGitConfig) -> Array[String] {
  let secrets : Array[String] = []
  match self.credential {
    Some(credential) => secrets.push(credential.secret)
    None => ()
  }
  match self.proxy_password {
    Some(password) => secrets.push(password)
    None => ()
  }
  secrets
}

// ---------------------------------------------------------------------------
// URL / cache path helpers
// ---------------------------------------------------------------------------

///|
/// Remote URL schemes accepted by this adapter.
priv enum RemoteScheme {
  Https
  Http
  File
}

///|
/// Validate a remote URL against the protocol whitelist and the trusted
/// plaintext/file switches. Rejected input never triggers a command.
fn validate_remote_url(
  url : String,
  config : RemoteGitConfig,
) -> Result[RemoteScheme, @spi.SpiError] {
  if url.length() == 0 {
    return Err(@spi.InvalidSource("url is empty"))
  }
  if url.length() > MAX_CONFIG_VALUE {
    return Err(@spi.InvalidSource("url is longer than 2048 characters"))
  }
  if has_control_or_nul(url) {
    return Err(@spi.InvalidSource("url contains a control character"))
  }
  let mut i = 0
  while i < url.length() {
    if url.at(i).to_int() <= 32 {
      return Err(@spi.InvalidSource("url contains whitespace"))
    }
    i = i + 1
  }
  if url.contains_char('?') || url.contains_char('#') {
    return Err(
      @spi.InvalidSource(
        "remote url must not contain a query string or fragment",
      ),
    )
  }
  let lowered = url.to_lower()
  let scheme = if lowered.has_prefix("https://") {
    Https
  } else if lowered.has_prefix("http://") {
    Http
  } else if lowered.has_prefix("file://") {
    File
  } else {
    return Err(
      make_remote_failure(
        ProtocolRejected,
        "unsupported url scheme (only https, and explicitly enabled http/file, are allowed)",
      ),
    )
  }
  let after_scheme = match url.find("://") {
    Some(index) => url[index + 3:].to_owned()
    None => return Err(@spi.InvalidSource("url has no scheme separator"))
  }
  match scheme {
    Https | Http => {
      let mut authority_end = 0
      while authority_end < after_scheme.length() {
        let c = after_scheme.at(authority_end)
        if c == '/' || c == '?' || c == '#' {
          break
        }
        authority_end = authority_end + 1
      }
      let authority = after_scheme[:authority_end].to_owned()
      if authority.length() == 0 {
        return Err(@spi.InvalidSource("url has no host"))
      }
      if authority.contains_char('@') {
        return Err(
          @spi.InvalidSource(
            "url must not contain userinfo; supply the credential out of band",
          ),
        )
      }
    }
    File =>
      if after_scheme.length() <= 1 {
        return Err(@spi.InvalidSource("file url has no path"))
      }
  }
  match scheme {
    Http =>
      if !config.allow_insecure_http {
        return Err(
          make_remote_failure(
            ProtocolRejected,
            "plaintext HTTP remote is disabled; enable it explicitly to opt in",
          ),
        )
      }
    File =>
      if !config.allow_file_protocol {
        return Err(
          make_remote_failure(
            ProtocolRejected,
            "file protocol is disabled for remote sources",
          ),
        )
      }
    Https => ()
  }
  Ok(scheme)
}

///|
/// The `GIT_ALLOW_PROTOCOL` allow-list for this configuration (colon
/// separated). It is injected into the child environment, not `argv`.
fn allowed_protocols(config : RemoteGitConfig) -> String {
  let mut list = "https"
  if config.allow_insecure_http {
    list = list + ":http"
  }
  if config.allow_file_protocol {
    list = list + ":file"
  }
  list
}

///|
/// A stable, non-cryptographic per-URL cache key.
///
/// Two different 31-based rolling hashes (forward and reversed) keep accidental
/// collisions unlikely; this is an identity marker, not a security hash (the
/// cache directory is user-owned and re-validated with `rev-parse` before use).
fn cache_key(url : String) -> String {
  let mut forward : Int32 = 7
  let mut backward : Int32 = 13
  let mut i = 0
  while i < url.length() {
    forward = (forward * 31 + url.at(i).to_int()) % 1000000007
    backward = (backward * 31 + url.at(url.length() - 1 - i).to_int()) %
      1000000007
    i = i + 1
  }
  "g" + forward.to_string() + "-" + backward.to_string()
}

///|
/// A filesystem-safe, bounded repository display name derived from the URL's
/// last path segment (never used for security decisions, only readability).
fn cache_repo_name(url : String) -> String {
  let mut rest = url
  match url.find("://") {
    Some(index) => rest = url[index + 3:].to_owned()
    None => ()
  }
  let mut end = rest.length()
  while end > 0 {
    let c = rest.at(end - 1)
    if c == '/' {
      end = end - 1
    } else {
      break
    }
  }
  rest = rest[:end].to_owned()
  let mut last_slash = -1
  let mut k = 0
  while k < rest.length() {
    if rest.at(k) == '/' {
      last_slash = k
    }
    k = k + 1
  }
  let segment = if last_slash >= 0 {
    rest[last_slash + 1:].to_owned()
  } else {
    rest
  }
  let mut sanitized = ""
  for c in segment {
    let code = c.to_int()
    let keep = (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      code == 45 ||
      code == 46 ||
      code == 95
    if keep {
      sanitized = sanitized + c.to_string()
    } else {
      sanitized = sanitized + "_"
    }
  }
  if sanitized.has_suffix(".git") {
    sanitized = sanitized[:sanitized.length() - 4].to_owned()
  }
  // A segment is never allowed to look like a traversal component, even when
  // it is only reachable inside the sanitized name.
  while sanitized.contains("..") {
    sanitized = sanitized.replace_all(old="..", new="__")
  }
  while sanitized.length() > 0 && sanitized.at(0) == 46 {
    sanitized = sanitized[1:].to_owned()
  }
  if sanitized.length() > 32 {
    sanitized = sanitized[:32].to_owned()
  }
  if sanitized.length() == 0 {
    "repo"
  } else {
    sanitized
  }
}

///|
/// Derive the per-repository bare cache directory under `cache_root`.
///
/// The result is always `<cache_root>/repos/<name>-<key>`: `name` is a bounded
/// sanitized display name (no separators, no `..`), `key` is a fixed-shape hash
/// of the whole URL. The relative part is additionally checked with
/// `platform/local`'s portable path validator, so a crafted URL can never
/// escape the cache root.
pub fn remote_cache_path(
  cache_root : String,
  url : String,
) -> Result[String, @spi.SpiError] {
  if cache_root.length() == 0 {
    return Err(@spi.InvalidArgument("cache root is empty"))
  }
  if has_control_or_nul(cache_root) {
    return Err(@spi.InvalidArgument("cache root contains a control character"))
  }
  if url.length() == 0 {
    return Err(@spi.InvalidSource("url is empty"))
  }
  let relative = "repos/" + cache_repo_name(url) + "-" + cache_key(url)
  if !@local.is_safe_relative(relative) {
    return Err(
      make_remote_failure(
        CacheUnavailable,
        "derived cache path is not a safe relative path",
      ),
    )
  }
  Ok(trim_trailing_separators(cache_root) + "/" + relative)
}

///|
/// Strip trailing path separators (both `/` and `\`) except for a root.
fn trim_trailing_separators(path : String) -> String {
  let mut end = path.length()
  while end > 1 {
    let c = path.at(end - 1)
    if c == '/' || c == '\\' {
      end = end - 1
    } else {
      break
    }
  }
  if end == path.length() {
    path
  } else {
    path[:end].to_owned()
  }
}

///|
/// `true` for a non-empty path without NUL / control characters.
fn is_clean_path(path : String) -> Bool {
  if path.length() == 0 || path.length() > MAX_CONFIG_VALUE {
    return false
  }
  !has_control_or_nul(path)
}

///|
/// Validate an absolute HTTP(S) proxy URL without userinfo.
fn validate_proxy_url(url : String) -> Result[Unit, @spi.SpiError] {
  if !is_clean_path(url) {
    return Err(@spi.InvalidArgument("proxy URL is empty or too long"))
  }
  let lowered = url.to_lower()
  let rest = if lowered.has_prefix("https://") {
    url[8:].to_owned()
  } else if lowered.has_prefix("http://") {
    url[7:].to_owned()
  } else {
    return Err(@spi.InvalidArgument("proxy URL must start with http(s)://"))
  }
  let mut end = 0
  while end < rest.length() {
    let c = rest.at(end)
    if c == '/' || c == '?' || c == '#' {
      break
    }
    end = end + 1
  }
  if end == 0 {
    return Err(@spi.InvalidArgument("proxy URL has no host"))
  }
  let authority = rest[:end].to_owned()
  if authority.contains_char('@') {
    return Err(
      @spi.InvalidArgument(
        "proxy URL must not contain userinfo; use with_proxy_credentials",
      ),
    )
  }
  Ok(())
}

///|
/// `true` for characters that can travel inside URL userinfo without
/// percent-encoding ambiguity (`:` `/` `?` `#` `@` and whitespace rejected).
fn is_url_userinfo_text(text : String) -> Bool {
  let mut i = 0
  while i < text.length() {
    let c = text.at(i).to_int()
    if c <= 32 || c == 127 {
      return false
    }
    if c == 64 || c == 58 || c == 47 || c == 63 || c == 35 || c == 37 {
      return false
    }
    i = i + 1
  }
  true
}

// ---------------------------------------------------------------------------
// Askpass semantics
// ---------------------------------------------------------------------------

///|
/// Environment variable the askpass helper reads the credential user name from.
pub const REMOTE_ASKPASS_USERNAME_ENV : String = "MOONWIKI_GIT_USERNAME"

///|
/// Environment variable the askpass helper reads the credential secret from.
/// The value only ever exists in the git child's environment.
pub const REMOTE_ASKPASS_SECRET_ENV : String = "MOONWIKI_GIT_SECRET"

///|
/// Askpass helper file name inside the per-run private directory.
#cfg(platform="windows")
fn askpass_file_name() -> String {
  "askpass.cmd"
}

///|
/// Askpass helper file name inside the per-run private directory.
#cfg(not(platform="windows"))
fn askpass_file_name() -> String {
  "askpass.sh"
}

///|
/// Source of the askpass helper (Windows `cmd` batch).
///
/// The helper contains **no secret**: it reads `MOONWIKI_GIT_USERNAME` /
/// `MOONWIKI_GIT_SECRET` from the git child's environment, answers the
/// username/password prompt, and exits 1 when the expected variable is absent
/// (which git reports as an authentication failure).
#cfg(platform="windows")
pub fn remote_askpass_script_source() -> String {
  "@echo off\r\n" +
  "setlocal EnableExtensions\r\n" +
  "echo %~1 | findstr /I /C:\"sername\" >nul\r\n" +
  "if errorlevel 1 goto mw_secret\r\n" +
  "if not defined MOONWIKI_GIT_USERNAME exit /b 1\r\n" +
  "echo %MOONWIKI_GIT_USERNAME%\r\n" +
  "goto :eof\r\n" +
  ":mw_secret\r\n" +
  "if not defined MOONWIKI_GIT_SECRET exit /b 1\r\n" +
  "echo %MOONWIKI_GIT_SECRET%\r\n" +
  "goto :eof\r\n"
}

///|
/// Source of the askpass helper (POSIX `sh`). No secret is embedded; the
/// values come from the child environment and an absent variable exits 1.
#cfg(not(platform="windows"))
pub fn remote_askpass_script_source() -> String {
  "#!/bin/sh\n" +
  "case \"$1\" in\n" +
  "  *sername*)\n" +
  "    if [ -n \"${MOONWIKI_GIT_USERNAME-}\" ]; then printf '%s\\n' \"$MOONWIKI_GIT_USERNAME\"; else exit 1; fi\n" +
  "    ;;\n" +
  "  *)\n" +
  "    if [ -n \"${MOONWIKI_GIT_SECRET-}\" ]; then printf '%s\\n' \"$MOONWIKI_GIT_SECRET\"; else exit 1; fi\n" +
  "    ;;\n" +
  "esac\n"
}

// ---------------------------------------------------------------------------
// Child environment for remote commands
// ---------------------------------------------------------------------------

///|
/// Build the child-environment policy for one remote prepare: the hardened
/// remote base policy plus this configuration's protocol/proxy/CA/askpass
/// values.
///
/// Secrets (`MOONWIKI_GIT_SECRET`, the proxy password inside the proxy URL)
/// enter through the environment override list only; callers must never print
/// or persist this policy.
fn build_remote_env(
  config : RemoteGitConfig,
  empty_config_path : String,
  askpass_path : String?,
) -> Result[GitEnvPolicy, @spi.SpiError] {
  let overrides : Array[String] = []
  overrides.push("GIT_CONFIG_GLOBAL=" + empty_config_path)
  overrides.push("GIT_CONFIG_SYSTEM=" + empty_config_path)
  overrides.push("GIT_ALLOW_PROTOCOL=" + allowed_protocols(config))
  match askpass_path {
    Some(path) => overrides.push("GIT_ASKPASS=" + path)
    None => ()
  }
  match config.credential {
    Some(credential) => {
      overrides.push(REMOTE_ASKPASS_USERNAME_ENV + "=" + credential.username)
      overrides.push(REMOTE_ASKPASS_SECRET_ENV + "=" + credential.secret)
    }
    None => ()
  }
  match config.ca_bundle {
    Some(path) => overrides.push("GIT_SSL_CAINFO=" + path)
    None => ()
  }
  match config.proxy_url {
    Some(proxy_url) => {
      let authenticated = proxy_url_with_credentials(
        proxy_url,
        config.proxy_username,
        config.proxy_password,
      )
      overrides.push("https_proxy=" + authenticated)
      overrides.push("http_proxy=" + authenticated)
      overrides.push("all_proxy=" + authenticated)
    }
    None => ()
  }
  match config.no_proxy {
    Some(hosts) => overrides.push("no_proxy=" + hosts)
    None => ()
  }
  git_remote_environment_policy().with_overrides(overrides)
}

///|
/// Insert in-memory proxy credentials into the proxy URL used for the child
/// environment. The value is only ever an environment variable value; it is
/// never put on a command line and never stored in a cache key.
fn proxy_url_with_credentials(
  proxy_url : String,
  username : String?,
  password : String?,
) -> String {
  match (username, password) {
    (Some(user), Some(secret)) =>
      match proxy_url.find("://") {
        Some(index) =>
          proxy_url[:index + 3].to_owned() +
          user +
          ":" +
          secret +
          "@" +
          proxy_url[index + 3:].to_owned()
        None => proxy_url
      }
    _ => proxy_url
  }
}
