// Blackbox L0 tests for evidence / citation validation.

///|
/// Build a snapshot with `eligible` eligible source files named
/// `src/f0.mbt`..`src/f<n>.mbt`, each with content hash `h-f<i>`.
fn ref_snapshot(eligible : Int32) -> @model.Snapshot {
  let entries : Array[@model.FileEntry] = []
  for i in 0..<eligible {
    let path = fixture_path("src/f" + i.to_string() + ".mbt")
    let entry = match
      @model.FileEntry::make(
        path,
        10,
        "moonbit",
        @model.FileKind::Source,
        "h-f" + i.to_string(),
        true,
        None,
        @model.Sensitivity::Normal,
      ) {
      Ok(e) => e
      Err(e) => abort("test fixture: invalid file entry: " + e.message())
    }
    entries.push(entry)
  }
  match
    @model.Snapshot::make(
      "snap",
      Some("commit1"),
      @model.SourceKind::Git,
      "",
      "pol",
      "man",
      entries,
    ) {
    Ok(s) => s
    Err(e) => abort("test fixture: invalid snapshot: " + e.message())
  }
}

///|
/// Build evidence anchored on `src/f<i>.mbt` with the matching content hash.
fn ref_evidence(id : String, index : Int32) -> @model.Evidence {
  let path = fixture_path("src/f" + index.to_string() + ".mbt")
  match
    @model.Evidence::make(id, path, 1, 2, "h-f" + index.to_string(), "ex-" + id) {
    Ok(e) => e
    Err(e) => abort("test fixture: invalid evidence: " + e.message())
  }
}

///|
/// Build a page whose blocks are all claims of the given kind and evidence ids.
fn ref_page(claims : Array[(String, Array[String])]) -> @document.PageIr {
  let mut blocks = ""
  let mut first_block = true
  for claim in claims {
    if !first_block {
      blocks = blocks + ","
    }
    first_block = false
    let mut ids = ""
    let mut first_id = true
    for id in claim.1 {
      if !first_id {
        ids = ids + ","
      }
      first_id = false
      ids = ids + "\"" + id + "\""
    }
    blocks = blocks +
      "{\"type\":\"claim\",\"kind\":\"" +
      claim.0 +
      "\",\"text\":\"claim text\",\"evidence_ids\":[" +
      ids +
      "]}"
  }
  let json = "{\"schema_version\":1,\"page_id\":\"page/one\",\"confidence\":\"high\",\"blocks\":[" +
    blocks +
    "]}"
  match @document.PageIr::parse_json(json) {
    Ok(page) => page
    Err(e) => abort("test fixture: legal page rejected: " + e.message())
  }
}

///|
/// True when the report contains an error with the given code.
fn ref_has_error(
  report : @document.ValidationReport,
  code : @document.ValidationCode,
) -> Bool {
  for issue in report.errors() {
    if issue.code() == code {
      return true
    }
  }
  false
}

///|
/// True when the report contains a warning with the given code.
fn ref_has_warning(
  report : @document.ValidationReport,
  code : @document.ValidationCode,
) -> Bool {
  for issue in report.warnings() {
    if issue.code() == code {
      return true
    }
  }
  false
}

///|
test "reference validation rejects a fact without any evidence id" {
  let report = @document.validate_references(
    ref_page([("fact", [])]),
    ref_snapshot(5),
    [],
  )
  assert_true(
    ref_has_error(report, @document.ValidationCode::FactWithoutEvidence),
    msg=report.render(),
  )
  assert_true(report.errors()[0].location() == "blocks[0]", msg=report.render())
}

///|
test "reference validation accepts an explicit inference without evidence" {
  let report = @document.validate_references(
    ref_page([("inference", [])]),
    ref_snapshot(5),
    [],
  )
  assert_true(
    !ref_has_error(report, @document.ValidationCode::FactWithoutEvidence),
    msg=report.render(),
  )
}

///|
test "reference validation rejects an unknown evidence id" {
  let report = @document.validate_references(
    ref_page([("fact", ["ev_missing"])]),
    ref_snapshot(5),
    [ref_evidence("ev_0", 0)],
  )
  assert_true(
    ref_has_error(report, @document.ValidationCode::UnknownEvidenceId),
    msg=report.render(),
  )
  assert_true(
    report.errors()[0].location() == "blocks[0].evidence_ids[0]",
    msg=report.render(),
  )
}

