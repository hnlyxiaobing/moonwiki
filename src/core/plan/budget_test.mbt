///|
fn one_file_snapshot(
  path_str : String,
  size : Int32,
) -> Result[@model.Snapshot, @model.ModelError] {
  let rp = match @model.RepoPath::parse(path_str) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let entry = match
    @model.FileEntry::make(
      rp,
      size,
      "text",
      @model.FileKind::Source,
      "hash-1",
      true,
      None,
      @model.Sensitivity::Normal,
    ) {
    Ok(e) => e
    Err(e) => return Err(e)
  }
  @model.Snapshot::make(
    "snap-budget",
    None,
    @model.SourceKind::LocalDirectory,
    "",
    "pol-budget",
    "man-budget",
    [entry],
  )
}

///|
fn parse_root(s : String) -> @graph.PackagePath {
  match @graph.PackagePath::parse(s) {
    Ok(p) => p
    Err(e) => abort("valid path must parse: " + e.message())
  }
}

///|
test "estimate_tokens: Architecture kind applies 1.5x multiplier" {
  match one_file_snapshot("src/main.mbt", 120) {
    Ok(snap) => {
      let root = parse_root("src")
      let result = @plan.estimate_tokens(snap, root, @plan.Architecture, 2.0)
      assert_true(result == 90, msg="expected 90, got " + result.to_string())
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "estimate_tokens: Entry kind applies 1.3x multiplier" {
  match one_file_snapshot("src/main.mbt", 120) {
    Ok(snap) => {
      let root = parse_root("src")
      let result = @plan.estimate_tokens(snap, root, @plan.Entry, 2.0)
      assert_true(result == 78, msg="expected 78, got " + result.to_string())
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "estimate_tokens: CorePackage uses default 1.0x multiplier" {
  match one_file_snapshot("src/main.mbt", 100) {
    Ok(snap) => {
      let root = parse_root("src")
      let result = @plan.estimate_tokens(snap, root, @plan.CorePackage, 4.0)
      assert_true(result == 25, msg="expected 25, got " + result.to_string())
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "estimate_tokens: zero bytes_per_token yields zero tokens" {
  match one_file_snapshot("src/main.mbt", 120) {
    Ok(snap) => {
      let root = parse_root("src")
      let result = @plan.estimate_tokens(
        snap,
        root,
        @plan.ReferencedPackage,
        0.0,
      )
      assert_true(result == 0, msg="expected 0, got " + result.to_string())
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "estimate_tokens: negative bytes_per_token treated as zero" {
  match one_file_snapshot("src/main.mbt", 120) {
    Ok(snap) => {
      let root = parse_root("src")
      let result = @plan.estimate_tokens(
        snap,
        root,
        @plan.DependencyPackage,
        -3.0,
      )
      assert_true(result == 0, msg="expected 0, got " + result.to_string())
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "estimate_tokens: empty root path captures all eligible entries" {
  match one_file_snapshot("README.md", 120) {
    Ok(snap) => {
      let root = parse_root("")
      let result = @plan.estimate_tokens(snap, root, @plan.Architecture, 2.0)
      assert_true(
        result == 90,
        msg="expected 90 for root, got " + result.to_string(),
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "estimate_cost_cents: standard positive inputs" {
  let cost = @plan.estimate_cost_cents(1000, 0.002)
  assert_true(cost == 1, msg="expected 1, got " + cost.to_string())
}

///|
test "estimate_cost_cents: 2000 tokens at $0.005" {
  let cost = @plan.estimate_cost_cents(2000, 0.005)
  assert_true(cost == 1, msg="expected 1, got " + cost.to_string())
}

///|
test "estimate_cost_cents: fractional cost rounded up" {
  let cost = @plan.estimate_cost_cents(1500, 0.001)
  assert_true(cost == 1, msg="expected 1, got " + cost.to_string())
}

///|
test "estimate_cost_cents: negative price treated as zero" {
  let cost = @plan.estimate_cost_cents(5000, -0.01)
  assert_true(cost == 0, msg="expected 0, got " + cost.to_string())
}

///|
test "estimate_cost_cents: zero tokens yields zero" {
  let cost = @plan.estimate_cost_cents(0, 0.1)
  assert_true(cost == 0, msg="expected 0, got " + cost.to_string())
}

///|
test "estimate_cost_cents: zero price yields zero" {
  let cost = @plan.estimate_cost_cents(500, 0.0)
  assert_true(cost == 0, msg="expected 0, got " + cost.to_string())
}

///|
test "estimate_attempt_reserve_tokens: prompt chars/4 + output + safety" {
  let reserve = @plan.estimate_attempt_reserve_tokens(10_000L, 8_192L)
  assert_eq(reserve, 10_756L)
  assert_eq(@plan.estimate_attempt_reserve_tokens(0L, 0L), 64L)
  assert_eq(@plan.estimate_attempt_reserve_tokens(0L, -10L), 64L)
}

///|
test "estimate_attempt_reserve_tokens: large package proxy does not equal prompt reserve" {
  match one_file_snapshot("src/main.mbt", 1_001_764) {
    Ok(snap) => {
      let root = parse_root("src")
      let planner = @plan.estimate_tokens(snap, root, @plan.CorePackage, 4.0)
      assert_eq(planner, 250_441L)
      let attempt = @plan.estimate_attempt_reserve_tokens(50_000L, 8_192L)
      assert_eq(attempt, 20_756L)
      assert_true(
        attempt < 50_000L && attempt < planner,
        msg="attempt reserve must reflect the prompt, not package bytes",
      )
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "estimate_bounded_page_tokens caps evidence at selector character budget" {
  assert_eq(
    @plan.estimate_bounded_page_tokens(1_001_764L, @plan.CorePackage, 4.0),
    10_000L,
  )
  assert_eq(
    @plan.estimate_bounded_page_tokens(1_001_764L, @plan.Architecture, 4.0),
    18_000L,
  )
  assert_eq(
    @plan.estimate_bounded_page_tokens(1_000_000L, @plan.Entry, 4.0),
    13_000L,
  )
  assert_eq(
    @plan.estimate_bounded_page_tokens(120L, @plan.Architecture, 2.0),
    90L,
  )
  assert_eq(
    @plan.estimate_bounded_page_tokens(120L, @plan.CorePackage, 4.0),
    30L,
  )
  assert_eq(@plan.estimate_bounded_page_tokens(0L, @plan.CorePackage, 4.0), 0L)
  assert_eq(
    @plan.estimate_bounded_page_tokens(-50L, @plan.CorePackage, 4.0),
    0L,
  )
  assert_eq(
    @plan.estimate_bounded_page_tokens(1000L, @plan.CorePackage, 0.0),
    0L,
  )
}
