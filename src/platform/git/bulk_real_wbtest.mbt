// ADR-019 G-BULK real-git integration fixture: 300 mixed text files plus a
// binary/NUL file, an empty file and two >2 MiB blobs in a temporary local git
// repository. Verifies byte-identical reads through the real native stdin
// staging, batched call counts (2 batches + 2 per-file fallbacks), zero git
// calls on a full second pass (pure cache) and the prepared-snapshot reuse.

///|
fn wbulk_real_text(size_chars : Int32, unit : String) -> String {
  let sb = StringBuilder()
  let mut i = 0
  while i < size_chars {
    sb.write_string(unit)
    i = i + 1
  }
  sb.to_string()
}

///|
fn wbulk_real_bytes_equal(view : ArrayView[Byte], expected : Bytes) -> Bool {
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
fn wbulk_real_count(calls : Array[String], needle : String) -> Int32 {
  let mut n = 0
  for call in calls {
    if call.contains(needle) {
      n = n + 1
    }
  }
  n
}

///|
test "G-BULK real git: batched reads are byte-identical, bounded and cached" {
  let root = wfresh_root("bulk-real")
  defer fs_remove_tree(root)
  let work = root + "/work"
  wgit_ok(["init", "--quiet", "-b", "main", work])
  let expected : Array[(String, Bytes)] = []
  let mut i = 0
  while i < 120 {
    let rel = "src/mod_" + i.to_string() + ".mbt"
    let content = "fn f" +
      i.to_string() +
      "() -> Int { " +
      i.to_string() +
      " }\n"
    wwrite(work + "/" + rel, content)
    expected.push((rel, @encoding/utf8.encode(content)))
    i = i + 1
  }
  i = 0
  while i < 80 {
    let rel = "docs/page_" + i.to_string() + ".md"
    let content = "# Page " + i.to_string() + "\n\nbody line\n"
    wwrite(work + "/" + rel, content)
    expected.push((rel, @encoding/utf8.encode(content)))
    i = i + 1
  }
  i = 0
  while i < 50 {
    let rel = "meta/config_" + i.to_string() + ".json"
    let content = "{\"id\":" + i.to_string() + "}\n"
    wwrite(work + "/" + rel, content)
    expected.push((rel, @encoding/utf8.encode(content)))
    i = i + 1
  }
  i = 0
  while i < 50 {
    let rel = "notes/note_" + i.to_string() + ".txt"
    let content = "note body " + i.to_string() + "\r\n"
    wwrite(work + "/" + rel, content)
    expected.push((rel, @encoding/utf8.encode(content)))
    i = i + 1
  }
  let bin_content = "A\u{0}B\u{0}C\r\n"
  wwrite(work + "/assets/data.bin", bin_content)
  expected.push(("assets/data.bin", @encoding/utf8.encode(bin_content)))
  wwrite(work + "/empty.txt", "")
  expected.push(("empty.txt", @encoding/utf8.encode("")))
  let big_one = wbulk_real_text(140000, "0123456789abcdef")
  let big_two = wbulk_real_text(140000, "fedcba9876543210")
  wwrite(work + "/big/big1.txt", big_one)
  expected.push(("big/big1.txt", @encoding/utf8.encode(big_one)))
  wwrite(work + "/big/big2.txt", big_two)
  expected.push(("big/big2.txt", @encoding/utf8.encode(big_two)))
  // Keep CRLF bytes verbatim in the blob regardless of ambient git settings.
  wgit_ok(["-c", "core.autocrlf=false", "-C", work, "add", "-A"])
  wgit_ok([
    "-C", work, "-c", "user.name=mw", "-c", "user.email=mw@example.com", "commit",
    "--quiet", "-m", "bulk",
  ])
  let calls : Array[String] = []
  let inner = GitRunner::system()
  let counting = GitRunner::make(fn(command) {
    calls.push(wbulk_line(command))
    inner.run(command)
  })
  let access = GitCliAccess::make(counting)
  let policy = wlocal_policy([], [], 1000, 50_000_000)
  let handle = wlocal_prepare_ok(access, work, "", policy)
  let snapshot = wlocal_snapshot(access, handle)
  assert_eq(snapshot.entry_count(), expected.length())
  assert_eq(calls.length(), 2)
  for pair in expected {
    let (path, want) = pair
    let out = match access.read(handle, path, 4_000_000) {
      Ok(o) => o
      Err(e) => abort("read " + path + ": " + e.message())
    }
    assert_true(
      wbulk_real_bytes_equal(out.content(), want),
      msg="read bytes differ from disk content: " + path,
    )
    assert_true(!out.truncated(), msg="not truncated: " + path)
  }
  let batch_calls = wbulk_real_count(calls, "cat-file --batch")
  let per_file_calls = wbulk_real_count(calls, "cat-file blob ")
  // 300 small files need 2 batches (256 + 44); the two >2 MiB blobs use the
  // per-file path. Both counts stay far below the file count.
  assert_eq(batch_calls, 2)
  assert_eq(per_file_calls, 2)
  assert_eq(calls.length(), 6)
  assert_true(
    batch_calls <= expected.length() / 20,
    msg="batch calls " +
      batch_calls.to_string() +
      " vs files " +
      expected.length().to_string(),
  )
  // A full second pass is served entirely from the in-memory cache.
  let before_second = calls.length()
  for pair in expected {
    let (path, want) = pair
    let out = match access.read(handle, path, 4_000_000) {
      Ok(o) => o
      Err(e) => abort("second read " + path + ": " + e.message())
    }
    assert_true(
      wbulk_real_bytes_equal(out.content(), want),
      msg="second read bytes differ: " + path,
    )
  }
  assert_eq(calls.length(), before_second)
  // Prepared-snapshot reuse still works and adds only the rev-parse check.
  let again = wlocal_prepare_ok(access, work, "", policy)
  assert_eq(again.snapshot_id(), handle.snapshot_id())
  assert_eq(access.prepared_count(), 1)
  assert_eq(calls.length(), before_second + 1)
  assert_true(
    calls[calls.length() - 1].contains("rev-parse"),
    msg=calls[calls.length() - 1],
  )
  assert_eq(wbulk_real_count(calls, "ls-tree"), 1)
  // The reused prepared snapshot carries the warmed cache: a full read pass
  // after the cached prepare spawns no git process (same shape as
  // generate/update followed by export_index in one session).
  let before_reuse_reads = calls.length()
  for pair in expected {
    let (path, want) = pair
    let out = match access.read(again, path, 4_000_000) {
      Ok(o) => o
      Err(e) => abort("reused read " + path + ": " + e.message())
    }
    assert_true(
      wbulk_real_bytes_equal(out.content(), want),
      msg="reused read bytes differ: " + path,
    )
  }
  assert_eq(calls.length(), before_reuse_reads)
}