///|
test "reference validation rejects evidence whose content hash does not match" {
  let wrong = match
    @model.Evidence::make(
      "ev_0",
      fixture_path("src/f0.mbt"),
      1,
      2,
      "h-wrong",
      "ex",
    ) {
    Ok(e) => e
    Err(e) => abort("test fixture: invalid evidence: " + e.message())
  }
  let report = @document.validate_references(
    ref_page([("fact", ["ev_0"])]),
    ref_snapshot(5),
    [wrong],
  )
  assert_true(
    ref_has_error(report, @document.ValidationCode::EvidenceRejected),
    msg=report.render(),
  )
}

///|
test "reference validation rejects evidence whose path is not in the snapshot" {
  let outside = match
    @model.Evidence::make(
      "ev_out",
      fixture_path("src/outside.mbt"),
      1,
      2,
      "h-f0",
      "ex",
    ) {
    Ok(e) => e
    Err(e) => abort("test fixture: invalid evidence: " + e.message())
  }
  let report = @document.validate_references(
    ref_page([("fact", ["ev_out"])]),
    ref_snapshot(5),
    [outside],
  )
  assert_true(
    ref_has_error(report, @document.ValidationCode::EvidenceRejected),
    msg=report.render(),
  )
}

///|
test "reference validation accepts five distinct cited source files" {
  let pool = [
    ref_evidence("ev_0", 0),
    ref_evidence("ev_1", 1),
    ref_evidence("ev_2", 2),
    ref_evidence("ev_3", 3),
    ref_evidence("ev_4", 4),
  ]
  let report = @document.validate_references(
    ref_page([
      ("fact", ["ev_0"]),
      ("fact", ["ev_1"]),
      ("fact", ["ev_2"]),
      ("inference", ["ev_3"]),
      ("fact", ["ev_4"]),
    ]),
    ref_snapshot(5),
    pool,
  )
  assert_true(report.is_ok(), msg=report.render())
  assert_true(report.warnings().length() == 0, msg=report.render())
  assert_true(report.source_exemption() is None, msg="no exemption needed")
}

///|
test "reference validation records an explicit waiver when the snapshot is too small" {
  let pool = [
    ref_evidence("ev_0", 0),
    ref_evidence("ev_1", 1),
    ref_evidence("ev_2", 2),
  ]
  let report = @document.validate_references(
    ref_page([("fact", ["ev_0"]), ("fact", ["ev_1"]), ("fact", ["ev_2"])]),
    ref_snapshot(3),
    pool,
  )
  assert_true(report.is_ok(), msg=report.render())
  assert_true(
    !ref_has_warning(report, @document.ValidationCode::SourcesWaived),
    msg="structural small-scope exemption is not an unavoidable warning",
  )
  match report.source_exemption() {
    Some(exemption) => {
      assert_true(exemption.cited() == 3, msg="cited")
      assert_true(exemption.required() == 5, msg="required")
      assert_true(exemption.available() == 3, msg="available")
    }
    None => assert_true(false, msg="exemption must be recorded")
  }
}

///|
test "reference validation rejects too few distinct sources when files are available" {
  let pool = [
    ref_evidence("ev_0", 0),
    ref_evidence("ev_1", 1),
    ref_evidence("ev_2", 2),
  ]
  let report = @document.validate_references(
    ref_page([("fact", ["ev_0"]), ("fact", ["ev_1"]), ("fact", ["ev_2"])]),
    ref_snapshot(6),
    pool,
  )
  assert_true(
    ref_has_error(report, @document.ValidationCode::InsufficientSources),
    msg=report.render(),
  )
  assert_true(
    report.source_exemption() is None,
    msg="no waiver when files exist",
  )
  assert_true(
    report.render().contains("cited 3 distinct source files, required 5"),
    msg=report.render(),
  )
}

///|
test "reference validation counts a repeated source file only once" {
  let pool = [ref_evidence("ev_0", 0)]
  let report = @document.validate_references(
    ref_page([("fact", ["ev_0"]), ("inference", ["ev_0"]), ("fact", ["ev_0"])]),
    ref_snapshot(6),
    pool,
  )
  assert_true(
    ref_has_error(report, @document.ValidationCode::InsufficientSources),
    msg=report.render(),
  )
  assert_true(
    report.render().contains("cited 1 distinct source files"),
    msg=report.render(),
  )
}

///|
test "reference validation is deterministic for the same inputs" {
  let pool = [ref_evidence("ev_0", 0)]
  let page = ref_page([("fact", ["ev_0", "ev_missing"])])
  let snapshot = ref_snapshot(6)
  let first = @document.validate_references(page, snapshot, pool)
  let second = @document.validate_references(page, snapshot, pool)
  assert_true(first == second, msg="same inputs must yield an Eq report")
  assert_true(first.render() == second.render(), msg="same rendered report")
}

