///|
/// ADR-019 G-BULK: batched `git cat-file --batch` prefetch and per-snapshot
/// blob content cache for the local git snapshot path.
///
/// The cache holds raw blob bytes only in process memory (never on disk, never
/// a credential), is keyed by the verified git blob oid, and has a hard
/// per-snapshot byte budget. Batches are sized so the framed stdout stays well
/// below the native 8 MiB capture cap. Any protocol anomaly disables batching
/// for the snapshot and falls back to the legacy per-file `cat-file blob`
/// path without ever returning unverified bytes.

///|
/// Largest single blob accepted into a batch (2 MiB). Larger blobs always use
/// the bounded per-file `cat-file blob` path.
const BATCH_MAX_BLOB_BYTES : Int32 = 2097152

///|
/// Largest cumulative raw content in one batch (4 MiB), leaving ample room for
/// the `--batch` headers and trailing newlines under `CAPTURE_LIMIT` (8 MiB).
const BATCH_MAX_RAW_BYTES : Int64 = 4194304L

///|
/// Largest number of oids requested in one batch.
const BATCH_MAX_BLOBS : Int32 = 256

///|
/// Wall-clock cap for one batch command (30 s). A timeout disables batching for
/// the snapshot and falls back to the per-file path.
const BATCH_TIMEOUT_MS : Int32 = 30000

///|
/// Per-snapshot in-memory blob cache budget (64 MiB).
const BLOB_CACHE_MAX_BYTES : Int64 = 67108864L

///|
/// One oid request plus the size `ls-tree` recorded for it (the batch response
/// must agree on both oid and size).
priv struct BatchOid {
  oid : String
  size : Int32
}

///|
/// One verified blob decoded from a `cat-file --batch` response.
priv struct BatchBlob {
  oid : String
  content : Bytes
}

///|
/// Live cache state. Stored inside a single-element array cell inside
/// [`BlobCache`] so every copy of a `PreparedSnapshot` shares the same cache
/// (MoonBit passes structs by value).
priv struct BlobCacheData {
  entries : @hashmap.HashMap[String, Bytes]
  total_bytes : Int64
  batch_disabled : Bool
  full : Bool
}

///|
/// Per-snapshot blob cache handle.
priv struct BlobCache {
  data : Array[BlobCacheData]
}

///|
/// Build an empty, bounded, in-memory blob cache.
fn blob_cache_new() -> BlobCache {
  BlobCache::{
    data: [
      BlobCacheData::{
        entries: @hashmap.HashMap([]),
        total_bytes: 0L,
        batch_disabled: false,
        full: false,
      },
    ],
  }
}

///|
/// Cached raw content for `oid`, if present.
fn blob_cache_get(cache : BlobCache, oid : String) -> Bytes? {
  cache.data[0].entries.get(oid)
}

///|
/// `true` when `oid` already has cached content.
fn blob_cache_contains(cache : BlobCache, oid : String) -> Bool {
  cache.data[0].entries.contains(oid)
}

///|
/// `true` when batching was disabled for this snapshot after a protocol or
/// execution failure.
fn blob_cache_batch_disabled(cache : BlobCache) -> Bool {
  cache.data[0].batch_disabled
}

///|
/// `true` when the per-snapshot byte budget is exhausted.
fn blob_cache_is_full(cache : BlobCache) -> Bool {
  cache.data[0].full
}

///|
/// Try to insert one blob's raw bytes into the cache under an explicit byte
/// `limit`. Returns the updated state plus whether the content was stored; once
/// the budget is exceeded the state is marked `full` and later inserts stop, so
/// remaining reads deterministically fall back to the per-file path.
fn blob_cache_try_insert(
  state : BlobCacheData,
  limit : Int64,
  oid : String,
  content : Bytes,
) -> (BlobCacheData, Bool) {
  if state.entries.contains(oid) {
    return (state, true)
  }
  let size = content.length().to_int64()
  if state.full || state.total_bytes + size > limit {
    return (BlobCacheData::{ ..state, full: true, }, false)
  }
  let entries = state.entries
  entries.set(oid, content)
  (
    BlobCacheData::{
      entries,
      total_bytes: state.total_bytes + size,
      batch_disabled: state.batch_disabled,
      full: state.full,
    },
    true,
  )
}

