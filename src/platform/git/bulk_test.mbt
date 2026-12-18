// ADR-019 G-BULK blackbox L0 tests for batched `git cat-file --batch`
// prefetch, the per-snapshot blob cache, fallbacks and byte-identical read
// semantics. Everything is scripted; no real git process and no network.

///|
const BULK_OID_A : String = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

///|
const BULK_OID_B : String = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

///|
const BULK_OID_C : String = "cccccccccccccccccccccccccccccccccccccccc"

///|
const BULK_OID_D : String = "dddddddddddddddddddddddddddddddddddddddd"

///|
struct BulkStep {
  expect : String
  stdin : String?
  stdout : Bytes
  stderr : String
  exit_code : Int32
  stdout_truncated : Bool
  timed_out : Bool
}

///|
struct BulkCall {
  line : String
  stdin : String
}

///|
fn bulk_text_step(expect : String, stdout : String) -> BulkStep {
  BulkStep::{
    expect,
    stdin: None,
    stdout: @encoding/utf8.encode(stdout),
    stderr: "",
    exit_code: 0,
    stdout_truncated: false,
    timed_out: false,
  }
}

///|
fn bulk_raw_step(expect : String, stdout : Bytes) -> BulkStep {
  BulkStep::{
    expect,
    stdin: None,
    stdout,
    stderr: "",
    exit_code: 0,
    stdout_truncated: false,
    timed_out: false,
  }
}

///|
fn bulk_batch_step(expected_stdin : String, stdout : Bytes) -> BulkStep {
  BulkStep::{
    expect: "cat-file --batch",
    stdin: Some(expected_stdin),
    stdout,
    stderr: "",
    exit_code: 0,
    stdout_truncated: false,
    timed_out: false,
  }
}

///|
fn bulk_scripted(steps : Array[BulkStep]) -> (@git.GitRunner, Array[BulkCall]) {
  let calls : Array[BulkCall] = []
  let cursor : Array[Int32] = [0]
  let runner = @git.GitRunner::make(fn(command) {
    let line = join_command(command)
    let stdin_text = @encoding/utf8.decode_lossy(command.stdin())
    calls.push(BulkCall::{ line, stdin: stdin_text, })
    if cursor[0] >= steps.length() {
      return Err(@spi.Provider("unexpected command: " + line))
    }
    let s = steps[cursor[0]]
    cursor[0] = cursor[0] + 1
    if !line.contains(s.expect) {
      return Err(
        @spi.Provider(
          "command mismatch: expected `" + s.expect + "`, got `" + line + "`",
        ),
      )
    }
    match s.stdin {
      Some(want) =>
        if stdin_text != want {
          return Err(
            @spi.Provider(
              "stdin mismatch: expected `" +
              want +
              "`, got `" +
              stdin_text +
              "`",
            ),
          )
        }
      None => ()
    }
    if s.timed_out {
      return Ok(
        @git.GitCommandOutput::from_timeout(
          s.stdout,
          @encoding/utf8.encode(s.stderr),
        ),
      )
    }
    Ok(
      @git.GitCommandOutput::make(
        s.exit_code,
        s.stdout,
        @encoding/utf8.encode(s.stderr),
        s.stdout_truncated,
      ),
    )
  })
  (runner, calls)
}

///|
fn bulk_prepare_steps(tree : String) -> Array[BulkStep] {
  [
    bulk_text_step("rev-parse --verify HEAD^{commit}", "commit-1\n"),
    bulk_text_step("ls-tree -r -l -z --full-tree", tree),
  ]
}

///|
fn bulk_access(
  tree : String,
  extra : Array[BulkStep],
) -> (@git.GitCliAccess, @spi.SnapshotHandle, Array[BulkCall]) {
  let steps = bulk_prepare_steps(tree)
  for step in extra {
    steps.push(step)
  }
  let (runner, calls) = bulk_scripted(steps)
  let access = @git.GitCliAccess::make(runner)
  let handle = prepare_ok(access, local_source("repo", ""), allow_all())
  (access, handle, calls)
}

///|
fn bulk_bytes_concat(parts : Array[Bytes]) -> Bytes {
  let arr : Array[Byte] = []
  for part in parts {
    for b in part {
      arr.push(b)
    }
  }
  Bytes::from_array(arr)
}

///|
fn bulk_frame_bytes(oid : String, content : Bytes) -> Bytes {
  let header = @encoding/utf8.encode(
    oid + " blob " + content.length().to_string() + "\n",
  )
  bulk_bytes_concat([header, content, @encoding/utf8.encode("\n")])
}

