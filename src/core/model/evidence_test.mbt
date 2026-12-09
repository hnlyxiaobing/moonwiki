// Blackbox L0 tests for Evidence (contract: core:model@v1).

///|
test "evidence make accepts a valid range and hashes" {
  match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) =>
      match @model.Evidence::make("ev-1", p, 1, 10, "h", "ex") {
        Ok(e) => {
          assert_true(e.evidence_id() == "ev-1", msg="evidence_id")
          assert_true(e.start_line() == 1, msg="start_line")
          assert_true(e.end_line() == 10, msg="end_line")
          assert_true(e.content_hash() == "h", msg="content_hash")
          assert_true(e.excerpt_hash() == "ex", msg="excerpt_hash")
          assert_true(e.path().to_string() == "src/a.mbt", msg="path preserved")
        }
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "evidence rejects empty evidence_id" {
  match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) =>
      match @model.Evidence::make("", p, 1, 5, "h", "ex") {
        Ok(_) => assert_true(false, msg="empty id must be rejected")
        Err(e) =>
          assert_true(e.message().contains("evidence_id"), msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "evidence rejects start_line below 1" {
  match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) =>
      match @model.Evidence::make("ev", p, 0, 5, "h", "ex") {
        Ok(_) => assert_true(false, msg="start 0 must be rejected")
        Err(e) =>
          assert_true(e.message().contains("line range"), msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "evidence rejects end_line before start_line" {
  match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) =>
      match @model.Evidence::make("ev", p, 5, 2, "h", "ex") {
        Ok(_) => assert_true(false, msg="inverted range must be rejected")
        Err(e) =>
          assert_true(e.message().contains("line range"), msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "evidence accepts a single-line range (start == end)" {
  match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) =>
      match @model.Evidence::make("ev", p, 3, 3, "h", "ex") {
        Ok(e) => assert_true(e.start_line() == e.end_line(), msg="single line")
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "evidence rejects empty content_hash" {
  match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) =>
      match @model.Evidence::make("ev", p, 1, 5, "", "ex") {
        Ok(_) => assert_true(false, msg="empty hash must be rejected")
        Err(e) =>
          assert_true(e.message().contains("content_hash"), msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "evidence rejects empty excerpt_hash" {
  match @model.RepoPath::parse("src/a.mbt") {
    Ok(p) =>
      match @model.Evidence::make("ev", p, 1, 5, "h", "") {
        Ok(_) => assert_true(false, msg="empty excerpt hash must be rejected")
        Err(e) =>
          assert_true(e.message().contains("excerpt_hash"), msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}
