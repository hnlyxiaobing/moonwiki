// Blackbox L0 tests for the document IR value types.

///|
test "confidence parse accepts the canonical lowercase values" {
  match @document.Confidence::parse("high") {
    Ok(c) => assert_true(c.to_string() == "high", msg="high round-trip")
    Err(e) => assert_true(false, msg=e.message())
  }
  match @document.Confidence::parse("medium") {
    Ok(c) => assert_true(c.to_string() == "medium", msg="medium round-trip")
    Err(e) => assert_true(false, msg=e.message())
  }
  match @document.Confidence::parse("low") {
    Ok(c) => assert_true(c.to_string() == "low", msg="low round-trip")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "confidence parse rejects non-canonical casing and unknown values" {
  match @document.Confidence::parse("High") {
    Ok(_) => assert_true(false, msg="High must be rejected")
    Err(e) => assert_true(e.message().contains("confidence"), msg=e.message())
  }
  match @document.Confidence::parse("certain") {
    Ok(_) => assert_true(false, msg="unknown confidence must be rejected")
    Err(e) => assert_true(e.message().contains("confidence"), msg=e.message())
  }
}

///|
test "claim kind keeps the canonical spelling" {
  assert_true(
    @document.ClaimKind::Fact.to_string() == "fact",
    msg="fact spelling",
  )
  assert_true(
    @document.ClaimKind::Inference.to_string() == "inference",
    msg="inference spelling",
  )
}
