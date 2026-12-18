// ADR-019 G-BULK whitebox L0 tests: bounded cache budget, batch plan split
// and the exact batch command surface (filtered environment, repo args,
// stdin oids, wall-clock cap).

///|
const WBULK_OID_A : String = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

///|
fn wbulk_tree_line(
  mode : String,
  oid : String,
  size : String,
  path : String,
) -> String {
  let kind = if mode == "160000" { "commit" } else { "blob" }
  mode + " " + kind + " " + oid + " " + size + "\t" + path + "\u{0}"
}

///|
fn wbulk_source(path : String, subdir : String) -> @spi.Source {
  match @spi.Source::make_local(path, subdir) {
    Ok(s) => s
    Err(e) => abort("local source fixture: " + e.message())
  }
}

///|
fn wbulk_allow_all() -> @spi.InventoryPolicy {
  match @spi.InventoryPolicy::make([], [], 100, 1000000) {
    Ok(p) => p
    Err(e) => abort("policy fixture: " + e.message())
  }
}

///|
fn wbulk_token() -> @spi.FakeCancellationToken {
  @spi.FakeCancellationToken::make()
}

///|
fn wbulk_hex40(n : Int32) -> String {
  let digits = "0123456789abcdef"
  let sb = StringBuilder()
  let mut pad = 0
  while pad < 32 {
    sb.write_char('0')
    pad = pad + 1
  }
  let mut shift = 28
  while shift >= 0 {
    let nibble = (n >> shift) & 15
    sb.write_string(digits[nibble:nibble + 1].to_owned())
    shift = shift - 4
  }
  sb.to_string()
}

///|
fn wbulk_snapshot() -> @model.Snapshot {
  match
    @model.Snapshot::make(
      "snap-1",
      Some("commit-1"),
      @model.SourceKind::Git,
      "",
      "policy-hash",
      "mh2-1",
      [],
    ) {
    Ok(s) => s
    Err(e) => abort("snapshot fixture: " + e.message())
  }
}

///|
fn wbulk_blob(
  path : String,
  oid : String,
  size : Int32,
  eligible : Bool,
) -> BlobRecord {
  BlobRecord::{ path, oid, size, eligible, }
}

///|
test "wbulk cache budget is deterministic and bounded" {
  let state = BlobCacheData::{
    entries: @hashmap.HashMap([]),
    total_bytes: 0L,
    batch_disabled: false,
    full: false,
  }
  let five = @encoding/utf8.encode("12345")
  let (s1, ok1) = blob_cache_try_insert(state, 10L, "a", five)
  assert_true(ok1, msg="first insert fits")
  assert_eq(s1.total_bytes, 5L)
  let (s2, ok2) = blob_cache_try_insert(
    s1,
    10L,
    "b",
    @encoding/utf8.encode("123456"),
  )
  assert_true(!ok2, msg="over-budget insert is rejected")
  assert_true(s2.full, msg="budget exhaustion marks the cache full")
  assert_eq(s2.total_bytes, 5L)
  let (s3, ok3) = blob_cache_try_insert(
    s2,
    10L,
    "c",
    @encoding/utf8.encode("x"),
  )
  assert_true(!ok3, msg="a full cache stores nothing further")
  assert_eq(s3.total_bytes, 5L)
  let (s4, ok4) = blob_cache_try_insert(s1, 10L, "a", five)
  assert_true(ok4, msg="duplicate oid is a no-op hit")
  assert_eq(s4.total_bytes, 5L)
  let (s5, ok5) = blob_cache_try_insert(
    s1,
    10L,
    "d",
    @encoding/utf8.encode("12345"),
  )
  assert_true(ok5, msg="exact remaining budget fits")
  assert_eq(s5.total_bytes, 10L)
}

