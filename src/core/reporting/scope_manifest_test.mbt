// Blackbox L0 tests for the scope manifest contract.

///|
fn score(entry : String, basis_points : Int32) -> @reporting.PackageScore {
  match @reporting.PackageScore::make(entry, basis_points) {
    Ok(value) => value
    Err(e) => abort("fixture: score rejected: " + e.message())
  }
}

///|
fn exclusion(entry : String, reason : String) -> @reporting.ScopeExclusion {
  match @reporting.ScopeExclusion::make(entry, reason) {
    Ok(value) => value
    Err(e) => abort("fixture: exclusion rejected: " + e.message())
  }
}

///|
fn base_scope() -> @reporting.ScopeManifest {
  match
    @reporting.ScopeManifest::make(
      1,
      @reporting.ScopeMode::Auto,
      ["pkg/b", "pkg/a"],
      [exclusion("pkg/c", "below score threshold")],
      ["pkg/a"],
      ["pkg/b"],
      [score("pkg/b", 5000), score("pkg/a", 9000), score("pkg/c", 100)],
      10,
      true,
    ) {
    Ok(value) => value
    Err(e) => abort("fixture: scope manifest rejected: " + e.message())
  }
}

///|
test "scope manifest exposes canonical sorted selections" {
  let manifest = base_scope()
  assert_eq(manifest.schema_version(), 1)
  assert_true(manifest.mode() == @reporting.ScopeMode::Auto, msg="mode")
  assert_eq(manifest.selected_packages().length(), 2)
  assert_eq(manifest.selected_packages()[0], "pkg/a")
  assert_eq(manifest.selected_packages()[1], "pkg/b")
  assert_eq(manifest.deep_packages()[0], "pkg/a")
  assert_eq(manifest.thin_packages()[0], "pkg/b")
  assert_eq(manifest.excluded().length(), 1)
  assert_eq(manifest.excluded()[0].package_path(), "pkg/c")
  assert_eq(manifest.excluded()[0].reason(), "below score threshold")
  assert_eq(manifest.scores().length(), 3)
  assert_eq(manifest.scores()[0].package_path(), "pkg/a")
  assert_eq(manifest.scores()[0].score_basis_points(), 9000)
  assert_eq(manifest.scores()[2].package_path(), "pkg/c")
  assert_eq(manifest.budget_pages(), 10)
  assert_true(manifest.contracted(), msg="contracted")
}

///|
test "scope manifest JSON is complete and deterministic" {
  let first = base_scope().to_json()
  let second = base_scope().to_json()
  assert_eq(first, second)
  let keys : Array[String] = [
    "\"schema_version\":1", "\"mode\":\"auto\"", "\"selected_packages\":[\"pkg/a\",\"pkg/b\"]",
    "\"excluded_packages\":[{\"package\":\"pkg/c\",\"reason\":\"below score threshold\"}]",
    "\"deep_packages\":[\"pkg/a\"]", "\"thin_packages\":[\"pkg/b\"]", "\"scores\":[{\"package\":\"pkg/a\",\"score_basis_points\":9000}",
    "\"budget_pages\":10", "\"contracted\":true",
  ]
  for key in keys {
    assert_true(first.contains(key), msg="missing " + key)
  }
}

///|
test "scope manifest rejects unsupported schema versions" {
  match
    @reporting.ScopeManifest::make(
      2,
      @reporting.ScopeMode::Auto,
      [],
      [],
      [],
      [],
      [],
      0,
      false,
    ) {
    Ok(_) => abort("fixture: version 2 must be rejected")
    Err(e) => assert_eq(e.message(), "unsupported schema_version: 2")
  }
}

///|
test "scope manifest rejects a deep package outside the selection" {
  match
    @reporting.ScopeManifest::make(
      1,
      @reporting.ScopeMode::Auto,
      ["pkg/a"],
      [],
      ["pkg/b"],
      [],
      [],
      10,
      false,
    ) {
    Ok(_) => abort("fixture: unselected deep package must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "invalid scope manifest: deep package not selected: pkg/b",
      )
  }
}

