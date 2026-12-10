// Blackbox L0 tests for FakeGitAccess (contract: api:spi@v1 §5.4). Offline.

///|
fn bytes_of(s : String) -> Array[Byte] {
  @encoding/utf8.encode(s).to_array()
}

///|
fn fake() -> @spi.FakeGitAccess {
  must(@spi.FakeGitAccess::default(), "default fake")
}

///|
fn collect_manifest(stream : @spi.ManifestStream) -> Array[String] {
  let out : Array[String] = []
  let mut done = false
  while !done {
    match stream.next_batch(10) {
      Ok(batch) =>
        if batch.length() == 0 {
          done = true
        } else {
          let mut i = 0
          while i < batch.length() {
            out.push(batch[i].entry().path().to_string())
            i = i + 1
          }
        }
      Err(e) => abort("manifest pull => " + e.message())
    }
  }
  out
}

///|
test "default fixture materializes three sorted entries" {
  let g = fake()
  let handle = must(
    g.prepare(make_git_source(), make_policy(), make_token()),
    "prepare",
  )
  let stream = must(g.manifest(handle), "manifest")
  let paths = collect_manifest(stream)
  assert_true(paths.length() == 3, msg="three entries")
  // code-unit sorted: README.md (R=82) < docs/b.md (d=100) < src/a.mbt (s=115)
  assert_true(paths[0] == "README.md", msg="first")
  assert_true(paths[1] == "docs/b.md", msg="second")
  assert_true(paths[2] == "src/a.mbt", msg="third")
}

///|
test "repeated prepare yields distinct snapshot ids" {
  let g = fake()
  let h1 = must(g.prepare(make_git_source(), make_policy(), make_token()), "h1")
  let h2 = must(g.prepare(make_git_source(), make_policy(), make_token()), "h2")
  assert_true(h1.snapshot_id() != h2.snapshot_id(), msg="distinct ids")
  assert_true(g.entry_count() == 2, msg="entry count")
}

///|
test "pre-cancelled token aborts prepare with Cancelled and records nothing" {
  let g = fake()
  let token = make_token()
  token.cancel()
  match g.prepare(make_git_source(), make_policy(), token) {
    Err(Cancelled) => assert_true(true, msg="cancelled")
    _ => assert_true(false, msg="expected Cancelled")
  }
  assert_true(g.entry_count() == 0, msg="nothing prepared")
}

///|
test "prepare maps source kind and strips commit for local sources" {
  let g = fake()
  let h_local = must(
    g.prepare(make_local_source(), make_policy(), make_token()),
    "local",
  )
  assert_true(
    h_local.snapshot_id().length() > 0,
    msg="local handle id non-empty",
  )
  match g.snapshot_at(0) {
    Some(s) => {
      assert_true(
        s.source_kind() == @model.SourceKind::LocalDirectory,
        msg="local kind",
      )
      assert_true(s.commit() == None, msg="no commit for local")
    }
    None => assert_true(false, msg="snapshot missing")
  }
  let h_git = must(
    g.prepare(make_git_source(), make_policy(), make_token()),
    "git",
  )
  assert_true(h_git.snapshot_id().length() > 0, msg="git handle id non-empty")
  match g.snapshot_at(1) {
    Some(s) =>
      assert_true(s.source_kind() == @model.SourceKind::Git, msg="git kind")
    None => assert_true(false, msg="snapshot missing")
  }
}

///|
test "subdir is propagated into the prepared snapshot" {
  let g = fake()
  let src = must(
    @spi.Source::make_git("https://github.com/x/y.git", None, None, None, "pkg"),
    "src",
  )
  let _ = must(g.prepare(src, make_policy(), make_token()), "prepare subdir")
  match g.snapshot_at(0) {
    Some(s) => assert_true(s.subdir() == "pkg", msg="subdir propagated")
    None => assert_true(false, msg="snapshot missing")
  }
}

///|
test "manifest batches are bounded and an empty batch ends the stream" {
  let g = fake()
  let handle = must(
    g.prepare(make_git_source(), make_policy(), make_token()),
    "prepare",
  )
  let stream = must(g.manifest(handle), "manifest")
  let b1 = must(stream.next_batch(1), "b1")
  let b2 = must(stream.next_batch(1), "b2")
  let b3 = must(stream.next_batch(1), "b3")
  let b4 = must(stream.next_batch(1), "b4")
  assert_true(b1.length() == 1, msg="batch1 size")
  assert_true(b2.length() == 1, msg="batch2 size")
  assert_true(b3.length() == 1, msg="batch3 size")
  assert_true(b4.length() == 0, msg="empty = exhausted")
}

