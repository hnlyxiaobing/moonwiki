///|
/// Pure provider-retry strategy (architecture §8.1).
///
/// Platform adapters never retry: they encode a failed exchange into
/// `@spi.SpiError::Provider("<class>|<http_status>|<retry_after_ms>|<detail>")`
/// (frozen by task-1 in `platform/local`). The app layer owns the decision and
/// the backoff. Because `app/runner` must not import `platform/**`, the
/// classifier is re-implemented here against the frozen *wire* syntax, with
/// literal tests locking the tokens against the adapter output.
///
/// Redlines honored here:
///   * pure: no clock, no RNG, no network, no global state;
///   * expected failure is `RetryClass::FatalUnknown` (never `panic`);
///   * jitter is a deterministic hash of `request_id` + attempt, so tests are
///     reproducible and two runs of the same fixture sleep identically.
///
/// A `RetryPolicy` decides *whether* and *how long* to wait; the caller
/// (app/usecases) still performs one independent `reserve -> complete ->
/// settle/cancel` cycle per attempt (§8.1: retries are charged to the same
/// repository budget, which is why a retry must never reuse a reservation).

// ---------------------------------------------------------------------------
// RetryClass
// ---------------------------------------------------------------------------

///|
/// Retry classification of a failed provider exchange.
///
/// Mirrors the frozen `platform/local` tokens one-to-one (the runner cannot
/// depend on that package, so the wire tokens are the shared contract):
/// `retryable_rate_limit`, `retryable_server`, `retryable_timeout`,
/// `fatal_auth`, `fatal_request`, `fatal_config`, `fatal_protocol`,
/// `fatal_transport`, `fatal_unknown`.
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
/// Whether this class may be retried. Only `retryable_*` classes may be
/// retried (architecture §8.1): auth, request, config, protocol, transport and
/// unknown failures are terminal for the page.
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
/// The frozen wire token for this class (the first segment of the provider
/// failure encoding).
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
/// Parse a wire token back into a `RetryClass`. Unknown / empty tokens map to
/// `FatalUnknown` (never retried).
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

// ---------------------------------------------------------------------------
// Provider failure parsing (frozen wire syntax)
// ---------------------------------------------------------------------------

///|
/// Parse one non-negative decimal integer segment. Returns `None` for empty,
/// non-digit, or absurdly long (>18 digits, overflow-safe) segments.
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
/// Parse a provider failure message into its retry class.
///
/// The frozen encoding is exactly one line
/// `<class>|<http_status>|<retry_after_ms>|<redacted_detail>`; the detail
/// segment (everything after the third `|`) is not inspected. The first three
/// segments are validated strictly:
///   * unknown class token, missing segments, non-numeric status or
///     non-numeric Retry-After, or any other malformed input
///     -> `RetryClass::FatalUnknown` (terminal, never retried, never panics);
///   * a syntactically valid `retryable_*` / `fatal_*` encoding -> its class.
///
/// A plain (unencoded) provider message is malformed by definition and is
/// treated as `FatalUnknown`: silently retrying an unknown failure could
/// violate the "auth/config failures are never retried" redline.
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
/// Extract the `retry_after_ms` hint (third segment) from a provider failure
/// message. Returns `0` when the message is missing or malformed (the caller
/// then falls back to pure exponential backoff). Never panics.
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

// ---------------------------------------------------------------------------
// RetryPolicy
// ---------------------------------------------------------------------------

///|
/// Detect a *local deadline* timeout in a frozen provider failure encoding.
///
/// The platform HTTP client encodes a client-side deadline failure as
/// `retryable_timeout|0|0|request timed out after <ms> ms` (response deadline)
/// or `retryable_timeout|0|0|connection timed out after <ms> ms` (connect/TLS
/// deadline). Those local deadlines are not transient provider faults: retrying
/// the same request with the same timeout cannot succeed, so the app layer
/// treats them as terminal for the page and lets the run-level circuit breaker
/// stop a systemic outage.
///
/// Provider-side HTTP 408 / gateway timeouts keep their non-zero status (or a
/// different detail) and remain retryable through the existing policy.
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
/// Whether this frozen provider failure encoding is a local deadline timeout
/// that must not be retried with the same timeout.
pub fn provider_failure_is_local_timeout(message : String) -> Bool {
  provider_failure_local_timeout_kind(message) is Some(_)
}

///|
/// Retry budget and backoff shape for one provider attempt sequence.
///
/// Defaults follow architecture §8.1: at most 3 attempts (1 initial + 2
/// retries), 500 ms base exponential backoff, 30 s cap and at most 100 ms of
/// deterministic jitter. `max_attempts` counts the initial attempt too.
pub struct RetryPolicy {
  max_attempts : Int32
  base_delay_ms : Int64
  max_delay_ms : Int64
  jitter_bound_ms : Int64
}

///|
/// The default policy: `max_attempts = 3`, `base_delay_ms = 500`,
/// `max_delay_ms = 30000`, `jitter_bound_ms = 100`.
pub fn RetryPolicy::default() -> RetryPolicy {
  RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 500L,
    max_delay_ms: 30000L,
    jitter_bound_ms: 100L,
  }
}

///|
/// Configured policy. Expected failures are returned as `Result` (architecture
/// redline: no panic / abort on invalid input):
///   * `max_attempts >= 1`;
///   * `0 <= base_delay_ms <= max_delay_ms`;
///   * `jitter_bound_ms >= 0`.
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
/// Whether a failed attempt of the given class should be retried at all. The
/// attempt-count limit is enforced by the caller's loop (`max_attempts`), so
/// this only answers "is this class retryable for this policy".
pub fn RetryPolicy::should_retry(
  self : RetryPolicy,
  class : RetryClass,
) -> Bool {
  self.max_attempts > 0 && class.is_retryable()
}

///|
/// Exponential part of the backoff: `base_delay_ms * 2^(attempt-1)`, capped at
/// `max_delay_ms` with overflow-safe doubling.
fn RetryPolicy::backoff_ms(self : RetryPolicy, attempt : Int32) -> Int64 {
  let max = self.max_delay_ms
  let mut delay = self.base_delay_ms
  // `attempt` is 1-based; clamp the exponent so a huge value cannot spin.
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
/// Deterministic bounded jitter in `[0, jitter_bound_ms]`, derived from
/// FNV-1a over `request_id` folded with the attempt number. No RNG, no clock:
/// identical inputs always produce the identical jitter.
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
/// Delay before the next attempt, in milliseconds:
///
/// ```text
/// base = min(max(base_delay_ms * 2^(attempt-1), retry_after_ms), max_delay_ms)
/// delay = min(base + deterministic_jitter(request_id, attempt), max_delay_ms)
/// ```
///
/// `attempt` is the 1-based number of the attempt that just failed (values
/// `< 1` are treated as `1`). `retry_after_ms` is the provider hint parsed out
/// of the failure encoding; it is a floor, so a `Retry-After: 2000` never
/// backs off faster than 2 s. The jitter keeps thundering herds apart while
/// staying inside the `max_delay_ms` hard cap.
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
