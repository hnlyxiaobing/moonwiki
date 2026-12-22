// platform/local: synchronous HTTP/TLS client with proxy/CA wiring, plus the
// provider-failure classification hooks shared by the real model and embedding
// adapters (M2 batch A, task-1).
//
// Why synchronous: `api:spi@v2` freezes `ModelProvider.complete` and
// `EmbeddingProvider.embed` as synchronous methods, so the network client must
// return from a plain synchronous function. Internally the client is
// asynchronous (`moonbitlang/core/async/http`); `send_http` bridges the async
// implementation into synchronous code with `@async.run_async_main` and a
// `Ref` result slot. The bridge MUST only be entered from a synchronous
// context: the bundled async runtime owns one event loop per process, so a
// call from inside an existing async context is a programming error. All
// production adapters call it from their synchronous SPI methods.
//
// Contract with the adapter tasks (task-2..7) and the runner (task-9):
//   * `send_http` NEVER retries. It performs exactly one HTTP exchange. The
//     retry decision belongs to `app/runner` (architecture 鎼?.1).
//   * Failures are classified with `RetryClass`. Adapters put
//     `HttpError::provider_message()` (or `encode_provider_failure(...)`) into
//     `SpiError::Provider(String)`; the runner parses the first three
//     `|`-separated segments.
//   * Encoding: `<class>|<http_status>|<retry_after_ms>|<redacted_detail>`
//     on a single line. `http_status` is `0` when no HTTP response exists;
//     `retry_after_ms` is `0` when the server did not send a usable
//     `Retry-After`.
//   * Credentials (Authorization values, proxy passwords, API keys) never
//     appear in a URL, an error string, `describe` output or derived `Debug`:
//     this module never embeds request headers or response bodies in errors.
//
// Trust boundary (architecture 鎼?.1 / 鎼?.2): `base_url`, proxy, CA bundle and
// timeouts come only from an already-validated `NetworkConfig` built from
// user-level trusted configuration. A request may target the same origin as
// the configured base URL only; user info in URLs is rejected; TLS always uses
// the system root store or an explicit custom PEM bundle, never
// `NoVerification`.

///|
/// The HTTP methods supported by [`send_http`].
///
/// The model/embedding adapters only ever need `GET` and `POST`, so the
/// surface is deliberately kept this small.
#derive(Eq, Debug)
pub(all) enum HttpMethod {
  Get
  Post
}

///|
/// Map a [`HttpMethod`] to the client-library request method.
fn HttpMethod::request_method(self : HttpMethod) -> @http.RequestMethod {
  match self {
    Get => @http.RequestMethod::Get
    Post => @http.RequestMethod::Post
  }
}

///|
/// The lowercase name of a request method (for `describe`).
fn HttpMethod::name(self : HttpMethod) -> String {
  match self {
    Get => "GET"
    Post => "POST"
  }
}

///|
/// A single, fully specified HTTP request.
///
/// Construct with [`HttpRequest::make`], which validates the URL, headers and
/// body up front and returns [`HttpError::InvalidConfig`] on any violation
/// (expected failures use `Result`, never panic). The constructor rejects a
/// URL that embeds user info (`user:password@host`); credentials must be
/// supplied through in-memory headers instead.
///
/// This type intentionally does not derive `Debug`: its headers may carry
/// `Authorization` / `x-api-key` values, which must never be printed. Use
/// [`HttpRequest::describe`] for log-safe diagnostics.
pub struct HttpRequest {
  priv http_method : HttpMethod
  priv url : String
  priv headers : Array[(String, String)]
  priv body : String?
}

///|
/// Build and validate a request.
///
/// `url` must be an absolute `http://` / `https://` URL with a host, no user
/// info and no fragment. Header names must be valid HTTP field names and are
/// matched case-insensitively; the client-owned hop-by-hop headers (`Host`,
/// `Content-Length`, `Transfer-Encoding`, `Accept-Encoding`) are rejected so a
/// caller can never desynchronise framing. `GET` requests must not carry a
/// body.
pub fn HttpRequest::make(
  http_method : HttpMethod,
  url : String,
  headers? : Array[(String, String)],
  body? : String,
) -> Result[HttpRequest, HttpError] {
  let headers = headers.unwrap_or([])
  match request_url_target(url) {
    Ok(_) => ()
    Err(reason) => return Err(InvalidConfig(reason))
  }
  match validate_headers(headers) {
    Ok(_) => ()
    Err(reason) => return Err(InvalidConfig(reason))
  }
  if http_method is Get && body is Some(_) {
    return Err(InvalidConfig("GET requests must not carry a request body"))
  }
  // Re-create the method value so the request owns a normalised copy at the
  // configuration trust boundary (this is also the only in-package
  // construction site of both variants).
  let http_method = match http_method {
    Get => Get
    Post => Post
  }
  Ok({ http_method, url, headers, body, })
}

