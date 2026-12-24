// Whitebox unit test for `attempt_event_text` optional `elapsed_ms` suffix.

///|
test "attempt_event_text emits elapsed_ms only for non-negative Some values" {
  let plain = attempt_event_text(
    "pkg/a",
    1,
    10L,
    20L,
    30L,
    "stop",
    "miss",
    None,
  )
  assert_true(!plain.contains("elapsed_ms"))
  let omitted = attempt_event_text(
    "pkg/a",
    1,
    10L,
    20L,
    30L,
    "stop",
    "miss",
    None,
  )
  assert_eq(omitted, plain)
  let negative = attempt_event_text(
    "pkg/a",
    1,
    10L,
    20L,
    30L,
    "stop",
    "miss",
    None,
    elapsed_ms=-5L,
  )
  assert_eq(negative, plain)
  let zero = attempt_event_text(
    "pkg/a",
    1,
    0L,
    0L,
    0L,
    "stop",
    "hit",
    None,
    elapsed_ms=0L,
  )
  assert_true(zero.contains(" elapsed_ms=0"))
  let measured = attempt_event_text(
    "pkg/a",
    1,
    10L,
    20L,
    30L,
    "stop",
    "miss",
    None,
    elapsed_ms=4321L,
  )
  assert_true(measured.contains(" elapsed_ms=4321"))
}