///|
test "wbulk hex oid filter accepts canonical blob ids only" {
  assert_true(is_hex_oid(wbulk_hex40(1)), msg="40-char lowercase hex")
  assert_true(
    is_hex_oid(
      "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    ),
    msg="64-char lowercase hex",
  )
  assert_true(!is_hex_oid("h-a"), msg="short non-hex rejected")
  assert_true(
    !is_hex_oid("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"),
    msg="upper",
  )
  assert_true(!is_hex_oid(wbulk_hex40(1) + "0"), msg="too long rejected")
  assert_true(!is_hex_oid(wbulk_hex40(1)[:39].to_owned()), msg="short rejected")
}

///|
test "wbulk batch plan respects count, byte, size, cache and eligibility filters" {
  // 257 tiny blobs split by the per-batch blob count (256).
  let blobs : Array[BlobRecord] = []
  let mut i = 0
  while i < 257 {
    blobs.push(wbulk_blob("f" + i.to_string(), wbulk_hex40(i + 1), 1, true))
    i = i + 1
  }
  // Excluded entries: oversized, ineligible, non-hex and a duplicate oid.
  blobs.push(wbulk_blob("oversized.bin", wbulk_hex40(9000), 2097153, true))
  blobs.push(wbulk_blob("sku.txt", wbulk_hex40(9001), 1, false))
  blobs.push(wbulk_blob("legacy.txt", "h-legacy", 1, true))
  blobs.push(wbulk_blob("dup.txt", wbulk_hex40(1), 1, true))
  let prepared = PreparedSnapshot::{
    id: "snap-1",
    repo_dir: "repo",
    commit: Some("commit-1"),
    local_root: None,
    snapshot: wbulk_snapshot(),
    blobs,
    cache: blob_cache_new(),
  }
  let plan = collect_batch_plan(prepared, prepared.cache)
  assert_eq(plan.length(), 2)
  assert_eq(plan[0].length(), 256)
  assert_eq(plan[1].length(), 1)
  assert_eq(plan[0][0].oid, wbulk_hex40(1))
  assert_eq(plan[1][0].oid, wbulk_hex40(257))
  // Byte cap: three 1.5 MiB blobs split 2 + 1 (1.5+1.5 <= 4 MiB, +1.5 > 4 MiB).
  let half = 1572864
  let big_plan_prepared = PreparedSnapshot::{
    ..prepared,
    blobs: [
      wbulk_blob("a", wbulk_hex40(11), half, true),
      wbulk_blob("b", wbulk_hex40(12), half, true),
      wbulk_blob("c", wbulk_hex40(13), half, true),
    ],
  }
  let big_plan = collect_batch_plan(big_plan_prepared, big_plan_prepared.cache)
  assert_eq(big_plan.length(), 2)
  assert_eq(big_plan[0].length(), 2)
  assert_eq(big_plan[1].length(), 1)
  // Cached oids are not requested again.
  let (next, stored) = blob_cache_try_insert(
    prepared.cache.data[0],
    BLOB_CACHE_MAX_BYTES,
    wbulk_hex40(1),
    @encoding/utf8.encode("x"),
  )
  assert_true(stored, msg="cache insert")
  prepared.cache.data[0] = next
  let after_cache = collect_batch_plan(prepared, prepared.cache)
  // 256 uncached blobs remain, which fit exactly in one batch.
  assert_eq(after_cache.length(), 1)
  assert_eq(after_cache[0].length(), 256)
  assert_eq(after_cache[0][0].oid, wbulk_hex40(2))
}

///|
struct WBulkRecorded {
  program : String
  args : Array[String]
  cwd : String
  prefixes : Array[String]
  overrides : Array[String]
  timeout_ms : Int32
  stdin : String
}

///|
fn wbulk_line(command : GitCommand) -> String {
  let mut out = command.program()
  for a in command.args() {
    out = out + " " + a
  }
  out
}

///|
test "wbulk batch command keeps filtered env, repo args, stdin and timeout" {
  let tree = wbulk_tree_line("100644", WBULK_OID_A, "5", "a.txt")
  let recorded : Array[WBulkRecorded] = []
  let runner = GitRunner::make(fn(command) {
    let args : Array[String] = []
    for a in command.args() {
      args.push(a)
    }
    let prefixes : Array[String] = []
    for p in command.env.prefixes() {
      prefixes.push(p)
    }
    let overrides : Array[String] = []
    for o in command.env.overrides() {
      overrides.push(o)
    }
    recorded.push(WBulkRecorded::{
      program: command.program(),
      args,
      cwd: command.cwd(),
      prefixes,
      overrides,
      timeout_ms: command.limits.timeout_ms(),
      stdin: @encoding/utf8.decode_lossy(command.stdin()),
    })
    let line = wbulk_line(command)
    if line.contains("rev-parse") {
      return Ok(
        GitCommandOutput::make(
          0,
          @encoding/utf8.encode("commit-1\n"),
          @encoding/utf8.encode(""),
          false,
        ),
      )
    } else if line.contains("ls-tree") {
      return Ok(
        GitCommandOutput::make(
          0,
          @encoding/utf8.encode(tree),
          @encoding/utf8.encode(""),
          false,
        ),
      )
    } else if line.contains("cat-file --batch") {
      let content = @encoding/utf8.encode("hello")
      let header = @encoding/utf8.encode(
        WBULK_OID_A + " blob " + content.length().to_string() + "\n",
      )
      let arr : Array[Byte] = []
      for b in header {
        arr.push(b)
      }
      for b in content {
        arr.push(b)
      }
      arr.push(b'\n')
      return Ok(
        GitCommandOutput::make(
          0,
          Bytes::from_array(arr),
          @encoding/utf8.encode(""),
          false,
        ),
      )
    } else {
      return Err(@spi.Provider("unexpected command: " + line))
    }
  })
  let access = GitCliAccess::make(runner)
  let handle = match
    access.prepare(wbulk_source("repo", ""), wbulk_allow_all(), wbulk_token()) {
    Ok(h) => h
    Err(e) => abort("prepare: " + e.message())
  }
  let out = match access.read(handle, "a.txt", 100) {
    Ok(o) => o
    Err(e) => abort("read: " + e.message())
  }
  assert_eq(out.byte_length(), 5)
  assert_eq(recorded.length(), 3)
  let batch = recorded[2]
  assert_eq(batch.program, "git")
  assert_eq(batch.args.length(), 4)
  assert_eq(batch.args[0], "-C")
  assert_eq(batch.args[1], "repo")
  assert_eq(batch.args[2], "cat-file")
  assert_eq(batch.args[3], "--batch")
  assert_eq(batch.cwd, "")
  assert_eq(batch.prefixes.length(), 1)
  assert_eq(batch.prefixes[0], "GIT_")
  assert_eq(batch.overrides.length(), 1)
  assert_eq(batch.overrides[0], "GIT_TERMINAL_PROMPT=0")
  assert_eq(batch.timeout_ms, 30000)
  assert_eq(batch.stdin, WBULK_OID_A + "\n")
}