///|
/// The request method.
pub fn HttpRequest::http_method(self : HttpRequest) -> HttpMethod {
  self.http_method
}

///|
/// The absolute request URL (never contains credentials: rejected at build).
pub fn HttpRequest::url(self : HttpRequest) -> String {
  self.url
}

///|
/// The request headers, in insertion order.
pub fn HttpRequest::headers(self : HttpRequest) -> ArrayView[(String, String)] {
  self.headers
}

///|
/// The request body, if any.
pub fn HttpRequest::body(self : HttpRequest) -> String? {
  self.body
}

///|
/// A log-safe description: method, origin + path (the query string is dropped
/// so a misplaced credential cannot be logged), header *names* only and the
/// body length. Header values are never rendered.
pub fn HttpRequest::describe(self : HttpRequest) -> String {
  let (origin, path) = match request_url_target(self.url) {
    Ok(target) => target
    Err(_) => ("<invalid>", "")
  }
  let path = match path.split_once("?") {
    Some((head, _query)) => head.to_owned()
    None => path
  }
  let header_names = StringBuilder()
  for index, entry in self.headers {
    let (name, _value) = entry
    if index > 0 {
      header_names.write_string(",")
    }
    header_names.write_string(name.to_lower())
  }
  let body_length = match self.body {
    Some(body) => body.length()
    None => 0
  }
  self.http_method.name() +
  " " +
  origin +
  path +
  " headers=[" +
  header_names.to_string() +
  "] body_len=" +
  body_length.to_string()
}

///|
/// A received HTTP response.
///
/// The response is returned for every status code, including `4xx`/`5xx`:
/// classifying the status is the adapter's job (`classify_status`) so the
/// retry class can carry the HTTP status and `Retry-After`. This type
/// intentionally does not derive `Debug` (a body may echo server-side data);
/// use [`HttpResponse::describe`] for log-safe diagnostics.
pub struct HttpResponse {
  priv status : Int32
  priv headers : Array[(String, String)]
  priv body : String
}

///|
/// Build a response value.
///
/// Primarily useful for L0 fixtures and for adapters that need to render a
/// failure from an already-received response; the network path builds
/// responses from the wire.
pub fn HttpResponse::make(
  status : Int32,
  headers : Array[(String, String)],
  body : String,
) -> HttpResponse {
  { status, headers, body, }
}

///|
/// The numeric HTTP status code.
pub fn HttpResponse::status(self : HttpResponse) -> Int32 {
  self.status
}

///|
/// The response headers, sorted by case-insensitive header name for
/// deterministic output.
pub fn HttpResponse::headers(
  self : HttpResponse,
) -> ArrayView[(String, String)] {
  self.headers
}

///|
/// The response body decoded as UTF-8 (lossy on invalid sequences).
pub fn HttpResponse::body(self : HttpResponse) -> String {
  self.body
}

///|
/// Case-insensitive header lookup.
pub fn HttpResponse::header(self : HttpResponse, name : String) -> String? {
  for entry in self.headers {
    let (key, value) = entry
    if key.equal_ignore_ascii_case(name) {
      return Some(value)
    }
  }
  None
}

///|
/// Whether the status is a 2xx success.
pub fn HttpResponse::is_success(self : HttpResponse) -> Bool {
  self.status >= 200 && self.status <= 299
}

///|
/// The server-requested retry delay in milliseconds, or `0`.
///
/// Only the delta-seconds form of `Retry-After` is honoured (rounded to whole
/// seconds, multiplied by 1000 and capped at 60 000 ms). An HTTP-date value is
/// reported as `0`, in which case the runner falls back to its exponential
/// backoff. This honours architecture 鎼?.1 ("respect Retry-After") without
/// trusting an unbounded server-supplied delay.
pub fn HttpResponse::retry_after_ms(self : HttpResponse) -> Int32 {
  match self.header("retry-after") {
    Some(value) => parse_retry_after_ms(value)
    None => 0
  }
}

