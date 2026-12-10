// Blackbox L0 regressions for the M1-core-document-001 G3 minor findings.
//
// These tests lock the four signed-off fixes:
//   1. block-level schema errors carry their block/field path;
//   2. `InvalidEvidenceId` distinguishes "empty" from "control characters";
//   3. the JSON reader accepts exactly 64 containers and rejects the 65th;
//   4. `page_id` is validated as a repository-relative path shape.

///|
/// Build `n` nested empty array pairs (`[[...]]`).
fn nested_array_pairs(n : Int32) -> String {
  let mut out = ""
  for _ in 0..<n {
    out = out + "["
  }
  for _ in 0..<n {
    out = out + "]"
  }
  out
}

///|
test "block schema errors carry the block and field path" {
  let bad_kind = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"paragraph\",\"text\":\"ok\"}," +
    "{\"type\":\"claim\",\"kind\":\"guess\",\"text\":\"x\",\"evidence_ids\":[]}]}"
  let kind_error = expect_parse_error(bad_kind)
  assert_true(
    kind_error.message().contains("claim kind"),
    msg=kind_error.message(),
  )
  assert_true(
    kind_error.message().contains("blocks[1].kind"),
    msg=kind_error.message(),
  )
  let bad_type = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"html\",\"text\":\"x\"}]}"
  let type_error = expect_parse_error(bad_type)
  assert_true(
    type_error.message().contains("unknown block type"),
    msg=type_error.message(),
  )
  assert_true(
    type_error.message().contains("blocks[0]"),
    msg=type_error.message(),
  )
}

///|
test "invalid evidence id distinguishes empty from control characters" {
  let empty = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[\"\"]}]}"
  let empty_error = expect_parse_error(empty)
  assert_true(
    empty_error.message().contains("evidence id"),
    msg=empty_error.message(),
  )
  assert_true(
    empty_error.message().contains("is empty"),
    msg=empty_error.message(),
  )
  assert_true(
    !empty_error.message().contains("control characters"),
    msg=empty_error.message(),
  )
  let control = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[\"ev\\u0001\"]}]}"
  let control_error = expect_parse_error(control)
  assert_true(
    control_error.message().contains("evidence id"),
    msg=control_error.message(),
  )
  assert_true(
    control_error.message().contains("control characters"),
    msg=control_error.message(),
  )
  assert_true(
    !control_error.message().contains("is empty"),
    msg=control_error.message(),
  )
}

///|
test "json reader accepts exactly 64 containers and rejects the 65th" {
  // root object plus 63 arrays (the `blocks` value is the outermost array) = 64.
  let at_limit = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":" +
    nested_array_pairs(63) +
    "}"
  let at_limit_error = expect_parse_error(at_limit)
  assert_true(
    !at_limit_error.message().contains("nesting depth"),
    msg=at_limit_error.message(),
  )
  assert_true(
    at_limit_error.message().contains("must be a JSON object"),
    msg=at_limit_error.message(),
  )
  // One more array pushes the total to 65 containers.
  let over_limit = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":" +
    nested_array_pairs(64) +
    "}"
  let over_limit_error = expect_parse_error(over_limit)
  assert_true(
    over_limit_error.message().contains("nesting depth"),
    msg=over_limit_error.message(),
  )
}

///|
test "page_id must have a repository-relative path shape" {
  let bad_ids : Array[String] = [
    "../escape", "a\\\\b", "/absolute", "a//b", "C:/drive",
  ]
  for bad in bad_ids {
    let json = "{\"schema_version\":1,\"page_id\":\"" +
      bad +
      "\",\"confidence\":\"high\",\"blocks\":[]}"
    let error = expect_parse_error(json)
    assert_true(
      error.message().contains("page_id"),
      msg=bad + " => " + error.message(),
    )
    assert_true(
      error.message().contains("path shape"),
      msg=bad + " => " + error.message(),
    )
  }
  let good = "{\"schema_version\":1,\"page_id\":\"modules/auth\",\"confidence\":\"high\",\"blocks\":[]}"
  match @document.PageIr::parse_json(good) {
    Ok(page) =>
      assert_true(page.page_id() == "modules/auth", msg="legal page id")
    Err(e) => assert_true(false, msg=e.message())
  }
}
