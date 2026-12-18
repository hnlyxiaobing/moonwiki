// ADR-015: local-directory (non-git) snapshot support. These whitebox tests
// use real temporary directories under the isolated test TEMP and clean them
// up; no network, no real model and no credential is involved.

///|
fn wlocal_policy(
  includes : Array[String],
  excludes : Array[String],
  max_files : Int32,
  max_bytes : Int32,
) -> @spi.InventoryPolicy {
  match @spi.InventoryPolicy::make(includes, excludes, max_files, max_bytes) {
    Ok(p) => p
    Err(e) => abort("local policy fixture: " + e.message())
  }
}

///|
fn wlocal_allow_all() -> @spi.InventoryPolicy {
  wlocal_policy([], [], 1000, 10_000_000)
}

///|
fn wlocal_source(root : String, subdir : String) -> @spi.Source {
  match @spi.Source::make_local(root, subdir) {
    Ok(s) => s
    Err(e) => abort("local source fixture: " + e.message())
  }
}

///|
fn wlocal_mkdirs(path : String) -> Unit {
  let unified = path.replace_all(old="\\", new="/")
  let mut last = -1
  let mut i = 0
  while i < unified.length() {
    if unified.at(i) == '/' {
      last = i
    }
    i = i + 1
  }
  if last > 0 {
    let parent = unified[:last].to_owned()
    match fs_ensure_dir(parent) {
      Ok(_) => ()
      Err(e) => abort("local parent fixture: " + e.message())
    }
  }
}

///|
fn wlocal_write(root : String, rel : String, content : String) -> Unit {
  let full = root + "/" + rel
  wlocal_mkdirs(full)
  match fs_write_file(full, content) {
    Ok(_) => ()
    Err(e) => abort("local file fixture " + full + ": " + e.message())
  }
}

///|
fn wlocal_prepare_ok(
  access : GitCliAccess,
  root : String,
  subdir : String,
  policy : @spi.InventoryPolicy,
) -> @spi.SnapshotHandle {
  match access.prepare(wlocal_source(root, subdir), policy, wtoken()) {
    Ok(h) => h
    Err(e) => abort("local prepare fixture: " + e.message())
  }
}

///|
fn wlocal_snapshot(
  access : GitCliAccess,
  handle : @spi.SnapshotHandle,
) -> @model.Snapshot {
  match access.snapshot_of(handle) {
    Ok(s) => s
    Err(e) => abort("local snapshot fixture: " + e.message())
  }
}

///|
fn wlocal_manifest_paths(
  access : GitCliAccess,
  handle : @spi.SnapshotHandle,
) -> Array[String] {
  let stream = match access.manifest(handle) {
    Ok(s) => s
    Err(e) => abort("local manifest fixture: " + e.message())
  }
  let out : Array[String] = []
  let mut done = false
  while !done {
    match stream.next_batch(2) {
      Ok(batch) =>
        if batch.length() == 0 {
          done = true
        } else {
          for item in batch {
            out.push(item.entry().path().to_string())
          }
        }
      Err(e) => abort("local manifest pull: " + e.message())
    }
  }
  out
}

///|
fn wlocal_bytes_equal(view : ArrayView[Byte], expected : Array[Byte]) -> Bool {
  if view.length() != expected.length() {
    return false
  }
  let mut i = 0
  while i < expected.length() {
    if view[i] != expected[i] {
      return false
    }
    i = i + 1
  }
  true
}