///|
/// A log-safe description: status, header count and body length. Neither
/// header values nor body content are rendered.
pub fn HttpResponse::describe(self : HttpResponse) -> String {
  "HTTP " +
  self.status.to_string() +
  " headers=" +
  self.headers.length().to_string() +
  " body_len=" +
  self.body.length().to_string()
}

///|
/// A single HTTP exchange error.
///
/// Every variant carries a deliberately redacted detail string: it never
/// includes request headers, credentials, or full URLs. Expected failures use
/// `Result`; nothing in this module panics or aborts.
#derive(Eq, Debug)
pub(all) enum HttpError {
  /// The exchange exceeded `NetworkConfig::timeout_ms` (value in ms).
  Timeout(Int32)
  /// The connect/TLS phase exceeded the shorter connect timeout (value in ms).
  ConnectTimeout(Int32)
  /// A TCP/OS transport failure (connection refused, reset, DNS, ...).
  Transport(String)
  /// A TLS trust/handshake/stream failure.
  Tls(String)
  /// A malformed HTTP response (protocol violation).
  Protocol(String)
  /// The request or configuration is invalid; no network I/O was attempted.
  InvalidConfig(String)
  /// The exchange was cancelled through the caller's cancellation token.
  Cancelled
  /// The response body could not be read completely.
  BodyRead(String)
}

///|
/// Human-readable, log-safe diagnostic for the error.
pub fn HttpError::message(self : HttpError) -> String {
  match self {
    Timeout(ms) => "request timed out after " + ms.to_string() + " ms"
    ConnectTimeout(ms) => "connection timed out after " + ms.to_string() + " ms"
    Transport(detail) => "transport error: " + detail
    Tls(detail) => "TLS error: " + detail
    Protocol(detail) => "HTTP protocol error: " + detail
    InvalidConfig(detail) => "invalid HTTP configuration: " + detail
    Cancelled => "request cancelled"
    BodyRead(detail) => "response body read error: " + detail
  }
}

///|
/// The retry classification of a failed exchange.
///
/// This enum is the cross-batch integration contract: adapters encode it into
/// `SpiError::Provider` and the runner (task-9) maps it to a retry decision.
/// Only `retryable_*` classes may be retried (architecture 鎼?.1).
#derive(Eq, Debug)
pub(all) enum RetryClass {
  RetryableRateLimit
  RetryableServer
  RetryableTimeout
  FatalAuth
  FatalRequest
  FatalConfig
  FatalProtocol
  FatalTransport
  FatalUnknown
}

///|
/// Whether the runner may retry this class.
pub fn RetryClass::is_retryable(self : RetryClass) -> Bool {
  match self {
    RetryableRateLimit | RetryableServer | RetryableTimeout => true
    FatalAuth
    | FatalRequest
    | FatalConfig
    | FatalProtocol
    | FatalTransport
    | FatalUnknown => false
  }
}

///|
/// The stable token used in the `SpiError::Provider` encoding.
///
/// Tokens are frozen: `retryable_rate_limit`, `retryable_server`,
/// `retryable_timeout`, `fatal_auth`, `fatal_request`, `fatal_config`,
/// `fatal_protocol`, `fatal_transport`, `fatal_unknown`.
pub fn RetryClass::token(self : RetryClass) -> String {
  match self {
    RetryableRateLimit => "retryable_rate_limit"
    RetryableServer => "retryable_server"
    RetryableTimeout => "retryable_timeout"
    FatalAuth => "fatal_auth"
    FatalRequest => "fatal_request"
    FatalConfig => "fatal_config"
    FatalProtocol => "fatal_protocol"
    FatalTransport => "fatal_transport"
    FatalUnknown => "fatal_unknown"
  }
}

