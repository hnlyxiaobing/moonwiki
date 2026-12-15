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
      "\"sensitive_scan\":{\"policy\":\"redact_except_private_key_skip\",\"findings\":42,\"by_kind\":{\"access_token\":2,\"dotenv_field\":0,\"high_entropy_string\":40},\"severity\":{\"info\":40,\"warn\":2},\"files\":[]}",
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
      "\"sensitive_scan\":{\"policy\":\"redact_except_private_key_skip\",\"findings\":0,\"by_kind\":{},\"severity\":{\"info\":0,\"warn\":0},\"files\":[]}",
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

///|
test "sensitive_scan per-file aggregates and severity split are deterministic" {
  let file_warn = match
    @reporting.SensitiveFileAggregate::make("src/config.txt", 2, "warn", [
      ("access_token", 1),
      ("private_key_block", 1),
    ]) {
    Ok(v) => v
    Err(_) => abort("valid file aggregate rejected")
  }
  let file_info = match
    @reporting.SensitiveFileAggregate::make("src/app.mbt", 1, "info", [
      ("high_entropy_string", 1),
    ]) {
    Ok(v) => v
    Err(_) => abort("valid file aggregate rejected")
  }
  let summary = match
    @reporting.SensitiveScanSummary::make(3, [
      ("access_token", 1),
      ("private_key_block", 1),
      ("high_entropy_string", 1),
    ]) {
    Ok(v) =>
      match v.with_files([file_info, file_warn]) {
        Ok(v) => v
        Err(_) => abort("valid with_files rejected")
      }
    Err(_) => abort("valid aggregate rejected")
  }
  assert_eq(summary.warn_count(), 2)
  assert_eq(summary.info_count(), 1)
  assert_eq(summary.files().length(), 2)
  assert_eq(summary.files()[0].path_label(), "src/app.mbt")
  let report = report_on(
    base_input().with_sensitive_scan(summary),
    sample_snapshot(),
  )
  let json = report.to_json()
  assert_true(
    json.contains(
      "\"files\":[{\"path\":\"src/app.mbt\",\"count\":1,\"severity\":\"info\",\"kinds\":{\"high_entropy_string\":1}},{\"path\":\"src/config.txt\",\"count\":2,\"severity\":\"warn\",\"kinds\":{\"access_token\":1,\"private_key_block\":1}}]",
    ),
    msg="per-file aggregates sorted and serialized: " + json,
  )
  match
    @reporting.SensitiveScanSummary::make(2, [
      ("access_token", 1),
      ("high_entropy_string", 1),
    ]) {
    Ok(v) =>
      match v.with_files([file_info]) {
        Err(_) => ()
        Ok(_) => abort("file count sum mismatch must be rejected")
      }
    Err(_) => abort("valid aggregate rejected")
  }
  match @reporting.SensitiveScanSummary::make(2, [("high_entropy_string", 2)]) {
    Ok(v) =>
      match v.with_files([file_info, file_info]) {
        Err(_) => ()
        Ok(_) => abort("duplicate file paths must be rejected")
      }
    Err(_) => abort("valid aggregate rejected")
  }
}