///|
fn bulk_bytes_equal(view : ArrayView[Byte], expected : Bytes) -> Bool {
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
fn bulk_raw_bytes(arr : Array[Int32]) -> Bytes {
  let out : Array[Byte] = []
  for v in arr {
    out.push(v.to_byte())
  }
  Bytes::from_array(out)
}

///|
/// OIDs in manifest order: B (binary), D (unicode+CRLF), C (empty), A (text).
fn bulk_multi_tree() -> String {
  tree_line("100644", BULK_OID_B, "4", "bin.dat") +
  tree_line("100644", BULK_OID_D, "8", "data/u.txt") +
  tree_line("100644", BULK_OID_C, "0", "docs/b.md") +
  tree_line("100644", BULK_OID_A, "10", "src/a.mbt")
}

///|
fn bulk_multi_stdin() -> String {
  BULK_OID_B + "\n" + BULK_OID_D + "\n" + BULK_OID_C + "\n" + BULK_OID_A + "\n"
}

///|
fn bulk_multi_response() -> Bytes {
  let bin = bulk_raw_bytes([65, 0, 66, 255])
  let unicode = @encoding/utf8.encode("你好\r\n")
  let empty = @encoding/utf8.encode("")
  let text = @encoding/utf8.encode("0123456789")
  bulk_bytes_concat([
    bulk_frame_bytes(BULK_OID_B, bin),
    bulk_frame_bytes(BULK_OID_D, unicode),
    bulk_frame_bytes(BULK_OID_C, empty),
    bulk_frame_bytes(BULK_OID_A, text),
  ])
}

///|
test "bulk reads binary, CRLF, unicode and empty blobs from one batch and caches them" {
  let tree = bulk_multi_tree()
  let batch = bulk_batch_step(bulk_multi_stdin(), bulk_multi_response())
  let (access, handle, calls) = bulk_access(tree, [batch])
  assert_eq(calls.length(), 2)
  let first = match access.read(handle, "bin.dat", 100) {
    Ok(o) => o
    Err(e) => abort("read bin.dat: " + e.message())
  }
  assert_true(
    bulk_bytes_equal(first.content(), bulk_raw_bytes([65, 0, 66, 255])),
    msg="binary/NUL bytes preserved",
  )
  assert_true(!first.truncated(), msg="binary not truncated")
  assert_eq(calls.length(), 3)
  assert_true(
    calls[2].line.contains("git -C repo cat-file --batch"),
    msg=calls[2].line,
  )
  assert_eq(calls[2].stdin, bulk_multi_stdin())
  // Every remaining blob comes from the cache: no further git invocation.
  let unicode = match access.read(handle, "data/u.txt", 100) {
    Ok(o) => o
    Err(e) => abort("read u.txt: " + e.message())
  }
  assert_true(
    bulk_bytes_equal(unicode.content(), @encoding/utf8.encode("你好\r\n")),
    msg="unicode and CRLF preserved",
  )
  let empty = match access.read(handle, "docs/b.md", 0) {
    Ok(o) => o
    Err(e) => abort("read b.md: " + e.message())
  }
  assert_eq(empty.byte_length(), 0)
  assert_true(!empty.truncated(), msg="empty blob is not truncated at limit 0")
  let text = match access.read(handle, "src/a.mbt", 100) {
    Ok(o) => o
    Err(e) => abort("read a.mbt: " + e.message())
  }
  assert_true(
    bulk_bytes_equal(text.content(), @encoding/utf8.encode("0123456789")),
    msg="text content",
  )
  assert_eq(calls.length(), 3)
}

///|
test "bulk cache hit is byte-identical with truncation and byte_limit" {
  let tree = tree_line("100644", BULK_OID_A, "10", "src/a.mbt")
  let response = bulk_frame_bytes(
    BULK_OID_A,
    @encoding/utf8.encode("0123456789"),
  )
  let batch = bulk_batch_step(BULK_OID_A + "\n", response)
  let (access, handle, calls) = bulk_access(tree, [batch])
  // First read warms the cache (with the full blob bytes).
  let full = match access.read(handle, "src/a.mbt", 100) {
    Ok(o) => o
    Err(e) => abort("full read: " + e.message())
  }
  assert_true(
    bulk_bytes_equal(full.content(), @encoding/utf8.encode("0123456789")),
    msg="full content",
  )
  assert_true(!full.truncated(), msg="not truncated")
  assert_eq(calls.length(), 3)
  // Cached path must match the legacy per-file path for every limit.
  let limits = [0, 1, 4, 9, 10, 11, 100]
  for limit in limits {
    let cached = match access.read(handle, "src/a.mbt", limit) {
      Ok(o) => o
      Err(e) => abort("cached read: " + e.message())
    }
    let legacy_steps = prepare_steps("commit-1")
    legacy_steps.push(step("cat-file blob h-a", "0123456789"))
    let (legacy, legacy_handle) = read_handle(legacy_steps)
    let direct = match legacy.read(legacy_handle, "src/a.mbt", limit) {
      Ok(o) => o
      Err(e) => abort("legacy read: " + e.message())
    }
    assert_eq(cached.byte_length(), direct.byte_length())
    assert_eq(cached.truncated(), direct.truncated())
    let mut i = 0
    while i < cached.byte_length() {
      assert_true(cached.content()[i] == direct.content()[i], msg="byte diff")
      i = i + 1
    }
  }
  assert_eq(calls.length(), 3)
}

///|
test "bulk excludes oversized blobs and falls back per file" {
  let big_size = 2097153
  let tree = tree_line("100644", BULK_OID_A, "4", "small.txt") +
    tree_line("100644", BULK_OID_B, big_size.to_string(), "big.bin")
  let batch = bulk_batch_step(
    BULK_OID_A + "\n",
    bulk_frame_bytes(BULK_OID_A, @encoding/utf8.encode("tiny")),
  )
  let per_file = bulk_raw_step(
    "cat-file blob " + BULK_OID_B,
    @encoding/utf8.encode("big-bytes"),
  )
  let steps = bulk_prepare_steps(tree)
  steps.push(batch)
  steps.push(per_file)
  let (runner, calls) = bulk_scripted(steps)
  let access = @git.GitCliAccess::make(runner)
  let handle = prepare_ok(
    access,
    local_source("repo", ""),
    policy([], [], 100, 10_000_000),
  )
  let small = match access.read(handle, "small.txt", 100) {
    Ok(o) => o
    Err(e) => abort("small read: " + e.message())
  }
  assert_true(
    bulk_bytes_equal(small.content(), @encoding/utf8.encode("tiny")),
    msg="small from batch",
  )
  assert_eq(calls.length(), 3)
  let big = match access.read(handle, "big.bin", 100) {
    Ok(o) => o
    Err(e) => abort("big read: " + e.message())
  }
  assert_true(
    bulk_bytes_equal(big.content(), @encoding/utf8.encode("big-bytes")),
    msg="big from per-file",
  )
  assert_eq(calls.length(), 4)
  assert_true(
    calls[3].line.contains("cat-file blob " + BULK_OID_B),
    msg=calls[3].line,
  )
  assert_eq(calls[3].stdin, "")
  // The per-file result is cached; a second read spawns no git process.
  let _ = match access.read(handle, "big.bin", 100) {
    Ok(o) => o
    Err(e) => abort("big cached read: " + e.message())
  }
  assert_eq(calls.length(), 4)
}

///|
/// Assert a failed/malformed batch falls back to the per-file path, returns
/// only the verified per-file bytes and remembers the fallback (no retry).
fn bulk_assert_fallback(
  label : String,
  batch_step : BulkStep,
  fallback_stdout : String,
  expected : String,
) -> Unit raise {
  let tree = tree_line("100644", BULK_OID_A, "5", "a.txt")
  let steps = bulk_prepare_steps(tree)
  steps.push(batch_step)
  steps.push(bulk_text_step("cat-file blob " + BULK_OID_A, fallback_stdout))
  let (runner, calls) = bulk_scripted(steps)
  let access = @git.GitCliAccess::make(runner)
  let handle = prepare_ok(access, local_source("repo", ""), allow_all())
  let out = match access.read(handle, "a.txt", 100) {
    Ok(o) => o
    Err(e) => abort(label + ": " + e.message())
  }
  assert_true(
    bulk_bytes_equal(out.content(), @encoding/utf8.encode(expected)),
    msg=label + " must return the per-file bytes",
  )
  assert_eq(calls.length(), 4)
  assert_eq(calls[2].stdin, BULK_OID_A + "\n")
  // Batch remains disabled for this snapshot and the per-file bytes are
  // cached, so the next read performs no git call.
  let again = match access.read(handle, "a.txt", 100) {
    Ok(o) => o
    Err(e) => abort(label + " second read: " + e.message())
  }
  assert_true(
    bulk_bytes_equal(again.content(), @encoding/utf8.encode(expected)),
    msg=label + " second read bytes",
  )
  assert_eq(calls.length(), 4)
}

///|
test "bulk malformed frame falls back safely" {
  // Truncated frame (missing trailing newline after content).
  let truncated = @encoding/utf8.encode(BULK_OID_A + " blob 5\nhello")
  bulk_assert_fallback(
    "truncated",
    bulk_batch_step(BULK_OID_A + "\n", truncated),
    "right",
    "right",
  )
  // Wrong oid in the response.
  let wrong_oid = bulk_frame_bytes(BULK_OID_B, @encoding/utf8.encode("hello"))
  bulk_assert_fallback(
    "wrong-oid",
    bulk_batch_step(BULK_OID_A + "\n", wrong_oid),
    "right",
    "right",
  )
  // Extra trailing bytes after all requested frames.
  let extra = bulk_bytes_concat([
    bulk_frame_bytes(BULK_OID_A, @encoding/utf8.encode("hello")),
    @encoding/utf8.encode("junk"),
  ])
  bulk_assert_fallback(
    "extra-bytes",
    bulk_batch_step(BULK_OID_A + "\n", extra),
    "right",
    "right",
  )
}

///|
test "bulk type/size/unknown-oid responses fall back safely" {
  let wrong_type = @encoding/utf8.encode(BULK_OID_A + " tree 5\nhello\n")
  bulk_assert_fallback(
    "type-error",
    bulk_batch_step(BULK_OID_A + "\n", wrong_type),
    "right",
    "right",
  )
  let wrong_size = @encoding/utf8.encode(BULK_OID_A + " blob 4\nhell\n")
  bulk_assert_fallback(
    "size-error",
    bulk_batch_step(BULK_OID_A + "\n", wrong_size),
    "right",
    "right",
  )
  let unknown = @encoding/utf8.encode(BULK_OID_A + " missing\n")
  bulk_assert_fallback(
    "unknown-oid",
    bulk_batch_step(BULK_OID_A + "\n", unknown),
    "right",
    "right",
  )
}

///|
test "bulk nonzero exit, timeout and truncated capture fall back safely" {
  let nonzero = BulkStep::{
    expect: "cat-file --batch",
    stdin: Some(BULK_OID_A + "\n"),
    stdout: @encoding/utf8.encode(BULK_OID_A + " blob 5\nhello\n"),
    stderr: "fatal: boom\n",
    exit_code: 128,
    stdout_truncated: false,
    timed_out: false,
  }
  bulk_assert_fallback("nonzero", nonzero, "right", "right")
  let timeout = BulkStep::{
    expect: "cat-file --batch",
    stdin: Some(BULK_OID_A + "\n"),
    stdout: @encoding/utf8.encode(""),
    stderr: "",
    exit_code: -1,
    stdout_truncated: false,
    timed_out: true,
  }
  bulk_assert_fallback("timeout", timeout, "right", "right")
  let truncated = BulkStep::{
    expect: "cat-file --batch",
    stdin: Some(BULK_OID_A + "\n"),
    stdout: @encoding/utf8.encode(BULK_OID_A + " blob 5\nhello\n"),
    stderr: "",
    exit_code: 0,
    stdout_truncated: true,
    timed_out: false,
  }
  bulk_assert_fallback("capture-truncated", truncated, "right", "right")
}

///|
test "bulk failure stderr with userinfo never leaks and per-file error stays redacted" {
  let tree = tree_line("100644", BULK_OID_A, "5", "a.txt")
  let steps = bulk_prepare_steps(tree)
  steps.push(BulkStep::{
    expect: "cat-file --batch",
    stdin: Some(BULK_OID_A + "\n"),
    stdout: @encoding/utf8.encode(""),
    stderr: "fatal: https://user:pw@example.com/x missing\n",
    exit_code: 128,
    stdout_truncated: false,
    timed_out: false,
  })
  steps.push(BulkStep::{
    expect: "cat-file blob " + BULK_OID_A,
    stdin: None,
    stdout: @encoding/utf8.encode(""),
    stderr: "fatal: https://user:pw@example.com/x missing\n",
    exit_code: 128,
    stdout_truncated: false,
    timed_out: false,
  })
  let (runner, calls) = bulk_scripted(steps)
  let access = @git.GitCliAccess::make(runner)
  let handle = prepare_ok(access, local_source("repo", ""), allow_all())
  match access.read(handle, "a.txt", 100) {
    Ok(_) => assert_true(false, msg="both paths failed; read must error")
    Err(e) => {
      assert_true(e.message().contains("cat-file failed"), msg=e.message())
      assert_true(!e.message().contains("pw@"), msg=e.message())
      assert_true(
        e.message().contains("https://***@example.com/x"),
        msg=e.message(),
      )
    }
  }
  assert_eq(calls.length(), 4)
  // No credential appears in argv or stdin of any recorded command.
  for call in calls {
    assert_true(!call.line.contains("pw@"), msg=call.line)
    assert_true(!call.stdin.contains("pw@"), msg=call.stdin)
  }
}

///|
test "batch stdin contains only requested oids in deterministic order" {
  let tree = bulk_multi_tree()
  let batch = bulk_batch_step(bulk_multi_stdin(), bulk_multi_response())
  let (access, handle, calls) = bulk_access(tree, [batch])
  let _ = match access.read(handle, "src/a.mbt", 100) {
    Ok(o) => o
    Err(e) => abort("read: " + e.message())
  }
  assert_eq(calls.length(), 3)
  assert_true(calls[2].stdin == bulk_multi_stdin(), msg=calls[2].stdin)
  assert_true(
    !calls[2].stdin.contains("token") && !calls[2].stdin.contains("http"),
    msg="no credential-shaped data on stdin",
  )
}