///|
/// Classify an HTTP status code for retry purposes.
///
/// Frozen mapping:
/// * `401` / `403` 閳?[`RetryClass::FatalAuth`]
/// * `408` 閳?[`RetryClass::RetryableTimeout`]
/// * `429` 閳?[`RetryClass::RetryableRateLimit`]
/// * any other `4xx` 閳?[`RetryClass::FatalRequest`]
/// * `501` 閳?[`RetryClass::FatalProtocol`] (not implemented, retrying cannot help)
/// * any other `5xx` 閳?[`RetryClass::RetryableServer`]
/// * `1xx` / `2xx` / `3xx` and anything outside `100..=599` 閳?///   [`RetryClass::FatalUnknown`]: those are not failure statuses, so an
///   adapter must not call `classify_status` on a success response.
pub fn classify_status(status : Int32) -> RetryClass {
  if status == 401 || status == 403 {
    return FatalAuth
  }
  if status == 408 {
    return RetryableTimeout
  }
  if status == 429 {
    return RetryableRateLimit
  }
  if status >= 400 && status <= 499 {
    return FatalRequest
  }
  if status == 501 {
    return FatalProtocol
  }
  if status >= 500 && status <= 599 {
    return RetryableServer
  }
  FatalUnknown
}

///|
/// Map a failed exchange onto its retry classification.
pub fn HttpError::retry_class(self : HttpError) -> RetryClass {
  match self {
    Timeout(_) => RetryableTimeout
    ConnectTimeout(_) => RetryableTimeout
    Transport(_) => FatalTransport
    Tls(_) => FatalTransport
    Protocol(_) => FatalProtocol
    InvalidConfig(_) => FatalConfig
    // Cancellation is never retried. The adapter should map this case to
    // `SpiError::Cancelled`; the encoded fallback is a non-retryable class.
    Cancelled => FatalUnknown
    BodyRead(_) => FatalTransport
  }
}

///|
/// Encode a provider failure for `SpiError::Provider(String)`.
///
/// The result is exactly one line:
///
/// ```text
/// <class>|<http_status>|<retry_after_ms>|<redacted_detail>
/// ```
///
/// `http_status` and `retry_after_ms` are clamped to `>= 0`. `detail` is
/// sanitized defensively: control characters (including newlines) become
/// spaces, `|` becomes `/` (so the first three segments always parse) and the
/// text is truncated to 200 characters. The caller still owns secret
/// redaction: never pass request headers, credentials or full URLs as
/// `detail`.
pub fn encode_provider_failure(
  class : RetryClass,
  http_status : Int32,
  retry_after_ms : Int32,
  detail : String,
) -> String {
  let status = if http_status < 0 { 0 } else { http_status }
  let retry_after = if retry_after_ms < 0 { 0 } else { retry_after_ms }
  class.token() +
  "|" +
  status.to_string() +
  "|" +
  retry_after.to_string() +
  "|" +
  sanitize_detail(detail)
}

///|
/// The `SpiError::Provider` message for a failed exchange, using
/// [`encode_provider_failure`] with no HTTP status and no `Retry-After`.
///
/// The detail text is built by this module from redacted fragments only.
pub fn HttpError::provider_message(self : HttpError) -> String {
  encode_provider_failure(self.retry_class(), 0, 0, self.message())
}

///|
/// Preformatted sanitized detail for error messages and the provider-failure
/// encoding: strips control characters, replaces `|` with `/` and truncates to
/// 200 characters (so the value stays one printable line).
fn sanitize_detail(detail : String) -> String {
  let builder = StringBuilder()
  let mut written = 0
  let mut truncated = false
  for c in detail {
    let code = c.to_int()
    if written >= 200 {
      truncated = true
      break
    }
    if code < 0x20 || code == 0x7f {
      builder.write_char(' ')
    } else if c == '|' {
      builder.write_char('/')
    } else {
      builder.write_char(c)
    }
    written = written + 1
  }
  if truncated {
    builder.write_string("...")
  }
  builder.to_string()
}

///|
/// Sleep for `ms` milliseconds from a synchronous context.
///
/// Bridges `@async.sleep` through the same one-shot event loop as
/// [`send_http`]; `app/runner` uses it as the injected retry backoff. Negative
/// values sleep for 0 ms. Like `send_http`, it must only be called from a
/// synchronous context.
pub fn sleep_blocking(ms : Int32) -> Unit {
  let delay = if ms < 0 { 0 } else { ms }
  @async.run_async_main(async fn() { @async.sleep(delay) })
}

