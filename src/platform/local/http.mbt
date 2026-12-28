///|
#derive(Eq, Debug)
pub(all) enum HttpMethod {
  Get
  Post
}

///|
fn HttpMethod::request_method(self : HttpMethod) -> @http.RequestMethod {
  match self {
    Get => @http.RequestMethod::Get
    Post => @http.RequestMethod::Post
  }
}

///|
fn HttpMethod::name(self : HttpMethod) -> String {
  match self {
    Get => "GET"
    Post => "POST"
  }
}

///|
struct HttpRequest {
  http_method : HttpMethod
  url : String
  headers : Array[(String, String)]
  body : String?
}

///|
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
  let http_method = match http_method {
    Get => Get
    Post => Post
  }
  Ok({ http_method, url, headers, body, })
}

///|
pub fn HttpRequest::http_method(self : HttpRequest) -> HttpMethod {
  self.http_method
}

///|
pub fn HttpRequest::url(self : HttpRequest) -> String {
  self.url
}

///|
pub fn HttpRequest::headers(self : HttpRequest) -> ArrayView[(String, String)] {
  self.headers
}

///|
pub fn HttpRequest::body(self : HttpRequest) -> String? {
  self.body
}

///|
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
struct HttpResponse {
  status : Int32
  headers : Array[(String, String)]
  body : String
}

///|
pub fn HttpResponse::make(
  status : Int32,
  headers : Array[(String, String)],
  body : String,
) -> HttpResponse {
  { status, headers, body, }
}

///|
pub fn HttpResponse::status(self : HttpResponse) -> Int32 {
  self.status
}

///|
pub fn HttpResponse::headers(
  self : HttpResponse,
) -> ArrayView[(String, String)] {
  self.headers
}

///|
pub fn HttpResponse::body(self : HttpResponse) -> String {
  self.body
}

///|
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
pub fn HttpResponse::is_success(self : HttpResponse) -> Bool {
  self.status >= 200 && self.status <= 299
}

///|
pub fn HttpResponse::retry_after_ms(self : HttpResponse) -> Int32 {
  match self.header("retry-after") {
    Some(value) => parse_retry_after_ms(value)
    None => 0
  }
}

///|
pub fn HttpResponse::describe(self : HttpResponse) -> String {
  "HTTP " +
  self.status.to_string() +
  " headers=" +
  self.headers.length().to_string() +
  " body_len=" +
  self.body.length().to_string()
}

///|
#derive(Eq, Debug)
pub(all) enum HttpError {
  Timeout(Int32)
  ConnectTimeout(Int32)
  Transport(String)
  Tls(String)
  Protocol(String)
  InvalidConfig(String)
  Cancelled
  BodyRead(String)
}

///|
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
pub fn HttpError::retry_class(self : HttpError) -> RetryClass {
  match self {
    Timeout(_) => RetryableTimeout
    ConnectTimeout(_) => RetryableTimeout
    Transport(_) => FatalTransport
    Tls(_) => FatalTransport
    Protocol(_) => FatalProtocol
    InvalidConfig(_) => FatalConfig
    Cancelled => FatalUnknown
    BodyRead(_) => FatalTransport
  }
}

///|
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
pub fn HttpError::provider_message(self : HttpError) -> String {
  encode_provider_failure(self.retry_class(), 0, 0, self.message())
}

///|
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
pub fn sleep_blocking(ms : Int32) -> Unit {
  let delay = if ms < 0 { 0 } else { ms }
  @async.run_async_main(async fn() { @async.sleep(delay) })
}

///|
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

///|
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
  let proxy = match config.proxy_for_url(request.url()) {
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
fn proxy_username_view(value : String?) -> StringView? {
  match value {
    Some(value) => Some(value[:])
    None => None
  }
}

///|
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
fn connect_reason(is_https : Bool, err : Error) -> HttpError {
  if is_https {
    Tls("TLS handshake failed: " + sanitize_detail(err.to_string()))
  } else {
    Transport("connection failed: " + sanitize_detail(err.to_string()))
  }
}

///|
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
    "/" + tail
  }
  let origin = url[:scheme_length].to_owned() + authority
  Ok((origin, path))
}

///|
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
      return 60000
    }
  }
  (seconds * 1000).to_int()
}
