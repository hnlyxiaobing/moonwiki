// Blackbox L0 tests for PackagePath (contract: core:graph@v1).

///|
test "PackagePath parse accepts the repository root as the empty string" {
  match @graph.PackagePath::parse("") {
    Ok(path) => {
      assert_true(path.to_string() == "", msg="root text")
      assert_true(path.is_root(), msg="is root")
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "PackagePath parse preserves a valid relative path" {
  match @graph.PackagePath::parse("packages/core") {
    Ok(path) => {
      assert_true(path.to_string() == "packages/core", msg="preserved")
      assert_true(!path.is_root(), msg="not root")
    }
    Err(error) => assert_true(false, msg=error.message())
  }
}

///|
test "PackagePath parse rejects dot-dot segments" {
  match @graph.PackagePath::parse("../outside") {
    Ok(_) => assert_true(false, msg="dot-dot must be rejected")
    Err(error) =>
      assert_true(
        error.message().contains("invalid package path"),
        msg=error.message(),
      )
  }
}

///|
test "PackagePath parse rejects absolute paths" {
  match @graph.PackagePath::parse("/absolute") {
    Ok(_) => assert_true(false, msg="absolute must be rejected")
    Err(_) => assert_true(true, msg="rejected")
  }
}

///|
test "PackagePath ordering puts the root first" {
  let root = match @graph.PackagePath::parse("") {
    Ok(path) => path
    Err(_) => abort("root fixture")
  }
  let child = match @graph.PackagePath::parse("a") {
    Ok(path) => path
    Err(_) => abort("child fixture")
  }
  assert_true(root.compare(child) < 0, msg="root before child")
  assert_true(child.compare(root) > 0, msg="child after root")
}

///|
test "PackagePath ordering is code-unit lexicographic" {
  let upper = match @graph.PackagePath::parse("Pkg/a") {
    Ok(path) => path
    Err(_) => abort("upper fixture")
  }
  let lower = match @graph.PackagePath::parse("pkg/a") {
    Ok(path) => path
    Err(_) => abort("lower fixture")
  }
  assert_true(upper.compare(lower) < 0, msg="uppercase sorts first")
}

///|
test "PackagePath ordering is stable for equal paths" {
  let first = match @graph.PackagePath::parse("src/core") {
    Ok(path) => path
    Err(_) => abort("first fixture")
  }
  let second = match @graph.PackagePath::parse("src/core") {
    Ok(path) => path
    Err(_) => abort("second fixture")
  }
  assert_true(first.compare(second) == 0, msg="equal")
  assert_true(first == second, msg="Eq")
}

///|
test "is_skipped_evidence_path skips test, fixture and archive directories" {
  assert_true(
    @graph.is_skipped_evidence_path("scripts/testdata/audit_deps/a.mbt"),
    msg="testdata directory",
  )
  assert_true(
    @graph.is_skipped_evidence_path("fixtures/pkg/src/a.ts"),
    msg="fixtures directory",
  )
  assert_true(
    !@graph.is_skipped_evidence_path("tests/a_test.mbt"),
    msg="tests directory is allowed as evidence under L1-7",
  )
  assert_true(
    @graph.is_skipped_evidence_path("docs/tasks/old/t1.md"),
    msg="archived tasks directory",
  )
  assert_true(
    @graph.is_skipped_evidence_path(".dsh/skills/x/SKILL.md"),
    msg=".dsh directory",
  )
  assert_true(
    @graph.is_skipped_evidence_path(".qoder/repowiki/zh/content/a.md"),
    msg=".qoder directory",
  )
  assert_true(
    !@graph.is_skipped_evidence_path("src/core/model/path.mbt"),
    msg="src",
  )
  assert_true(!@graph.is_skipped_evidence_path("README.md"), msg="root file")
  assert_true(!@graph.is_skipped_evidence_path(""), msg="empty path")
}

///|
test "is_skipped_evidence_path never treats the file name as a directory" {
  assert_true(!@graph.is_skipped_evidence_path("test"), msg="file named test")
  assert_true(
    !@graph.is_skipped_evidence_path("docs/tasks"),
    msg="file named tasks under docs is not an archived directory",
  )
  assert_true(
    @graph.is_skipped_evidence_path("docs/tasks/a.md"),
    msg="tasks below docs is a directory",
  )
}