///|
/// Perform one synchronous HTTP exchange.
///
/// * `config` supplies the timeout, proxy and CA bundle. The request URL must
///   share the configured base URL origin.
/// * `is_cancelled` is polled roughly every 100 ms while the exchange is in
///   flight; when it returns `true` the exchange is cancelled and
///   [`HttpError::Cancelled`] is returned.
/// * Exactly one attempt is made: this function NEVER retries.
///
/// The synchronous SPI methods (`complete` / `embed`) are the production
/// callers. Do not call this from inside an async context (the bundled runtime
/// allows one event loop per process; the bridge creates its own).
pub fn send_http(
  config : NetworkConfig,
  request : HttpRequest,
  is_cancelled : (() -> Bool)?,
) -> Result[HttpResponse, HttpError] {
  let outcome : Ref[Result[HttpResponse, HttpError]?] = Ref(None)
  @async.run_async_main(async fn() {
    outcome.val = Some(send_http_async(config, request, is_cancelled))
  })
  match outcome.val {
    Some(result) => result
    None => Err(Cancelled)
  }
}

///|
/// The asynchronous core of [`send_http`] (one attempt, no retries).
///
/// `send_http` and the L0 loopback fixtures share this single code path;
/// fixtures run it inside one event loop together with a loopback server,
/// which is the only way to exercise a live HTTP exchange in-process because
/// the runtime allows exactly one event loop per process.
async fn send_http_async(
  config : NetworkConfig,
  request : HttpRequest,
  is_cancelled : (() -> Bool)?,
) -> Result[HttpResponse, HttpError] {
  match is_cancelled {
    Some(token) => if token() { return Err(Cancelled) }
    None => ()
  }
  let plan = match prepare_plan(config, request) {
    Ok(plan) => plan
    Err(error) => return Err(error)
  }
  match
    @async.handle_cancellation(async fn() { execute_plan(plan, is_cancelled) }) {
    Some(result) => result
    None => Err(Cancelled)
  }
}

// ---------------------------------------------------------------------------
// Internal implementation
// ---------------------------------------------------------------------------

///|
/// A fully validated request plan: everything the async transport needs, with
/// no credentials outside the in-memory `headers` map.
priv struct RequestPlan {
  origin : String
  path : String
  is_https : Bool
  http_method : @http.RequestMethod
  headers : @http.Headers
  body : String?
  proxy : @http.Proxy?
  trust : @tls.TrustedRoot
  timeout_ms : Int32
  connect_timeout_ms : Int32
}

///|
/// Validate the request against the trusted configuration and build the
/// transport plan. Pure and synchronous: no network I/O happens here.
fn prepare_plan(
  config : NetworkConfig,
  request : HttpRequest,
) -> Result[RequestPlan, HttpError] {
  let (origin, path) = match request_url_target(request.url()) {
    Ok(target) => target
    Err(reason) => return Err(InvalidConfig(reason))
  }
  let (base_origin, _base_path) = match request_url_target(config.base_url()) {
    Ok(target) => target
    Err(_) => return Err(InvalidConfig("configured base URL is not absolute"))
  }
  if !origin.equal_ignore_ascii_case(base_origin) {
    return Err(
      InvalidConfig(
        "request URL origin does not match the configured base URL origin",
      ),
    )
  }
  match validate_headers(request.headers()) {
    Ok(_) => ()
    Err(reason) => return Err(InvalidConfig(reason))
  }
  if request.http_method() is Get && request.body() is Some(_) {
    return Err(InvalidConfig("GET requests must not carry a request body"))
  }
  let headers : @http.Headers = Map([])
  for entry in request.headers() {
    let (name, value) = entry
    headers[@http.CaseInsensitiveString(name)] = value
  }
  // The HTTP client library owns `Host`, `Content-Length`,
  // `Transfer-Encoding` and `Accept-Encoding`; they are rejected during
  // validation so framing can never be desynchronised by a caller.
  let proxy = match config.proxy() {
    Some(url) =>
      Some(
        @http.Proxy::Proxy(
          url,
          username?=proxy_username_view(config.proxy_username()),
          password?=proxy_username_view(config.proxy_password()),
        ),
      )
    None => None
  }
  let trust = match config.ca_bundle() {
    Some(path) => @tls.TrustedRoot::CustomPemFile(path)
    // Production must verify certificates. `NoVerification` is never used.
    None => @tls.TrustedRoot::SystemRoot
  }
  Ok({
    origin,
    path,
    is_https: origin.to_lower().has_prefix("https://"),
    http_method: request.http_method().request_method(),
    headers,
    body: request.body(),
    proxy,
    trust,
    timeout_ms: config.timeout_ms(),
    connect_timeout_ms: config.connect_timeout_ms(),
  })
}

