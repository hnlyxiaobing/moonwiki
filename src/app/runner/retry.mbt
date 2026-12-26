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
pub fn RetryClass::from_token(token : String) -> RetryClass {
  if token == "retryable_rate_limit" {
    RetryableRateLimit
  } else if token == "retryable_server" {
    RetryableServer
  } else if token == "retryable_timeout" {
    RetryableTimeout
  } else if token == "fatal_auth" {
    FatalAuth
  } else if token == "fatal_request" {
    FatalRequest
  } else if token == "fatal_config" {
    FatalConfig
  } else if token == "fatal_protocol" {
    FatalProtocol
  } else if token == "fatal_transport" {
    FatalTransport
  } else {
    FatalUnknown
  }
}

///|
fn parse_non_negative_i64(view : StringView) -> Int64? {
  let text = view.to_owned()
  if text.length() == 0 {
    return None
  }
  if text.length() > 18 {
    return None
  }
  let mut value : Int64 = 0L
  let mut i = 0
  while i < text.length() {
    let c = text.at(i)
    if c < '0' || c > '9' {
      return None
    }
    value = value * 10L + (c.to_int() - '0'.to_int()).to_int64()
    i = i + 1
  }
  Some(value)
}

///|
pub fn parse_provider_failure(message : String) -> RetryClass {
  let parts : Array[StringView] = message.split("|").collect()
  if parts.length() < 3 {
    return FatalUnknown
  }
  let status = match parse_non_negative_i64(parts[1]) {
    Some(_) => true
    None => false
  }
  let retry_after = match parse_non_negative_i64(parts[2]) {
    Some(_) => true
    None => false
  }
  if !status || !retry_after {
    return FatalUnknown
  }
  RetryClass::from_token(parts[0].to_owned())
}

///|
pub fn parse_provider_retry_after_ms(message : String) -> Int64 {
  let parts : Array[StringView] = message.split("|").collect()
  if parts.length() < 3 {
    return 0L
  }
  match parse_non_negative_i64(parts[2]) {
    Some(value) => value
    None => 0L
  }
}

///|
pub fn provider_failure_local_timeout_kind(message : String) -> String? {
  let parts : Array[StringView] = message.split("|").collect()
  if parts.length() < 4 {
    return None
  }
  match RetryClass::from_token(parts[0].to_owned()) {
    RetryableTimeout => ()
    _ => return None
  }
  match parse_non_negative_i64(parts[1]) {
    Some(0L) => ()
    _ => return None
  }
  let detail = parts[3].to_owned()
  if detail.has_prefix("request timed out after ") {
    Some("response-timeout")
  } else if detail.has_prefix("connection timed out after ") {
    Some("connect-timeout")
  } else {
    None
  }
}

///|
pub fn provider_failure_is_local_timeout(message : String) -> Bool {
  provider_failure_local_timeout_kind(message) is Some(_)
}

///|
pub struct RetryPolicy {
  max_attempts : Int32
  base_delay_ms : Int64
  max_delay_ms : Int64
  jitter_bound_ms : Int64
}

///|
pub fn RetryPolicy::default() -> RetryPolicy {
  RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 500L,
    max_delay_ms: 30000L,
    jitter_bound_ms: 100L,
  }
}

///|
pub fn RetryPolicy::make(
  max_attempts : Int32,
  base_delay_ms : Int64,
  max_delay_ms : Int64,
  jitter_bound_ms : Int64,
) -> Result[RetryPolicy, RunnerError] {
  if max_attempts < 1 {
    return Err(InvalidPolicy("retry max_attempts must be >= 1"))
  }
  if base_delay_ms < 0 {
    return Err(InvalidPolicy("retry base_delay_ms must be >= 0"))
  }
  if max_delay_ms < 0 {
    return Err(InvalidPolicy("retry max_delay_ms must be >= 0"))
  }
  if base_delay_ms > max_delay_ms {
    return Err(InvalidPolicy("retry base_delay_ms must be <= max_delay_ms"))
  }
  if jitter_bound_ms < 0 {
    return Err(InvalidPolicy("retry jitter_bound_ms must be >= 0"))
  }
  Ok(RetryPolicy::{
    max_attempts,
    base_delay_ms,
    max_delay_ms,
    jitter_bound_ms,
  })
}

///|
pub fn RetryPolicy::max_attempts(self : RetryPolicy) -> Int32 {
  self.max_attempts
}

///|
pub fn RetryPolicy::base_delay_ms(self : RetryPolicy) -> Int64 {
  self.base_delay_ms
}

///|
pub fn RetryPolicy::max_delay_ms(self : RetryPolicy) -> Int64 {
  self.max_delay_ms
}

///|
pub fn RetryPolicy::jitter_bound_ms(self : RetryPolicy) -> Int64 {
  self.jitter_bound_ms
}

///|
pub fn RetryPolicy::should_retry(
  self : RetryPolicy,
  class : RetryClass,
) -> Bool {
  self.max_attempts > 0 && class.is_retryable()
}

///|
fn RetryPolicy::backoff_ms(self : RetryPolicy, attempt : Int32) -> Int64 {
  let max = self.max_delay_ms
  let mut delay = self.base_delay_ms
  let limit = if attempt > 63 { 63 } else { attempt }
  let mut k : Int32 = 1
  while k < limit && delay < max {
    if delay > max / 2 {
      delay = max
    } else {
      delay = delay * 2L
    }
    k = k + 1
  }
  if delay > max {
    max
  } else {
    delay
  }
}

///|
fn RetryPolicy::jitter_ms(
  self : RetryPolicy,
  request_id : String,
  attempt : Int32,
) -> Int64 {
  if self.jitter_bound_ms <= 0 {
    return 0L
  }
  let mut hash : Int64 = 2166136261L
  for byte in @encoding/utf8.encode(request_id) {
    hash = (hash ^ byte.to_int().to_int64()) * 16777619L
    hash = hash & 0xFFFFFFFFL
  }
  hash = (hash ^ attempt.to_int64()) * 16777619L
  hash = hash & 0xFFFFFFFFL
  hash % (self.jitter_bound_ms + 1L)
}

///|
pub fn RetryPolicy::delay_ms(
  self : RetryPolicy,
  attempt : Int32,
  retry_after_ms : Int64,
  request_id : String,
) -> Int64 {
  let a = if attempt < 1 { 1 } else { attempt }
  let retry_after = if retry_after_ms < 0L { 0L } else { retry_after_ms }
  let exponential = self.backoff_ms(a)
  let floor = if retry_after > exponential { retry_after } else { exponential }
  let capped = if floor > self.max_delay_ms { self.max_delay_ms } else { floor }
  let jitter = self.jitter_ms(request_id, a)
  let total = capped + jitter
  if total > self.max_delay_ms {
    self.max_delay_ms
  } else {
    total
  }
}
