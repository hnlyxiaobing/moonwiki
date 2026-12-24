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

///|
test "estimate_attempt_reserve_tokens: prompt chars/4 + output + safety" {
  // 10 000 prompt chars -> 2500 input tokens + 64 safety + 8192 output = 10756
  let reserve = @plan.estimate_attempt_reserve_tokens(10_000L, 8_192L)
  assert_eq(reserve, 10_756L)
  // Empty prompt still carries the small safety margin; negative output clamps.
  assert_eq(@plan.estimate_attempt_reserve_tokens(0L, 0L), 64L)
  assert_eq(@plan.estimate_attempt_reserve_tokens(0L, -10L), 64L)
}

///|
test "estimate_attempt_reserve_tokens: large package proxy does not equal prompt reserve" {
  // A package-byte proxy of ~250 000 tokens for a small prompt with 8192 output
  // must stay in the request-level ~20k range instead of the planner estimate.
  match one_file_snapshot("src/main.mbt", 1_001_764) {
    Ok(snap) => {
      let root = parse_root("src")
      let planner = @plan.estimate_tokens(snap, root, @plan.CorePackage, 4.0)
      assert_eq(planner, 250_441L)
      // 50 000 prompt chars -> 12 500 + 64 + 8192 = 20 756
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