///|
/// Convert an optional in-memory proxy credential to the view type expected by
/// the client library (never copied into a URL).
fn proxy_username_view(value : String?) -> StringView? {
  match value {
    Some(value) => Some(value[:])
    None => None
  }
}

///|
/// Run the plan with the configured timeout and the cancellation race.
async fn execute_plan(
  plan : RequestPlan,
  is_cancelled : (() -> Bool)?,
) -> Result[HttpResponse, HttpError] {
  let outcome : Ref[Result[HttpResponse, HttpError]?] = Ref(None)
  let _handle = @async.handle_cancellation(async fn() {
    @async.with_task_group(async fn(group) {
      match is_cancelled {
        Some(token) =>
          group.spawn_bg(no_wait=true, async fn() {
            while !token() {
              @async.sleep(100)
            }
            group.return_immediately()
          })
        None => ()
      }
      outcome.val = Some(attempt_with_timeout(plan))
    })
  })
  match outcome.val {
    Some(result) => result
    None => Err(Cancelled)
  }
}

///|
/// Perform exactly one exchange under two layered deadlines: a shorter
/// connect/TLS phase (`connect_timeout_ms`, capped by the response timeout)
/// followed by the response/header/body deadline (`timeout_ms`). Each timeout
/// cancels the in-flight work and surfaces as [`HttpError::ConnectTimeout`] or
/// [`HttpError::Timeout`] so the caller can tell an unreachable endpoint from a
/// slow generation.
async fn attempt_with_timeout(
  plan : RequestPlan,
) -> Result[HttpResponse, HttpError] {
  let connect_ms = if plan.connect_timeout_ms > 0 &&
    plan.connect_timeout_ms < plan.timeout_ms {
    plan.connect_timeout_ms
  } else {
    plan.timeout_ms
  }
  let connected = @async.with_timeout(connect_ms, async fn() {
    connect_client(plan)
  }) catch {
    @async.TimeoutError => return Err(ConnectTimeout(connect_ms))
    err =>
      return Err(
        Transport(
          "request failed unexpectedly: " + sanitize_detail(err.to_string()),
        ),
      )
  }
  let client = match connected {
    Ok(client) => client
    Err(error) => return Err(error)
  }
  defer client.close()
  @async.with_timeout(plan.timeout_ms, async fn() {
    perform_exchange(plan, client)
  }) catch {
    @async.TimeoutError => Err(Timeout(plan.timeout_ms))
    err =>
      Err(
        Transport(
          "request failed unexpectedly: " + sanitize_detail(err.to_string()),
        ),
      )
  }
}

///|
/// Connect (TCP + TLS handshake) under the connect deadline. Every failure is
/// mapped onto a redacted [`HttpError`].
async fn connect_client(
  plan : RequestPlan,
) -> Result[@http.ClientConnection, HttpError] {
  let client = @http.ClientConnection(
    plan.origin,
    headers=plan.headers,
    proxy?=plan.proxy,
    trust=plan.trust,
  ) catch {
    @os_error.OsError(kind, ..) => return Err(Transport(transport_reason(kind)))
    err => return Err(connect_reason(plan.is_https, err))
  }
  Ok(client)
}

