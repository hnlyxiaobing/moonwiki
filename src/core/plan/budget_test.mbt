// Blackbox L0 tests for budget estimation helpers (contract: core:plan@v1).

///|
/// Fixture: a minimal snapshot with exactly one eligible file of known size.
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
/// Fixture: parse a package root path string, aborting only on impossible input.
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
      // bytes_per_token = 2.0, raw tokens = ceil(120 / 2.0) = 60, scaled ceil(60 * 1.5) = 90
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
      // ceil(60 * 1.3) = ceil(78.0) = 78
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
      // ceil(100 / 4.0) = 25, ceil(25 * 1.0) = 25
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
      // ceil(60 * 1.5) = 90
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
  // 1000 tokens, price $0.002 per 1k token → 1000 / 1000 * 0.002 * 100 = 0.2
  // ceil(0.2) = 1 cent
  let cost = @plan.estimate_cost_cents(1000, 0.002)
  assert_true(cost == 1, msg="expected 1, got " + cost.to_string())
}

///|
test "estimate_cost_cents: 2000 tokens at $0.005" {
  // 2000 / 1000 * 0.005 * 100 = 1.0 → ceil(1.0) = 1
  let cost = @plan.estimate_cost_cents(2000, 0.005)
  assert_true(cost == 1, msg="expected 1, got " + cost.to_string())
}

///|
test "estimate_cost_cents: fractional cost rounded up" {
  // 1500 tokens, $0.001 per 1k → 1500/1000 * 0.001 * 100 = 0.15 → ceil = 1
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