///|
/// Store one verified blob in the bounded cache. Returns `false` when the
/// budget is exhausted (the content is simply not cached).
fn blob_cache_store(cache : BlobCache, oid : String, content : Bytes) -> Bool {
  let (next, stored) = blob_cache_try_insert(
    cache.data[0],
    BLOB_CACHE_MAX_BYTES,
    oid,
    content,
  )
  cache.data[0] = next
  stored
}

///|
/// Disable batching for a snapshot after a malformed/truncated/failed batch.
/// Already cached blobs stay valid; the failed batch never contributed entries.
fn blob_cache_disable_batch(cache : BlobCache) -> Unit {
  let state = cache.data[0]
  if !state.batch_disabled {
    cache.data[0] = BlobCacheData::{ ..state, batch_disabled: true, }
  }
}

///|
/// `true` for a lowercase hexadecimal git object id (40 chars SHA-1 or 64
/// chars SHA-256). Anything else is excluded from batching and read through
/// the legacy per-file path.
fn is_hex_oid(oid : String) -> Bool {
  let n = oid.length()
  if n != 40 && n != 64 {
    return false
  }
  let mut i = 0
  while i < n {
    let c = oid.at(i).to_int()
    if !((c >= 48 && c <= 57) || (c >= 97 && c <= 102)) {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// Collect the eligible, not-yet-cached blobs of a snapshot into deterministic
/// batches. Order follows the snapshot manifest order; duplicate oids, cached
/// oids, non-hex oids and blobs larger than `BATCH_MAX_BLOB_BYTES` are skipped.
fn collect_batch_plan(
  prepared : PreparedSnapshot,
  cache : BlobCache,
) -> Array[Array[BatchOid]] {
  let batches : Array[Array[BatchOid]] = []
  let seen : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
  let mut current : Array[BatchOid] = []
  let mut current_bytes : Int64 = 0L
  let blobs = prepared.blobs
  let mut i = 0
  while i < blobs.length() {
    let blob = blobs[i]
    if blob.eligible &&
      blob.size >= 0 &&
      blob.size <= BATCH_MAX_BLOB_BYTES &&
      is_hex_oid(blob.oid) &&
      !seen.contains(blob.oid) &&
      !blob_cache_contains(cache, blob.oid) {
      seen.set(blob.oid, ())
      let size64 = blob.size.to_int64()
      if current.length() > 0 &&
        (
          current.length() >= BATCH_MAX_BLOBS ||
          current_bytes + size64 > BATCH_MAX_RAW_BYTES
        ) {
        batches.push(current)
        current = []
        current_bytes = 0L
      }
      current.push(BatchOid::{ oid: blob.oid, size: blob.size, })
      current_bytes = current_bytes + size64
    }
    i = i + 1
  }
  if current.length() > 0 {
    batches.push(current)
  }
  batches
}

///|
/// Encode the batch request list as `<oid>\n` lines (UTF-8 bytes; never argv).
fn pack_batch_oids(batch : Array[BatchOid]) -> Bytes {
  let sb = StringBuilder()
  for item in batch {
    sb.write_string(item.oid)
    sb.write_char('\n')
  }
  @encoding/utf8.encode(sb.to_string())
}

///|
/// Run one `git -C <repo> cat-file --batch` command with the classic filtered
/// environment, the stdin request list and the batch wall-clock cap.
fn run_git_batch(
  runner : GitRunner,
  repo_dir : String,
  input : Bytes,
) -> Result[GitCommandOutput, @spi.SpiError] {
  let command = match
    GitCommand::make("git", ["-C", repo_dir, "cat-file", "--batch"], "") {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  let limits = match GitCommandLimits::make(BATCH_TIMEOUT_MS) {
    Ok(l) => l
    Err(e) => return Err(e)
  }
  runner.run(command.with_stdin(input).with_limits(limits))
}

///|
/// Compare a byte range with ASCII text exactly.
fn bytes_match_text(
  data : Bytes,
  start : Int32,
  end : Int32,
  text : String,
) -> Bool {
  if end - start != text.length() {
    return false
  }
  let mut i = 0
  while i < text.length() {
    if data[start + i].to_int() != text.at(i).to_int() {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// Parse a non-negative decimal `Int32` from a byte range.
fn parse_batch_decimal(data : Bytes, start : Int32, end : Int32) -> Int32? {
  if start >= end {
    return None
  }
  let mut acc : Int64 = 0L
  let mut i = start
  while i < end {
    let c = data[i].to_int()
    if c < 48 || c > 57 {
      return None
    }
    acc = acc * 10L + (c - 48).to_int64()
    if acc > 2147483647L {
      return None
    }
    i = i + 1
  }
  Some(acc.to_int())
}

///|
/// Strictly parse `git cat-file --batch` raw output for the requested oids.
///
/// Every frame must be `<oid> <type> <size>\n<content bytes>\n` with the oid
/// and size matching the request and `type == "blob"`; any missing, extra,
/// truncated or mismatched byte rejects the whole batch (`None`). Content is
/// handled as raw bytes, so binary/NUL payloads are safe.
fn parse_batch_response(
  stdout : Bytes,
  requested : Array[BatchOid],
) -> Array[BatchBlob]? {
  let n = stdout.length()
  let out : Array[BatchBlob] = []
  let mut pos = 0
  let mut idx = 0
  while idx < requested.length() {
    let mut line_end = -1
    let mut k = pos
    while k < n {
      if stdout[k].to_int() == 10 {
        line_end = k
        break
      }
      k = k + 1
    }
    if line_end < 0 {
      return None
    }
    let mut sp1 = -1
    let mut sp2 = -1
    k = pos
    while k < line_end {
      if stdout[k].to_int() == 32 {
        if sp1 < 0 {
          sp1 = k
        } else if sp2 < 0 {
          sp2 = k
        } else {
          return None
        }
      }
      k = k + 1
    }
    if sp1 <= pos || sp2 <= sp1 + 1 || sp2 + 1 >= line_end {
      return None
    }
    let want = requested[idx]
    if !bytes_match_text(stdout, pos, sp1, want.oid) {
      return None
    }
    if !bytes_match_text(stdout, sp1 + 1, sp2, "blob") {
      return None
    }
    let size = match parse_batch_decimal(stdout, sp2 + 1, line_end) {
      Some(v) => v
      None => return None
    }
    if size != want.size {
      return None
    }
    let content_start = line_end + 1
    if content_start >= n {
      return None
    }
    if size > n - content_start - 1 {
      return None
    }
    if stdout[content_start + size].to_int() != 10 {
      return None
    }
    let content = stdout
      .clamped_view(start=content_start, end=content_start + size)
      .to_owned()
    out.push(BatchBlob::{ oid: want.oid, content, })
    pos = content_start + size + 1
    idx = idx + 1
  }
  if pos != n {
    return None
  }
  Some(out)
}

///|
/// Prefetch every eligible, uncached, in-budget blob of a snapshot through
/// `git cat-file --batch`. A failed batch (spawn error, non-zero exit, timeout,
/// capture truncation or malformed frames) disables batching for the snapshot:
/// no unverified bytes are cached and the caller falls back per file.
fn prefetch_blobs(self : GitCliAccess, prepared : PreparedSnapshot) -> Unit {
  let cache = prepared.cache
  if blob_cache_batch_disabled(cache) || blob_cache_is_full(cache) {
    return
  }
  let batches = collect_batch_plan(prepared, cache)
  let mut bi = 0
  while bi < batches.length() {
    if blob_cache_batch_disabled(cache) || blob_cache_is_full(cache) {
      return
    }
    let batch = batches[bi]
    let input = pack_batch_oids(batch)
    let output = match run_git_batch(self.runner, prepared.repo_dir, input) {
      Ok(o) => o
      Err(_) => {
        blob_cache_disable_batch(cache)
        return
      }
    }
    if output.exit_code() != 0 ||
      output.timed_out() ||
      output.stdout_truncated() {
      blob_cache_disable_batch(cache)
      return
    }
    let blobs = match parse_batch_response(output.stdout(), batch) {
      Some(v) => v
      None => {
        blob_cache_disable_batch(cache)
        return
      }
    }
    let mut i = 0
    while i < blobs.length() {
      let blob = blobs[i]
      if !blob_cache_store(cache, blob.oid, blob.content) {
        return
      }
      i = i + 1
    }
    bi = bi + 1
  }
}

///|
/// Build the bounded read output from cached raw blob bytes. Truncation is
/// derived from the manifest size exactly like the per-file `cat-file blob`
/// path, so both paths return byte-identical results.
fn cached_read_output(
  blob : BlobRecord,
  content : Bytes,
  byte_limit : Int32,
) -> @spi.ReadOutput {
  let truncated = blob.size > byte_limit
  let out : Array[Byte] = if content.length() > byte_limit {
    content.clamped_view(end=byte_limit).to_owned().to_array()
  } else {
    content.to_array()
  }
  @spi.ReadOutput::make(out, truncated)
}