///|
test "wlocal scan: sorted paths, FNV digests, snapshot identity and read" {
  let root = wfresh_root("local-basic")
  defer fs_remove_tree(root)
  wlocal_write(root, "README.md", "# hi\n")
  wlocal_write(root, "src/a.mbt", "fn a() {}\n")
  wlocal_write(root, "src/z.txt", "plain")
  wlocal_write(root, "nested/.git/config", "[core]\n")
  wlocal_write(root, "bin.dat", "A\u{0}B\u{0}C")
  let access = GitCliAccess::system()
  let handle = wlocal_prepare_ok(access, root, "", wlocal_allow_all())
  let snapshot = wlocal_snapshot(access, handle)
  assert_true(snapshot.commit() == None, msg="local snapshot has no commit")
  assert_true(
    snapshot.source_kind() == @model.SourceKind::LocalDirectory,
    msg="source kind is LocalDirectory",
  )
  assert_true(snapshot.subdir() == "", msg="root subdir")
  let paths : Array[String] = []
  for entry in snapshot.entries() {
    paths.push(entry.path().to_string())
  }
  let expected_paths = ["README.md", "bin.dat", "src/a.mbt", "src/z.txt"]
  assert_true(
    paths.length() == expected_paths.length(),
    msg=paths.length().to_string(),
  )
  for i in 0..<expected_paths.length() {
    assert_true(paths[i] == expected_paths[i], msg=paths[i])
  }
  // `.git` directories are never scanned.
  for path in paths {
    assert_true(!path.contains(".git"), msg=path)
  }
  let contents : Array[(String, String)] = [
    ("README.md", "# hi\n"),
    ("bin.dat", "A\u{0}B\u{0}C"),
    ("src/a.mbt", "fn a() {}\n"),
    ("src/z.txt", "plain"),
  ]
  for (path, content) in contents {
    let entry = match
      snapshot.find_entry(
        match @model.RepoPath::parse(path) {
          Ok(p) => p
          Err(e) => abort("path fixture: " + e.message())
        },
      ) {
      Some(e) => e
      None => abort("missing entry " + path)
    }
    let bytes = @encoding/utf8.encode(content)
    assert_true(entry.size() == bytes.length(), msg=path + " size")
    assert_true(
      entry.content_hash() == @local.content_digest_bytes(bytes),
      msg=path +
        " digest " +
        entry.content_hash() +
        " != " +
        @local.content_digest_bytes(bytes),
    )
    assert_true(entry.eligible(), msg=path + " eligible")
  }
  for entry in snapshot.entries() {
    let path = entry.path().to_string()
    if path == "README.md" {
      assert_true(
        entry.kind() == @model.FileKind::Documentation,
        msg="README kind",
      )
    } else if path == "src/a.mbt" {
      assert_true(entry.kind() == @model.FileKind::Source, msg="mbt kind")
    } else {
      assert_true(entry.kind() == @model.FileKind::Other, msg=path + " kind")
    }
  }
  // P6 C0 wording: unknown extensions use deterministic `text`, never empty.
  for entry in snapshot.entries() {
    let path = entry.path().to_string()
    if path == "src/a.mbt" {
      assert_true(entry.language() == "moonbit", msg=entry.language())
    } else if path == "README.md" {
      assert_true(entry.language() == "markdown", msg=entry.language())
    } else if path == "src/z.txt" {
      assert_true(entry.language() == "text", msg=entry.language())
    } else if path == "bin.dat" {
      assert_true(entry.language() == "text", msg=entry.language())
    }
  }
  // Deterministic content identity: repeated prepare (even a fresh adapter)
  // yields the same snapshot id, no counter/time/path in the id.
  let redo = wlocal_prepare_ok(
    GitCliAccess::system(),
    root,
    "",
    wlocal_allow_all(),
  )
  assert_true(
    redo.snapshot_id() == handle.snapshot_id(),
    msg=redo.snapshot_id() + " != " + handle.snapshot_id(),
  )
  assert_true(
    handle.snapshot_id().has_prefix("local-"),
    msg=handle.snapshot_id(),
  )
  assert_true(
    snapshot.manifest_hash() ==
    handle.snapshot_id()[6:handle.snapshot_id().length()].to_owned(),
    msg="snapshot id is local-<manifest_fingerprint>",
  )
  match access.resolved_commit(handle) {
    Ok(_) => abort("local snapshot must not report a commit")
    Err(e) => assert_true(e.message().contains("no commit"), msg=e.message())
  }
  let manifest_paths = wlocal_manifest_paths(access, handle)
  assert_true(manifest_paths.length() == paths.length(), msg="manifest count")
  for i in 0..<paths.length() {
    assert_true(manifest_paths[i] == paths[i], msg=manifest_paths[i])
  }
  // Read: full bytes (NUL-safe), byte_limit truncation and errors.
  let full = match access.read(handle, "bin.dat", 100) {
    Ok(o) => o
    Err(e) => abort("local read: " + e.message())
  }
  assert_true(!full.truncated(), msg="full read not truncated")
  assert_true(
    wlocal_bytes_equal(
      full.content(),
      @encoding/utf8.encode("A\u{0}B\u{0}C").to_array(),
    ),
    msg="binary/NUL bytes equal",
  )
  let cut = match access.read(handle, "src/a.mbt", 3) {
    Ok(o) => o
    Err(e) => abort("local truncated read: " + e.message())
  }
  assert_true(cut.byte_length() == 3, msg="limited to byte_limit")
  assert_true(cut.truncated(), msg="truncated true when entry larger")
  let zero = match access.read(handle, "src/a.mbt", 0) {
    Ok(o) => o
    Err(e) => abort("local zero read: " + e.message())
  }
  assert_true(zero.byte_length() == 0, msg="zero limit empty")
  assert_true(zero.truncated(), msg="zero limit on non-empty is truncated")
  match access.read(handle, "nope.txt", 10) {
    Ok(_) => abort("unknown path must fail")
    Err(e) =>
      assert_true(e.message().contains("path not found"), msg=e.message())
  }
  match access.read(handle, "../escape", 10) {
    Ok(_) => abort("invalid path must fail")
    Err(e) => assert_true(e.message().contains(".."), msg=e.message())
  }
}

