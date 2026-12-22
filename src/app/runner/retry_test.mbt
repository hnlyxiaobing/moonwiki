// app/runner blackbox tests: RetryClass / parse_provider_failure / RetryPolicy.
//
// The literal provider-failure strings below are the frozen wire format emitted
// by `platform/local`'s `encode_provider_failure` (task-1). `app/runner` cannot
// import `platform/**`, so these literals are the cross-package contract lock.

///|
test "parse_provider_failure recognizes every frozen retryable class" {
  assert_true(
    @runner.parse_provider_failure("retryable_rate_limit|429|2000|rate limited") ==
    @runner.RetryClass::RetryableRateLimit,
    msg="429 rate limit",
  )
  assert_true(
    @runner.parse_provider_failure("retryable_server|503|0|server error") ==
    @runner.RetryClass::RetryableServer,
    msg="5xx server",
  )
  assert_true(
    @runner.parse_provider_failure("retryable_timeout|408|0|timed out") ==
    @runner.RetryClass::RetryableTimeout,
    msg="timeout",
  )
}

///|
test "parse_provider_failure recognizes every frozen fatal class" {
  assert_true(
    @runner.parse_provider_failure("fatal_auth|401|0|unauthorized") ==
    @runner.RetryClass::FatalAuth,
    msg="401 auth",
  )
  assert_true(
    @runner.parse_provider_failure("fatal_request|400|0|bad request") ==
    @runner.RetryClass::FatalRequest,
    msg="4xx request",
  )
  assert_true(
    @runner.parse_provider_failure("fatal_config|0|0|bad config") ==
    @runner.RetryClass::FatalConfig,
    msg="config",
  )
  assert_true(
    @runner.parse_provider_failure("fatal_protocol|501|0|not implemented") ==
    @runner.RetryClass::FatalProtocol,
    msg="protocol",
  )
  assert_true(
    @runner.parse_provider_failure("fatal_transport|0|0|connection reset") ==
    @runner.RetryClass::FatalTransport,
    msg="transport",
  )
  assert_true(
    @runner.parse_provider_failure("fatal_unknown|0|0|x") ==
    @runner.RetryClass::FatalUnknown,
    msg="unknown",
  )
}

///|
test "parse_provider_failure treats malformed encodings as fatal_unknown" {
  let malformed : Array[String] = [
    "", "retryable_rate_limit", "retryable_rate_limit|429", "retryable_rate_limit|nope|0|detail",
    "retryable_rate_limit|429|nope|detail", "retryable_rate_limit|-1|0|detail", "retryable_rate_limit|429|-5|detail",
    "not_a_frozen_class|429|0|detail", " retryable_rate_limit|429|0|detail", "RETRYABLE_RATE_LIMIT|429|0|detail",
    "retryable_rate_limit|429 |0|detail", "retryable_rate_limit|429|+5|detail",
  ]
  for m in malformed {
    assert_true(
      @runner.parse_provider_failure(m) == @runner.RetryClass::FatalUnknown,
      msg="malformed must not be retried: " + m,
    )
  }
  // The detail segment is opaque: only the first three segments are parsed, so
  // a missing / extra detail does not change the class.
  assert_true(
    @runner.parse_provider_failure("retryable_server|503|0") ==
    @runner.RetryClass::RetryableServer,
    msg="detail segment is optional",
  )
  assert_true(
    @runner.parse_provider_failure("retryable_server|503|0|a|b|c") ==
    @runner.RetryClass::RetryableServer,
    msg="extra separators stay inside the opaque detail",
  )
}

///|
test "parse_provider_retry_after_ms extracts the third segment safely" {
  assert_true(
    @runner.parse_provider_retry_after_ms("retryable_rate_limit|429|2000|x") ==
    2000L,
    msg="Retry-After parsed",
  )
  assert_true(
    @runner.parse_provider_retry_after_ms("retryable_rate_limit|429|0|") == 0L,
    msg="explicit zero",
  )
  assert_true(
    @runner.parse_provider_retry_after_ms("retryable_rate_limit|429") == 0L,
    msg="missing segment",
  )
  assert_true(
    @runner.parse_provider_retry_after_ms("retryable_rate_limit|429|soon|x") ==
    0L,
    msg="malformed segment",
  )
  assert_true(
    @runner.parse_provider_retry_after_ms("") == 0L,
    msg="empty input",
  )
}