///|
/// Send headers/body and read the complete response under the response
/// deadline. Every stage maps its failure onto a redacted [`HttpError`].
async fn perform_exchange(
  plan : RequestPlan,
  client : @http.ClientConnection,
) -> Result[HttpResponse, HttpError] {
  client.request(plan.http_method, plan.path) catch {
    _ => return Err(Protocol("could not write the HTTP request headers"))
  }
  match plan.body {
    Some(body) =>
      client.write(@utf8.encode(body)) catch {
        _ => return Err(Transport("could not write the HTTP request body"))
      }
    None => ()
  }
  let response_header = client.end_request() catch {
    @http.BadMessage | @http.NotImplemented =>
      return Err(Protocol("malformed HTTP response headers"))
    @http.HttpVersionNotSupported(_) =>
      return Err(Protocol("unsupported HTTP version in the response"))
    @http.ProxyError(_) => return Err(Transport("proxy CONNECT request failed"))
    @os_error.OsError(kind, ..) => return Err(Transport(transport_reason(kind)))
    err => return Err(read_reason(plan.is_https, "response headers", err))
  }
  let body_bytes = client.read_all() catch {
    err => return Err(body_read_error(plan.is_https, err))
  }
  let headers : Array[(String, String)] = []
  for name, value in response_header.headers {
    headers.push((name.to_string(), value))
  }
  headers.sort_by(fn(first, second) {
    let by_name = first.0.compare_ignore_ascii_case(second.0)
    if by_name != 0 {
      by_name
    } else {
      first.0.compare(second.0)
    }
  })
  Ok(
    HttpResponse::make(
      response_header.code,
      headers,
      @utf8.decode_lossy(body_bytes),
    ),
  )
}

///|
/// Human-readable, OS-independent reason for an OS-level transport failure.
fn transport_reason(kind : @os_error.Kind) -> String {
  match kind {
    @os_error.NotFound => "address not found"
    @os_error.AlreadyExists => "address already in use"
    @os_error.AccessDenied => "permission denied"
    @os_error.NotDirectory => "invalid address"
    @os_error.ConnectionRefused => "connection refused"
    @os_error.OperationNotSupported => "operation not supported"
    @os_error.NotEmpty => "connection not empty"
    _ => "unknown OS error"
  }
}

///|
/// Classify a connection-phase failure. TLS handshakes report their own
/// (non-OS) errors, so an HTTPS failure that is not an OS error is a TLS
/// failure; plain HTTP failures are transport failures.
fn connect_reason(is_https : Bool, err : Error) -> HttpError {
  if is_https {
    Tls("TLS handshake failed: " + sanitize_detail(err.to_string()))
  } else {
    Transport("connection failed: " + sanitize_detail(err.to_string()))
  }
}

///|
/// Classify a header-read-phase failure: framing/EOF problems are protocol
/// errors, transport errors stay transport errors and non-OS errors on HTTPS
/// are TLS stream failures. (The client wraps socket-level failures inside a
/// `ReaderError` transport variant, so the OS/TLS split is approximated from
/// the URL scheme.)
fn read_reason(is_https : Bool, phase : String, err : Error) -> HttpError {
  match err {
    @io.UnexpectedEof =>
      Protocol("connection closed before the " + phase + " was complete")
    @io.LengthLimitExceeded =>
      Protocol("the " + phase + " exceeded the internal length limit")
    @io.MalformedText => Protocol("malformed HTTP " + phase)
    _ =>
      if is_https {
        Tls(
          "TLS failure while reading " +
          phase +
          ": " +
          sanitize_detail(err.to_string()),
        )
      } else {
        Transport(
          "transport failure while reading " +
          phase +
          ": " +
          sanitize_detail(err.to_string()),
        )
      }
  }
}

///|
/// Build a [`HttpError::BodyRead`] for a response-body read failure.
fn body_read_error(is_https : Bool, err : Error) -> HttpError {
  match err {
    @io.UnexpectedEof =>
      BodyRead("connection closed before the response body was complete")
    @io.LengthLimitExceeded =>
      BodyRead("the response body exceeded the internal length limit")
    @io.MalformedText => BodyRead("malformed HTTP response body")
    _ =>
      if is_https {
        BodyRead(
          "TLS failure while reading the response body: " +
          sanitize_detail(err.to_string()),
        )
      } else {
        BodyRead(
          "transport failure while reading the response body: " +
          sanitize_detail(err.to_string()),
        )
      }
  }
}

