// Blackbox L0 tests for model capability profiles (ADR-037, ADR-043).

///|
test "glm-5.3-flash profile carries calibrated low reasoning_effort and safe timeout" {
  let p = @model.model_profile_for("glm-5.3-flash")
  assert_true(p.profile_id() == "glm-5.3-flash", msg="profile id matches")
  assert_true(p.reasoning_effort() == Some("low"), msg="calibrated low effort")
  assert_true(
    p.recommended_response_timeout_ms() == 300_000,
    msg="safe 300s timeout recommendation",
  )
  assert_true(
    p.latency() == @model.ModelLatencyClass::Unverified,
    msg="latency unverified",
  )
}

///|
test "non-calibrated model profiles keep reasoning_effort None" {
  for
    id in [
      "doubao-seed-2.1-pro", "deepseek-v4.1-flash-1214", "some-unseen-model",
    ] {
    assert_true(
      @model.model_profile_for(id).reasoning_effort() is None,
      msg="no invented reasoning_effort for " + id,
    )
  }
}