///|
test "RetryClass tokens and is_retryable match the frozen contract" {
  let retryable = [
    @runner.RetryClass::RetryableRateLimit,
    @runner.RetryClass::RetryableServer,
    @runner.RetryClass::RetryableTimeout,
  ]
  for c in retryable {
    assert_true(c.is_retryable(), msg="retryable class: " + c.token())
  }
  let fatal = [
    @runner.RetryClass::FatalAuth,
    @runner.RetryClass::FatalRequest,
    @runner.RetryClass::FatalConfig,
    @runner.RetryClass::FatalProtocol,
    @runner.RetryClass::FatalTransport,
    @runner.RetryClass::FatalUnknown,
  ]
  for c in fatal {
    assert_true(!c.is_retryable(), msg="fatal class: " + c.token())
  }
  assert_true(
    @runner.RetryClass::RetryableRateLimit.token() == "retryable_rate_limit",
    msg="rate limit token",
  )
  assert_true(
    @runner.RetryClass::FatalUnknown.token() == "fatal_unknown",
    msg="fatal unknown token",
  )
  assert_true(
    @runner.RetryClass::from_token("retryable_timeout") ==
    @runner.RetryClass::RetryableTimeout,
    msg="round-trip from token",
  )
  assert_true(
    @runner.RetryClass::from_token("nope") == @runner.RetryClass::FatalUnknown,
    msg="unknown token maps to fatal_unknown",
  )
}

///|
test "RetryPolicy default values follow architecture 8.1" {
  let p = @runner.RetryPolicy::default()
  assert_true(p.max_attempts() == 3, msg="3 attempts")
  assert_true(p.base_delay_ms() == 500L, msg="500 ms base")
  assert_true(p.max_delay_ms() == 30000L, msg="30 s cap")
  assert_true(p.jitter_bound_ms() == 100L, msg="100 ms jitter bound")
}

///|
test "RetryPolicy make rejects invalid values with InvalidPolicy" {
  let bad : Array[(Int32, Int64, Int64, Int64)] = [
    (0, 500L, 30000L, 100L),
    (-1, 500L, 30000L, 100L),
    (3, -1L, 30000L, 100L),
    (3, 500L, -1L, 100L),
    (3, 30000L, 500L, 100L),
    (3, 500L, 30000L, -1L),
  ]
  for args in bad {
    let (a, b, c, d) = args
    match @runner.RetryPolicy::make(a, b, c, d) {
      Ok(_) => abort("expected InvalidPolicy for " + a.to_string())
      Err(e) => assert_true(e.kind() == "InvalidPolicy", msg=e.message())
    }
  }
}

///|
test "RetryPolicy should_retry gates on the class only" {
  let p = @runner.RetryPolicy::default()
  assert_true(p.should_retry(@runner.RetryClass::RetryableRateLimit), msg="429")
  assert_true(p.should_retry(@runner.RetryClass::RetryableServer), msg="5xx")
  assert_true(
    p.should_retry(@runner.RetryClass::RetryableTimeout),
    msg="timeout",
  )
  assert_true(!p.should_retry(@runner.RetryClass::FatalAuth), msg="401")
  assert_true(!p.should_retry(@runner.RetryClass::FatalConfig), msg="config")
  assert_true(!p.should_retry(@runner.RetryClass::FatalUnknown), msg="unknown")
}