///|
/// Split an absolute HTTP(S) URL into `(origin, path-with-query)`.
///
/// The origin is `scheme://authority` (what the connection is pinned to); the
/// path always starts with `/` and keeps the query string. Credentials in the
/// authority, fragments, control characters and whitespace are rejected. The
/// rejected URL is never echoed in the error reason (a URL may carry a
/// credential in its query).
fn request_url_target(url : String) -> Result[(String, String), String] {
  if url.length() == 0 {
    return Err("request URL is empty")
  }
  for c in url {
    let code = c.to_int()
    if code <= 0x20 || code == 0x7f {
      return Err("request URL contains whitespace or a control character")
    }
  }
  let lowered = url.to_lower()
  let scheme_length = if lowered.has_prefix("https://") {
    8
  } else if lowered.has_prefix("http://") {
    7
  } else {
    return Err("request URL must start with http:// or https://")
  }
  let rest = url[scheme_length:].to_owned()
  if rest.length() == 0 {
    return Err("request URL has no host")
  }
  let mut end = 0
  while end < rest.length() {
    let c = rest.at(end)
    // '/', '?' and '#' terminate the authority component.
    if c == '/' || c == '?' || c == '#' {
      break
    }
    end = end + 1
  }
  let authority = rest[:end].to_owned()
  if authority.length() == 0 {
    return Err("request URL has no host")
  }
  if authority.contains_char('@') {
    return Err(
      "request URL must not embed credentials; use in-memory headers instead",
    )
  }
  for c in authority {
    if c.to_int() <= 0x20 || c == '\\' {
      return Err("request URL host contains a whitespace or illegal character")
    }
  }
  if authority.has_prefix(":") || authority.has_suffix(":") {
    return Err("request URL has an empty host or port")
  }
  let tail = rest[end:].to_owned()
  if tail.contains_char('#') {
    return Err("request URL must not carry a fragment")
  }
  let path = if tail.length() == 0 {
    "/"
  } else if tail.has_prefix("/") {
    tail
  } else {
    // A query-only tail (`?a=b`) still needs an explicit path.
    "/" + tail
  }
  let origin = url[:scheme_length].to_owned() + authority
  Ok((origin, path))
}

///|
/// Validate request headers.
///
/// Names must be non-empty HTTP tokens; values must not contain control
/// characters. Headers owned by the HTTP client (`Host`, `Content-Length`,
/// `Transfer-Encoding`, `Accept-Encoding`) are rejected rather than silently
/// dropped. Error messages name the offending header family but never its
/// value.
fn validate_headers(
  headers : ArrayView[(String, String)],
) -> Result[Unit, String] {
  for entry in headers {
    let (name, value) = entry
    if name.length() == 0 {
      return Err("request header name is empty")
    }
    for c in name {
      if !is_token_char(c) {
        return Err("request header name contains an illegal character")
      }
    }
    if name.equal_ignore_ascii_case("host") ||
      name.equal_ignore_ascii_case("content-length") ||
      name.equal_ignore_ascii_case("transfer-encoding") ||
      name.equal_ignore_ascii_case("accept-encoding") {
      return Err(
        "request header is owned by the HTTP client and must not be set: " +
        name.to_lower(),
      )
    }
    for c in value {
      let code = c.to_int()
      if (code < 0x20 && c != '\t') || code == 0x7f {
        return Err("request header value contains a control character")
      }
    }
  }
  Ok(())
}

///|
/// Whether `c` is an HTTP token character (RFC 9110 `tchar`).
fn is_token_char(c : Char) -> Bool {
  let code = c.to_int()
  let is_alpha = (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
  let is_digit = code >= 48 && code <= 57
  if is_alpha || is_digit {
    return true
  }
  match c {
    '!'
    | '#'
    | '$'
    | '%'
    | '&'
    | '\''
    | '*'
    | '+'
    | '-'
    | '.'
    | '^'
    | '_'
    | '`'
    | '|'
    | '~' => true
    _ => false
  }
}

///|
/// Parse a `Retry-After` delta-seconds value into milliseconds, capped at
/// 60 000 ms. Non-numeric values (HTTP-date form) yield `0`.
fn parse_retry_after_ms(value : String) -> Int32 {
  let text = value.trim()
  if text.length() == 0 {
    return 0
  }
  let mut seconds : Int64 = 0
  for c in text {
    let code = c.to_int()
    if code < 48 || code > 57 {
      return 0
    }
    seconds = seconds * 10 + (code - 48).to_int64()
    if seconds >= 60 {
      // 60 seconds * 1000 ms already exceeds the 60 000 ms cap.
      return 60000
    }
  }
  (seconds * 1000).to_int()
}