///|
test "page-scoped reference validation waives from the page scope, not the global snapshot" {
  let pool = [ref_evidence("ev_0", 0), ref_evidence("ev_1", 1)]
  let page = ref_page([("fact", ["ev_0"]), ("fact", ["ev_1"])])
  let snapshot = ref_snapshot(6)
  let waived = @document.validate_references_with_available_sources(
    page, snapshot, pool, 2,
  )
  assert_true(waived.is_ok(), msg=waived.render())
  assert_true(
    !ref_has_warning(waived, @document.ValidationCode::SourcesWaived),
    msg="small page scope exemption is recorded without an unavoidable warning",
  )
  match waived.source_exemption() {
    Some(exemption) => {
      assert_true(exemption.cited() == 2, msg="cited count")
      assert_true(exemption.available() == 2, msg="page scope count")
    }
    None => assert_true(false, msg="waiver must carry a SourceExemption")
  }
  let failed = @document.validate_references_with_available_sources(
    page, snapshot, pool, 6,
  )
  assert_true(
    ref_has_error(failed, @document.ValidationCode::InsufficientSources),
    msg="large page scope still requires five sources: " + failed.render(),
  )
  assert_true(
    failed.source_exemption() is None,
    msg="no exemption when the page scope has enough files",
  )
}

///|
test "page-scoped reference validation accepts five distinct paths in the page scope" {
  let pool = [
    ref_evidence("ev_0", 0),
    ref_evidence("ev_1", 1),
    ref_evidence("ev_2", 2),
    ref_evidence("ev_3", 3),
    ref_evidence("ev_4", 4),
  ]
  let page = ref_page([
    ("fact", ["ev_0"]),
    ("fact", ["ev_1"]),
    ("fact", ["ev_2"]),
    ("fact", ["ev_3"]),
    ("fact", ["ev_4"]),
  ])
  let report = @document.validate_references_with_available_sources(
    page,
    ref_snapshot(6),
    pool,
    6,
  )
  assert_true(report.is_ok(), msg=report.render())
  assert_true(report.source_exemption() is None, msg="no waiver needed")
}

///|
test "reference validation counts sources cited by extended blocks" {
  let pool = [
    ref_evidence("ev_0", 0),
    ref_evidence("ev_1", 1),
    ref_evidence("ev_2", 2),
    ref_evidence("ev_3", 3),
    ref_evidence("ev_4", 4),
  ]
  let json = "{\"schema_version\":1,\"page_id\":\"page/one\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"ev_0\"]}," +
    "{\"type\":\"table\",\"headers\":[\"A\"],\"rows\":[[\"1\"]],\"evidence_ids\":[\"ev_1\"]}," +
    "{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"x\",\"evidence_ids\":[\"ev_2\"]}," +
    "{\"type\":\"list\",\"ordered\":false,\"items\":[\"a\"],\"evidence_ids\":[\"ev_3\"]}," +
    "{\"type\":\"callout\",\"kind\":\"note\",\"text\":\"t\",\"evidence_ids\":[\"ev_4\"]}," +
    "{\"type\":\"citation\",\"evidence_ids\":[\"ev_0\"]}]}"
  let page = match @document.PageIr::parse_json(json) {
    Ok(p) => p
    Err(e) =>
      abort("test fixture: legal extended page rejected: " + e.message())
  }
  let report = @document.validate_references(page, ref_snapshot(6), pool)
  assert_true(report.is_ok(), msg=report.render())
  assert_true(report.warnings().length() == 0, msg=report.render())
  assert_true(report.source_exemption() is None, msg="five distinct sources")
}

///|
test "reference validation reports unknown ids in extended blocks with location" {
  let json = "{\"schema_version\":1,\"page_id\":\"page/one\",\"confidence\":\"high\",\"blocks\":[" +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"ev_missing\"]}," +
    "{\"type\":\"table\",\"headers\":[\"A\"],\"rows\":[[\"1\"]],\"evidence_ids\":[\"ev_0\"]}]}"
  let page = match @document.PageIr::parse_json(json) {
    Ok(p) => p
    Err(e) =>
      abort("test fixture: legal extended page rejected: " + e.message())
  }
  let report = @document.validate_references(page, ref_snapshot(5), [
    ref_evidence("ev_0", 0),
  ])
  assert_true(
    ref_has_error(report, @document.ValidationCode::UnknownEvidenceId),
    msg=report.render(),
  )
  assert_true(
    report.render().contains("blocks[1].evidence_ids[0]"),
    msg=report.render(),
  )
}