///|
test "scope manifest rejects a thin package outside the selection" {
  match
    @reporting.ScopeManifest::make(
      1,
      @reporting.ScopeMode::Auto,
      ["pkg/a"],
      [],
      [],
      ["pkg/b"],
      [],
      10,
      false,
    ) {
    Ok(_) => abort("fixture: unselected thin package must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "invalid scope manifest: thin package not selected: pkg/b",
      )
  }
}

///|
test "scope manifest rejects a package that is both deep and thin" {
  match
    @reporting.ScopeManifest::make(
      1,
      @reporting.ScopeMode::Auto,
      ["pkg/a"],
      [],
      ["pkg/a"],
      ["pkg/a"],
      [],
      10,
      false,
    ) {
    Ok(_) => abort("fixture: deep/thin overlap must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "invalid scope manifest: package both deep and thin: pkg/a",
      )
  }
}

///|
test "scope manifest rejects a package both selected and excluded" {
  match
    @reporting.ScopeManifest::make(
      1,
      @reporting.ScopeMode::Auto,
      ["pkg/a"],
      [exclusion("pkg/a", "manual exclusion")],
      [],
      [],
      [],
      10,
      false,
    ) {
    Ok(_) => abort("fixture: selected/excluded overlap must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "invalid scope manifest: package both selected and excluded: pkg/a",
      )
  }
}

///|
test "scope manifest rejects duplicate exclusions and scores" {
  match
    @reporting.ScopeManifest::make(
      1,
      @reporting.ScopeMode::Auto,
      ["pkg/a"],
      [exclusion("pkg/c", "one"), exclusion("pkg/c", "two")],
      [],
      [],
      [],
      10,
      false,
    ) {
    Ok(_) => abort("fixture: duplicate exclusion must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "invalid scope manifest: duplicate exclusion: pkg/c",
      )
  }
  match
    @reporting.ScopeManifest::make(
      1,
      @reporting.ScopeMode::Auto,
      ["pkg/a"],
      [],
      [],
      [],
      [score("pkg/a", 100), score("pkg/a", 200)],
      10,
      false,
    ) {
    Ok(_) => abort("fixture: duplicate score must be rejected")
    Err(e) =>
      assert_eq(e.message(), "invalid scope manifest: duplicate score: pkg/a")
  }
}

///|
test "package scores are bounded basis points" {
  match @reporting.PackageScore::make("pkg/a", 10001) {
    Ok(_) => abort("fixture: out-of-range score must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "invalid scope manifest: score out of range: pkg/a",
      )
  }
  match @reporting.PackageScore::make("pkg/a", -1) {
    Ok(_) => abort("fixture: negative score must be rejected")
    Err(e) =>
      assert_eq(
        e.message(),
        "value must not be negative: scope.score.basis_points",
      )
  }
  match @reporting.PackageScore::make(" ", 10) {
    Ok(_) => abort("fixture: blank package must be rejected")
    Err(e) =>
      assert_eq(e.message(), "field must not be empty: scope.score.package")
  }
}

///|
test "scope manifest rejects negative page budgets" {
  match
    @reporting.ScopeManifest::make(
      1,
      @reporting.ScopeMode::All,
      ["pkg/a"],
      [],
      [],
      [],
      [],
      -1,
      false,
    ) {
    Ok(_) => abort("fixture: negative budget must be rejected")
    Err(e) =>
      assert_eq(e.message(), "value must not be negative: scope.budget_pages")
  }
}

///|
test "scope exclusions require a reason" {
  match @reporting.ScopeExclusion::make("pkg/c", "  ") {
    Ok(_) => abort("fixture: blank reason must be rejected")
    Err(e) =>
      assert_eq(e.message(), "field must not be empty: scope.excluded.reason")
  }
  match @reporting.ScopeExclusion::make(" ", "reason") {
    Ok(_) => abort("fixture: blank package must be rejected")
    Err(e) =>
      assert_eq(e.message(), "field must not be empty: scope.excluded.package")
  }
}

///|
test "scope mode spellings are canonical" {
  assert_eq(@reporting.ScopeMode::Auto.to_string(), "auto")
  assert_eq(@reporting.ScopeMode::All.to_string(), "all")
  assert_eq(@reporting.ScopeMode::Changed.to_string(), "changed")
  assert_eq(@reporting.ScopeMode::Packages.to_string(), "packages")
}