///|
test "wlocal scan: subdir filter, include/exclude and caps" {
  let root = wfresh_root("local-policy")
  defer fs_remove_tree(root)
  wlocal_write(root, "root.md", "# root\n")
  wlocal_write(root, "src/a.mbt", "fn a() {}\n")
  wlocal_write(root, "src/b.txt", "b")
  wlocal_write(root, "vendor/v.txt", "vendor")
  let access = GitCliAccess::system()
  let scoped = wlocal_prepare_ok(access, root, "src", wlocal_allow_all())
  let snapshot = wlocal_snapshot(access, scoped)
  assert_true(snapshot.subdir() == "src", msg="subdir recorded")
  let paths : Array[String] = []
  for entry in snapshot.entries() {
    paths.push(entry.path().to_string())
  }
  assert_true(paths.length() == 2, msg=paths.length().to_string())
  assert_true(paths[0] == "src/a.mbt", msg=paths[0])
  assert_true(paths[1] == "src/b.txt", msg=paths[1])
  // include narrows eligibility with an explicit reason; handles are
  // adapter-local, so inspect through the adapter that prepared them.
  let inc_access = GitCliAccess::system()
  let inc_handle = wlocal_prepare_ok(
    inc_access,
    root,
    "src",
    wlocal_policy(["src/*.mbt"], [], 100, 100000),
  )
  let inc = wlocal_snapshot(inc_access, inc_handle)
  let entries = inc.entries()
  assert_true(entries[0].eligible(), msg="a.mbt matched include")
  assert_true(!entries[1].eligible(), msg="b.txt not matched by include")
  match entries[1].skip_reason() {
    Some(reason) => assert_true(reason.contains("not matched"), msg=reason)
    None => abort("missing skip reason")
  }
  // exclude makes the matching path ineligible and unreadable.
  let exc_handle = wlocal_prepare_ok(
    inc_access,
    root,
    "",
    wlocal_policy([], ["vendor/**"], 100, 100000),
  )
  let exc = wlocal_snapshot(inc_access, exc_handle)
  let mut vendor_found = false
  for entry in exc.entries() {
    if entry.path().to_string() == "vendor/v.txt" {
      vendor_found = true
      assert_true(!entry.eligible(), msg="vendor excluded")
      match entry.skip_reason() {
        Some(reason) => assert_true(reason.contains("excluded"), msg=reason)
        None => abort("missing exclude reason")
      }
    }
  }
  assert_true(vendor_found, msg="vendor entry recorded as ineligible")
  match inc_access.read(exc_handle, "vendor/v.txt", 10) {
    Ok(_) => abort("ineligible path must not be readable")
    Err(e) =>
      assert_true(e.message().contains("path not found"), msg=e.message())
  }
  // Caps are explicit provider errors.
  match
    access.prepare(
      wlocal_source(root, ""),
      wlocal_policy([], [], 1, 100000),
      wtoken(),
    ) {
    Ok(_) => abort("max_files=1 must fail")
    Err(e) => assert_true(e.message().contains("max_files=1"), msg=e.message())
  }
  match
    access.prepare(
      wlocal_source(root, ""),
      wlocal_policy([], [], 100, 3),
      wtoken(),
    ) {
    Ok(_) => abort("max_bytes=3 must fail")
    Err(e) => assert_true(e.message().contains("max_bytes=3"), msg=e.message())
  }
}