///|
test "RetryPolicy exact exponential backoff without jitter" {
  let p = match @runner.RetryPolicy::make(5, 500L, 30000L, 0L) {
    Ok(p) => p
    Err(e) => abort("policy: " + e.message())
  }
  assert_true(p.delay_ms(1, 0L, "r") == 500L, msg="attempt 1")
  assert_true(p.delay_ms(2, 0L, "r") == 1000L, msg="attempt 2")
  assert_true(p.delay_ms(3, 0L, "r") == 2000L, msg="attempt 3")
  assert_true(p.delay_ms(4, 0L, "r") == 4000L, msg="attempt 4")
  // Values <= 0 are treated as the first attempt.
  assert_true(p.delay_ms(0, 0L, "r") == 500L, msg="attempt 0 clamps to 1")
  assert_true(p.delay_ms(-3, 0L, "r") == 500L, msg="negative attempt clamps")
}

///|
test "RetryPolicy delay respects Retry-After as a floor and max_delay cap" {
  let p = match @runner.RetryPolicy::make(5, 500L, 30000L, 0L) {
    Ok(p) => p
    Err(e) => abort("policy: " + e.message())
  }
  // Retry-After larger than the exponential backoff wins.
  assert_true(p.delay_ms(1, 2000L, "r") == 2000L, msg="Retry-After floor")
  assert_true(p.delay_ms(2, 2000L, "r") == 2000L, msg="exp(2)=1000 < hint")
  assert_true(p.delay_ms(4, 0L, "r") == 4000L, msg="exp(4)=4000")
  // Never backs off faster than the provider hint.
  assert_true(p.delay_ms(1, 4321L, "r") == 4321L, msg="custom Retry-After")
  // Truncated at max_delay_ms.
  assert_true(p.delay_ms(20, 0L, "r") == 30000L, msg="exponential capped")
  assert_true(p.delay_ms(1, 40000L, "r") == 30000L, msg="Retry-After capped")
  // Negative hint is ignored.
  assert_true(p.delay_ms(1, -5L, "r") == 500L, msg="negative hint ignored")
}

///|
test "RetryPolicy jitter is deterministic and bounded" {
  let p = @runner.RetryPolicy::default()
  let id = "run-1:page:src"
  let a = p.delay_ms(1, 0L, id)
  let b = p.delay_ms(1, 0L, id)
  assert_true(a == b, msg="same inputs -> same delay")
  assert_true(a >= 500L, msg="jitter never below exponential floor")
  assert_true(a <= 600L, msg="jitter bounded by jitter_bound_ms")
  let c = p.delay_ms(2, 0L, id)
  assert_true(c >= 1000L && c <= 1100L, msg="attempt 2 jitter bounds")
  // The hard cap is never exceeded, even with jitter added.
  assert_true(p.delay_ms(20, 0L, id) <= 30000L, msg="cap not exceeded")
  assert_true(
    p.delay_ms(20, 0L, "another-request") <= 30000L,
    msg="cap not exceeded for another id",
  )
}

///|
test "ADR-037 local deadline timeout encodings are detected without retrying" {
  assert_true(
    @runner.provider_failure_is_local_timeout(
      "retryable_timeout|0|0|request timed out after 300000 ms",
    ),
    msg="response deadline timeout is local",
  )
  assert_true(
    @runner.provider_failure_is_local_timeout(
      "retryable_timeout|0|0|connection timed out after 15000 ms",
    ),
    msg="connect deadline timeout is local",
  )
  assert_eq(
    @runner.provider_failure_local_timeout_kind(
      "retryable_timeout|0|0|request timed out after 300000 ms",
    ),
    Some("response-timeout"),
  )
  assert_eq(
    @runner.provider_failure_local_timeout_kind(
      "retryable_timeout|0|0|connection timed out after 15000 ms",
    ),
    Some("connect-timeout"),
  )
  assert_false(
    @runner.provider_failure_is_local_timeout(
      "retryable_timeout|408|0|timed out",
    ),
    msg="provider 408 timeout stays retryable",
  )
  assert_false(
    @runner.provider_failure_is_local_timeout(
      "retryable_timeout|0|0|upstream idle timeout",
    ),
    msg="unknown detail stays provider-side",
  )
  assert_false(
    @runner.provider_failure_is_local_timeout("not-a-provider-failure"),
  )
}
