// Blackbox L0 tests for FileEntry / Snapshot / check_evidence
// (contract: core:model@v1).

///|
/// Build a FileEntry from a path string; returns Result so failures surface
/// as `Err` rather than panicking the test harness.
fn make_entry(
  path : String,
  hash : String,
  eligible : Bool,
  skip : String?,
) -> Result[@model.FileEntry, @model.ModelError] {
  match @model.RepoPath::parse(path) {
    Ok(p) =>
      @model.FileEntry::make(
        p,
        10,
        "moonbit",
        @model.FileKind::Source,
        hash,
        eligible,
        skip,
        @model.Sensitivity::Normal,
      )
    Err(e) => Err(e)
  }
}

///|
test "FileEntry make accepts an eligible entry" {
  match make_entry("src/a.mbt", "h", true, None) {
    Ok(e) => {
      assert_true(e.path().to_string() == "src/a.mbt", msg="path")
      assert_true(e.content_hash() == "h", msg="hash")
      assert_true(e.eligible(), msg="eligible")
      assert_true(e.skip_reason() == None, msg="no skip reason")
      assert_true(e.size() == 10, msg="size")
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "FileEntry make accepts an ineligible entry with a reason" {
  match make_entry("src/a.mbt", "h", false, Some("binary")) {
    Ok(e) => {
      assert_true(e.eligible() == false, msg="not eligible")
      match e.skip_reason() {
        Some(r) => assert_true(r == "binary", msg="skip reason preserved")
        None => assert_true(false, msg="expected Some skip reason")
      }
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "FileEntry rejects empty content_hash" {
  match make_entry("src/a.mbt", "", true, None) {
    Ok(_) => assert_true(false, msg="empty hash must be rejected")
    Err(e) => assert_true(e.message().contains("content_hash"), msg=e.message())
  }
}

///|
test "FileEntry rejects negative size" {
  match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) =>
      match
        @model.FileEntry::make(
          p,
          -1,
          "m",
          @model.FileKind::Source,
          "h",
          true,
          None,
          @model.Sensitivity::Normal,
        ) {
        Ok(_) => assert_true(false, msg="negative size must be rejected")
        Err(e) => assert_true(e.message().contains("size"), msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "FileEntry rejects ineligible without skip_reason" {
  match make_entry("src/a.mbt", "h", false, None) {
    Ok(_) => assert_true(false, msg="must require skip reason")
    Err(e) => assert_true(e.message().contains("non-empty"), msg=e.message())
  }
}

///|
test "FileEntry rejects eligible with skip_reason" {
  match make_entry("src/a.mbt", "h", true, Some("x")) {
    Ok(_) => assert_true(false, msg="eligible must not carry skip reason")
    Err(e) =>
      assert_true(e.message().contains("must not carry"), msg=e.message())
  }
}

///|
test "Snapshot make accepts a valid Git snapshot with commit" {
  match make_entry("src/a.mbt", "h", true, None) {
    Ok(e) =>
      match
        @model.Snapshot::make(
          "snap",
          Some("abc"),
          @model.SourceKind::Git,
          "",
          "pol",
          "man",
          [e],
        ) {
        Ok(s) => {
          assert_true(s.snapshot_id() == "snap", msg="id")
          match s.commit() {
            Some(c) => assert_true(c == "abc", msg="commit")
            None => assert_true(false, msg="expected Some commit")
          }
          assert_true(
            s.source_kind() == @model.SourceKind::Git,
            msg="source_kind",
          )
          assert_true(s.subdir() == "", msg="subdir")
          assert_true(s.inventory_policy_hash() == "pol", msg="policy")
          assert_true(s.manifest_hash() == "man", msg="manifest")
          assert_true(s.entry_count() == 1, msg="entry_count")
        }
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "Snapshot make accepts a LocalDirectory snapshot without commit" {
  match make_entry("src/a.mbt", "h", true, None) {
    Ok(e) =>
      match
        @model.Snapshot::make(
          "snap",
          None,
          @model.SourceKind::LocalDirectory,
          "pkg",
          "pol",
          "man",
          [e],
        ) {
        Ok(s) => {
          assert_true(s.commit() == None, msg="no commit")
          assert_true(s.subdir() == "pkg", msg="subdir")
        }
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "Snapshot rejects empty snapshot_id" {
  match make_entry("src/a.mbt", "h", true, None) {
    Ok(e) =>
      match
        @model.Snapshot::make(
          "",
          None,
          @model.SourceKind::Git,
          "",
          "pol",
          "man",
          [e],
        ) {
        Ok(_) => assert_true(false, msg="empty id rejected")
        Err(e) =>
          assert_true(e.message().contains("snapshot_id"), msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "Snapshot rejects empty inventory_policy_hash" {
  match make_entry("src/a.mbt", "h", true, None) {
    Ok(e) =>
      match
        @model.Snapshot::make(
          "s",
          None,
          @model.SourceKind::Git,
          "",
          "",
          "man",
          [e],
        ) {
        Ok(_) => assert_true(false, msg="empty policy rejected")
        Err(e) =>
          assert_true(
            e.message().contains("inventory_policy_hash"),
            msg=e.message(),
          )
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "Snapshot rejects empty manifest_hash" {
  match make_entry("src/a.mbt", "h", true, None) {
    Ok(e) =>
      match
        @model.Snapshot::make(
          "s",
          None,
          @model.SourceKind::Git,
          "",
          "pol",
          "",
          [e],
        ) {
        Ok(_) => assert_true(false, msg="empty manifest rejected")
        Err(e) =>
          assert_true(e.message().contains("manifest_hash"), msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "Snapshot rejects invalid subdir" {
  match make_entry("src/a.mbt", "h", true, None) {
    Ok(e) =>
      match
        @model.Snapshot::make(
          "s",
          None,
          @model.SourceKind::Git,
          "../escape",
          "pol",
          "man",
          [e],
        ) {
        Ok(_) => assert_true(false, msg="bad subdir rejected")
        Err(e) => assert_true(e.message().contains("subdir"), msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "Snapshot rejects LocalDirectory with a commit" {
  match make_entry("src/a.mbt", "h", true, None) {
    Ok(e) =>
      match
        @model.Snapshot::make(
          "s",
          Some("abc"),
          @model.SourceKind::LocalDirectory,
          "",
          "pol",
          "man",
          [e],
        ) {
        Ok(_) => assert_true(false, msg="LocalDirectory commit rejected")
        Err(e) => assert_true(e.message().contains("commit"), msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "Snapshot rejects duplicate paths (case-sensitive)" {
  match
    (
      make_entry("src/a.mbt", "h1", true, None),
      make_entry("src/a.mbt", "h2", true, None),
    ) {
    (Ok(a), Ok(b)) =>
      match
        @model.Snapshot::make(
          "s",
          None,
          @model.SourceKind::Git,
          "",
          "pol",
          "man",
          [a, b],
        ) {
        Ok(_) => assert_true(false, msg="duplicate rejected")
        Err(e) =>
          assert_true(e.message().contains("duplicate"), msg=e.message())
      }
    _ => assert_true(false, msg="entries should build")
  }
}

///|
test "Snapshot entries are sorted case-sensitively" {
  match @model.sample_snapshot() {
    Ok(s) => {
      let view = s.entries()
      assert_true(view.length() == 5, msg="five entries")
      assert_true(view[0].path().to_string() == "README.md", msg="README first")
      assert_true(
        view[1].path().to_string() == "docs/notes.md",
        msg="docs second",
      )
      assert_true(
        view[2].path().to_string() == "src/Util.mbt",
        msg="Util before lib",
      )
      assert_true(
        view[3].path().to_string() == "src/lib.mbt",
        msg="lib before util_test",
      )
      assert_true(
        view[4].path().to_string() == "src/util_test.mbt",
        msg="util_test last",
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "Snapshot find_entry finds an eligible entry" {
  match @model.sample_snapshot() {
    Ok(s) =>
      match @model.RepoPath::parse("src/lib.mbt") {
        Ok(p) =>
          match s.find_entry(p) {
            Some(e) =>
              assert_true(e.content_hash() == "h-lib", msg="found entry hash")
            None => assert_true(false, msg="should find entry")
          }
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "Snapshot find_entry returns None for absent path" {
  match @model.sample_snapshot() {
    Ok(s) =>
      match @model.RepoPath::parse("missing.mbt") {
        Ok(p) => assert_true(s.find_entry(p) == None, msg="absent -> None")
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "check_evidence passes when evidence matches an eligible entry" {
  match (@model.sample_snapshot(), @model.sample_evidence()) {
    (Ok(s), Ok(ev)) =>
      match s.check_evidence(ev) {
        Ok(_) => assert_true(true, msg="valid evidence accepted")
        Err(e) => assert_true(false, msg=e.message())
      }
    _ => assert_true(false, msg="samples should build")
  }
}

///|
test "check_evidence rejects evidence for an absent path" {
  match @model.sample_snapshot() {
    Ok(s) =>
      match @model.RepoPath::parse("nope.mbt") {
        Ok(p) =>
          match @model.Evidence::make("ev-x", p, 1, 2, "h", "ex") {
            Ok(ev) =>
              match s.check_evidence(ev) {
                Ok(_) => assert_true(false, msg="absent path rejected")
                Err(e) =>
                  assert_true(
                    e.message().contains("not found"),
                    msg=e.message(),
                  )
              }
            Err(e) => assert_true(false, msg=e.message())
          }
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "check_evidence rejects evidence anchored on an ineligible entry" {
  match @model.sample_snapshot() {
    Ok(s) =>
      match @model.RepoPath::parse("docs/notes.md") {
        Ok(p) =>
          match @model.Evidence::make("ev-x", p, 1, 2, "h-notes", "ex") {
            Ok(ev) =>
              match s.check_evidence(ev) {
                Ok(_) => assert_true(false, msg="ineligible rejected")
                Err(e) =>
                  assert_true(
                    e.message().contains("not eligible"),
                    msg=e.message(),
                  )
              }
            Err(e) => assert_true(false, msg=e.message())
          }
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "check_evidence rejects a content hash mismatch" {
  match @model.sample_snapshot() {
    Ok(s) =>
      match @model.RepoPath::parse("src/lib.mbt") {
        Ok(p) =>
          match @model.Evidence::make("ev-x", p, 1, 2, "h-other", "ex") {
            Ok(ev) =>
              match s.check_evidence(ev) {
                Ok(_) => assert_true(false, msg="mismatch rejected")
                Err(e) =>
                  assert_true(
                    e.message().contains("does not match"),
                    msg=e.message(),
                  )
              }
            Err(e) => assert_true(false, msg=e.message())
          }
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "Snapshot accepts case-different paths as distinct entries" {
  match
    (
      make_entry("src/Util.mbt", "h1", true, None),
      make_entry("src/util.mbt", "h2", true, None),
    ) {
    (Ok(a), Ok(b)) =>
      match
        @model.Snapshot::make(
          "s",
          None,
          @model.SourceKind::Git,
          "",
          "pol",
          "man",
          [a, b],
        ) {
        Ok(s) => {
          assert_true(s.entry_count() == 2, msg="both distinct entries kept")
          match @model.RepoPath::parse("src/util.mbt") {
            Ok(p) => assert_true(s.find_entry(p) != None, msg="util found")
            Err(e) => assert_true(false, msg=e.message())
          }
        }
        Err(e) => assert_true(false, msg=e.message())
      }
    _ => assert_true(false, msg="entries should build")
  }
}