///|
test "manifest on unknown snapshot is SnapshotNotFound" {
  let g = fake()
  let bad = must(@spi.SnapshotHandle::make("nope"), "bad")
  match g.manifest(bad) {
    Err(SnapshotNotFound(_)) => assert_true(true, msg="not found")
    _ => assert_true(false, msg="expected SnapshotNotFound")
  }
}

///|
test "read returns full content and never exceeds byte_limit" {
  let g = fake()
  let handle = must(
    g.prepare(make_git_source(), make_policy(), make_token()),
    "prepare",
  )
  match g.read(handle, "README.md", 1000) {
    Ok(out) => {
      assert_true(!out.truncated(), msg="not truncated")
      let expected = @spi.ReadOutput::make(
        bytes_of("# MoonWiki\n\nHello, world."),
        false,
      )
      assert_true(out == expected, msg="full content eq")
    }
    _ => assert_true(false, msg="expected Ok")
  }
  match g.read(handle, "README.md", 3) {
    Ok(out) => {
      assert_true(out.truncated(), msg="truncated flag")
      assert_true(out.byte_length() == 3, msg="capped at limit")
    }
    _ => assert_true(false, msg="expected Ok truncated")
  }
  match g.read(handle, "docs/b.md", 0) {
    Ok(out) => {
      assert_true(out.truncated(), msg="zero limit truncates non-empty")
      assert_true(out.byte_length() == 0, msg="zero bytes")
    }
    _ => assert_true(false, msg="expected Ok zero")
  }
}

///|
test "read rejects negative byte_limit" {
  let g = fake()
  let handle = must(
    g.prepare(make_git_source(), make_policy(), make_token()),
    "prepare",
  )
  match g.read(handle, "README.md", -1) {
    Err(InvalidArgument(_)) => assert_true(true, msg="negative limit rejected")
    _ => assert_true(false, msg="expected InvalidArgument")
  }
}

///|
test "read unknown path is PathNotFound; unknown snapshot is SnapshotNotFound" {
  let g = fake()
  let handle = must(
    g.prepare(make_git_source(), make_policy(), make_token()),
    "prepare",
  )
  match g.read(handle, "missing.mbt", 10) {
    Err(PathNotFound(p)) => assert_true(p == "missing.mbt", msg="path echoed")
    _ => assert_true(false, msg="expected PathNotFound")
  }
  let bad = must(@spi.SnapshotHandle::make("nope"), "bad")
  match g.read(bad, "README.md", 10) {
    Err(SnapshotNotFound(_)) => assert_true(true, msg="snapshot not found")
    _ => assert_true(false, msg="expected SnapshotNotFound")
  }
}

///|
test "compare returns configured candidates and validates both handles" {
  let g = fake()
  let h1 = must(g.prepare(make_git_source(), make_policy(), make_token()), "h1")
  let h2 = must(g.prepare(make_git_source(), make_policy(), make_token()), "h2")
  match g.compare(h1, h2) {
    Ok(Some(c)) => {
      assert_true(c.added.length() == 1, msg="added")
      assert_true(c.modified.length() == 1, msg="modified")
    }
    _ => assert_true(false, msg="expected Some candidates")
  }
  let bad = must(@spi.SnapshotHandle::make("nope"), "bad")
  match g.compare(bad, h2) {
    Err(SnapshotNotFound(_)) => assert_true(true, msg="previous missing")
    _ => assert_true(false, msg="expected SnapshotNotFound")
  }
  match g.compare(h1, bad) {
    Err(SnapshotNotFound(_)) => assert_true(true, msg="current missing")
    _ => assert_true(false, msg="expected SnapshotNotFound")
  }
}

///|
test "churn returns configured data and validates the handle" {
  let g = fake()
  let h = must(g.prepare(make_git_source(), make_policy(), make_token()), "h")
  match g.churn(h, "1w") {
    Ok(Some(c)) => {
      assert_true(c.window == "1w", msg="window")
      assert_true(c.change_count == 2, msg="count")
    }
    _ => assert_true(false, msg="expected Some churn")
  }
  let bad = must(@spi.SnapshotHandle::make("nope"), "bad")
  match g.churn(bad, "1w") {
    Err(SnapshotNotFound(_)) => assert_true(true, msg="snapshot missing")
    _ => assert_true(false, msg="expected SnapshotNotFound")
  }
}

///|
test "make with no compare/churn returns None outputs" {
  let g = must(
    @spi.FakeGitAccess::make(
      [@spi.FakeFile::{ path: "a.mbt", content: bytes_of("x"), }],
      None,
      None,
    ),
    "g",
  )
  let h = must(g.prepare(make_git_source(), make_policy(), make_token()), "h")
  match g.compare(h, h) {
    Ok(None) => assert_true(true, msg="compare None")
    _ => assert_true(false, msg="expected None")
  }
  match g.churn(h, "1w") {
    Ok(None) => assert_true(true, msg="churn None")
    _ => assert_true(false, msg="expected None")
  }
}
