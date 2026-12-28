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

///|
test "fixed-temperature gateway omits temperature while default models keep 0.0" {
  assert_true(
    @model.model_temperature_for("kimi-k3.1-pro") is None,
    msg="kimi-k3.1-pro must omit the temperature field",
  )
  assert_true(
    @model.model_temperature_for("  kimi-k3.1-pro  ") is None,
    msg="profile lookup trims model names",
  )
  assert_true(
    @model.model_profile_for("kimi-k3.1-pro").temperature_mode()
    is @model.ModelTemperatureMode::Omitted,
    msg="profile exposes the omitted temperature mode",
  )
  match @model.model_temperature_for("gpt-4o-mini") {
    Some(value) =>
      assert_true(value == 0.0, msg="default temperature stays 0.0")
    None => fail("default models must send temperature 0.0")
  }
}