///|
test "wlocal errors: missing directory, non-directory, cancel and .git marker" {
  let missing = wfresh_root("local-missing")
  fs_remove_tree(missing)
  let access = GitCliAccess::system()
  match
    access.prepare(wlocal_source(missing, ""), wlocal_allow_all(), wtoken()) {
    Ok(_) => abort("missing local directory must fail")
    Err(e) => {
      assert_true(e.message().contains("path not found"), msg=e.message())
      assert_true(
        !e.message().contains("rev-parse"),
        msg="missing local path is not a misleading git provider error: " +
          e.message(),
      )
    }
  }
  // A regular file is not a valid local directory source.
  let root = wfresh_root("local-notdir")
  defer fs_remove_tree(root)
  wlocal_write(root, "file.txt", "hello")
  match
    access.prepare(
      wlocal_source(root + "/file.txt", ""),
      wlocal_allow_all(),
      wtoken(),
    ) {
    Ok(_) => abort("non-directory local path must fail")
    Err(e) =>
      assert_true(e.message().contains("not a directory"), msg=e.message())
  }
  // Cancellation is observed before scanning / git work.
  let cancel = wtoken()
  cancel.cancel()
  match access.prepare(wlocal_source(root, ""), wlocal_allow_all(), cancel) {
    Ok(_) => abort("cancelled prepare must fail")
    Err(e) => assert_true(e.message() == "cancelled", msg=e.message())
  }
  // A directory with a `.git` entry stays on the git error path (redaction and
  // diagnostic flattening preserved; never misclassified as a plain directory).
  let marker = wfresh_root("local-git-marker")
  defer fs_remove_tree(marker)
  match fs_ensure_dir(marker + "/.git") {
    Ok(_) => ()
    Err(e) => abort("marker fixture: " + e.message())
  }
  let runner = GitRunner::make(fn(_command) {
    Ok(
      GitCommandOutput::make(
        128,
        @encoding/utf8.encode(""),
        @encoding/utf8.encode(
          "fatal: not a git repository: https://user:pw@example.com/r\n\u{1b}[31mboom\u{0}line",
        ),
        false,
      ),
    )
  })
  let marked = GitCliAccess::make(runner)
  match
    marked.prepare(wlocal_source(marker, ""), wlocal_allow_all(), wtoken()) {
    Ok(_) => abort("directory with .git marker must not fall back")
    Err(e) => {
      assert_true(e.message().contains("rev-parse failed"), msg=e.message())
      assert_true(!e.message().contains("pw@"), msg=e.message())
      assert_true(
        e.message().contains("https://***@example.com/r"),
        msg=e.message(),
      )
      assert_true(!e.message().contains("\u{1b}"), msg="no ANSI escape")
      assert_true(!e.message().contains("\n"), msg="single line")
      assert_true(!e.message().contains("\u{0}"), msg="no NUL")
      assert_true(e.message().contains("boom"), msg=e.message())
    }
  }
}

///|
test "wlocal git repository path still uses git plumbing" {
  let root = wfresh_root("local-real-git")
  defer fs_remove_tree(root)
  wlocal_write(root, "README.md", "# hello\n")
  // Initialise a real git repository so the adapter keeps the git path.
  let run = fn(args : Array[String]) -> Unit {
    let command = match GitCommand::make("git", args, "") {
      Ok(c) => c
      Err(e) => abort("git command fixture: " + e.message())
    }
    match GitRunner::system().run(command) {
      Ok(out) =>
        if out.exit_code() != 0 {
          let mut joined = "git"
          for arg in args {
            joined = joined + " " + arg
          }
          abort("git fixture failed: " + joined)
        }
      Err(e) => abort("git spawn fixture: " + e.message())
    }
  }
  run(["init", "--quiet", root])
  run(["-C", root, "add", "README.md"])
  run([
    "-C", root, "-c", "user.name=mw", "-c", "user.email=mw@example.invalid", "commit",
    "--quiet", "-m", "init",
  ])
  let access = GitCliAccess::system()
  let handle = wlocal_prepare_ok(access, root, "", wlocal_allow_all())
  let snapshot = wlocal_snapshot(access, handle)
  assert_true(snapshot.commit() != None, msg="git snapshot keeps its commit")
  assert_true(
    snapshot.source_kind() == @model.SourceKind::Git,
    msg="git source kind unchanged",
  )
  match access.resolved_commit(handle) {
    Ok(commit) =>
      assert_true(commit.length() >= 7, msg="resolved commit: " + commit)
    Err(e) => abort("git resolved commit: " + e.message())
  }
}
