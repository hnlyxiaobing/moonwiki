///|
test "--out relative stays a root-relative artifact prefix" {
  let t = unwrap_target(@cli.resolve_output_target("wiki"))
  assert_true(t.workspace_root == ".", msg="relative out keeps the cwd root")
  assert_true(t.out == "wiki", msg="relative name is unchanged")
  let canon = unwrap_target(@cli.resolve_output_target("docs/./wiki"))
  assert_true(canon.out == "docs/wiki", msg="empty and . segments are dropped")
  let backslash = unwrap_target(@cli.resolve_output_target("docs\\wiki"))
  assert_true(backslash.out == "docs/wiki", msg="backslashes are unified")
}

///|
test "--out Windows absolute path becomes an absolute publish root" {
  let t = unwrap_target(
    @cli.resolve_output_target("C:\\Users\\hnlyh\\Downloads\\moonwiki_repo"),
  )
  assert_true(
    t.workspace_root == "C:/Users/hnlyh/Downloads",
    msg="the absolute parent is the workspace root: " + t.workspace_root,
  )
  assert_true(t.out == "moonwiki_repo", msg="the final segment is relative")
}

///|
test "--out POSIX absolute path becomes an absolute publish root" {
  let t = unwrap_target(@cli.resolve_output_target("/home/me/out/wiki"))
  assert_true(t.workspace_root == "/home/me/out", msg="POSIX parent root")
  assert_true(t.out == "wiki", msg="final segment")
  let slash = unwrap_target(@cli.resolve_output_target("/wiki"))
  assert_true(slash.workspace_root == "/", msg="filesystem root parent")
  assert_true(slash.out == "wiki", msg="final segment at root")
}

///|
test "--out refuses unsafe shapes with actionable messages" {
  let cases : Array[(String, String)] = [
    ("", "--out must not be empty"),
    ("//server/share/wiki", "UNC"),
    ("C:relative", "drive-relative"),
    ("../escape", "'..' segment"),
    ("a/../b", "'..' segment"),
    ("a/CON", "reserved Windows name"),
    ("a/b<d", "illegal character"),
    ("a/b.", "dot or space"),
  ]
  for case in cases {
    match @cli.resolve_output_target(case.0) {
      Ok(_) => abort("unsafe --out must be refused: " + case.0)
      Err(message) =>
        assert_true(
          message.contains(case.1),
          msg="actionable diagnostic for " + case.0 + ": " + message,
        )
    }
  }
}

///|
test "--out refuses to write into .git and .moonwiki internal directories" {
  let refused : Array[String] = [
    ".git", ".git/refs/heads", ".GIT/hooks", "foo/.git/objects", ".moonwiki", ".moonwiki/state.json",
    "docs/.moonwiki/x", "C:\\ws\\.git\\refs\\heads",
  ]
  for raw in refused {
    match @cli.resolve_output_target(raw) {
      Ok(_) => abort("internal directory --out must be refused: " + raw)
      Err(message) =>
        assert_true(
          message.contains("forbidden segment"),
          msg="actionable diagnostic for " + raw + ": " + message,
        )
    }
  }
  let allowed : Array[String] = [".github/wiki", "docs/wiki", "repo.git/out"]
  for raw in allowed {
    match @cli.resolve_output_target(raw) {
      Ok(_) => ()
      Err(message) =>
        abort("legitimate --out must be accepted: " + raw + ": " + message)
    }
  }
}

///|
test "nested relative --out depth keeps relative source links valid" {
  let t = unwrap_target(@cli.resolve_output_target("wiki/v2"))
  assert_true(t.workspace_root == ".", msg="nested relative out keeps cwd root")
  assert_true(t.out == "wiki/v2", msg="nested relative out preserved")
  let ok = @cli.resolve_output_target_for_source_links("wiki/v2", None)
  match ok {
    Ok(target) =>
      assert_true(target.out == "wiki/v2", msg="relative nested out accepted")
    Err(e) => abort("relative nested --out must be accepted: " + e)
  }
}

///|
test "absolute --out is refused with relative source links" {
  match
    @cli.resolve_output_target_for_source_links(
      "C:\\Users\\hnlyh\\Downloads\\moonwiki_repo",
      None,
    ) {
    Ok(_) => abort("absolute --out with relative links must be refused")
    Err(message) =>
      assert_true(
        message.contains("relative source links") &&
        message.contains("--source-links none"),
        msg="actionable diagnostic: " + message,
      )
  }
  match
    @cli.resolve_output_target_for_source_links(
      "C:\\Users\\hnlyh\\Downloads\\moonwiki_repo",
      Some("none"),
    ) {
    Ok(target) =>
      assert_true(
        target.workspace_root == "C:/Users/hnlyh/Downloads" &&
        target.out == "moonwiki_repo",
        msg="absolute --out works when links are disabled",
      )
    Err(e) => abort("absolute --out with --source-links none: " + e)
  }
  match
    @cli.resolve_output_target_for_source_links(
      "/home/me/out/wiki",
      Some("relative"),
    ) {
    Ok(_) => abort("POSIX absolute --out with relative links must be refused")
    Err(message) =>
      assert_true(
        message.contains("absolute or external"),
        msg="POSIX diagnostic: " + message,
      )
  }
}

///|
test "op_fs_path joins an absolute root without double separators" {
  assert_true(
    @cli.op_fs_path("C:/Users/me", "wiki/00-a.md") == "C:/Users/me/wiki/00-a.md",
    msg="absolute root join",
  )
  assert_true(
    @cli.op_fs_path(".", "wiki/00-a.md") == "wiki/00-a.md",
    msg="cwd root join",
  )
  assert_true(
    @cli.op_fs_path("/", "wiki/00-a.md") == "/wiki/00-a.md",
    msg="root slash join",
  )
}

///|
fn unwrap_target(r : Result[@cli.OutputTarget, String]) -> @cli.OutputTarget {
  match r {
    Ok(t) => t
    Err(e) => abort("unexpected --out refusal: " + e)
  }
}
