// `sensitive_scan` aggregate contract tests (plan SF-05 / G-REPORT ruling):
// additive member, deterministic serialization, zero-value shape and the
// explicit null of an unattached input. Uses the shared blackbox fixtures.

///|
test "sensitive_scan aggregate serializes deterministically with sorted kinds" {
  let summary = match
    @reporting.SensitiveScanSummary::make(42, [
      ("high_entropy_string", 40),
      ("access_token", 2),
      ("dotenv_field", 0),
    ]) {
    Ok(v) => v
    Err(_) => abort("valid aggregate rejected")
  }
  let report = report_on(
    base_input().with_sensitive_scan(summary),
    sample_snapshot(),
  )
  let json = report.to_json()
  assert_true(
    json.contains(
      "\"sensitive_scan\":{\"policy\":\"redact_except_private_key_skip\",\"findings\":42,\"by_kind\":{\"access_token\":2,\"dotenv_field\":0,\"high_entropy_string\":40}}",
    ),
    msg="member present, policy fixed, kinds sorted: " + json,
  )
  // Byte-stable across two constructions (determinism contract).
  let again = report_on(
    base_input().with_sensitive_scan(summary),
    sample_snapshot(),
  )
  assert_eq(json, again.to_json())
}

///|
test "sensitive_scan counts are content semantics and change the report hash" {
  let zero = report_on(
    base_input().with_sensitive_scan(@reporting.SensitiveScanSummary::zero()),
    sample_snapshot(),
  )
  let one = report_on(
    base_input().with_sensitive_scan(
      match @reporting.SensitiveScanSummary::make(1, [("access_token", 1)]) {
        Ok(v) => v
        Err(_) => abort("valid aggregate rejected")
      },
    ),
    sample_snapshot(),
  )
  assert_true(
    zero.report_hash() != one.report_hash(),
    msg="the counts participate in the report hash",
  )
}

///|
test "sensitive_scan zero aggregate is explicit and unattached is null" {
  let zero = report_on(
    base_input().with_sensitive_scan(@reporting.SensitiveScanSummary::zero()),
    sample_snapshot(),
  )
  assert_true(
    zero
    .to_json()
    .contains(
      "\"sensitive_scan\":{\"policy\":\"redact_except_private_key_skip\",\"findings\":0,\"by_kind\":{}}",
    ),
    msg="zero aggregate shape is stable: " + zero.to_json(),
  )
  // Unattached (callers that never ran the scan): explicit null, mirroring
  // the "pricing":null convention.
  let bare = report_on(base_input(), sample_snapshot())
  assert_true(
    bare.to_json().contains("\"sensitive_scan\":null"),
    msg="unattached serializes null: " + bare.to_json(),
  )
  match zero.sensitive_scan() {
    Some(summary) => assert_eq(summary.total(), 0)
    None => abort("zero aggregate attached")
  }
  match bare.sensitive_scan() {
    None => ()
    Some(_) => abort("unattached must read back as None")
  }
}

///|
test "aggregate counts must be consistent and non-negative" {
  match @reporting.SensitiveScanSummary::make(3, [("a", 2)]) {
    Err(_) => ()
    Ok(_) => abort("counts must sum to the total")
  }
  match @reporting.SensitiveScanSummary::make(-1, []) {
    Err(_) => ()
    Ok(_) => abort("negative total rejected")
  }
  match @reporting.SensitiveScanSummary::make(2, [("a", -2)]) {
    Err(_) => ()
    Ok(_) => abort("negative kind count rejected")
  }
  match @reporting.SensitiveScanSummary::make(2, [("a", 1), ("a", 1)]) {
    Err(_) => ()
    Ok(_) => abort("duplicate kind labels rejected")
  }
  match @reporting.SensitiveScanSummary::make(0, []) {
    Ok(_) => ()
    Err(_) => abort("zero aggregate is always valid")
  }
}
