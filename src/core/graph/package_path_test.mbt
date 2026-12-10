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
