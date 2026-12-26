///|
const BATCH_MAX_BLOB_BYTES : Int32 = 2097152

///|
const BATCH_MAX_RAW_BYTES : Int64 = 4194304L

///|
const BATCH_MAX_BLOBS : Int32 = 256

///|
const BATCH_TIMEOUT_MS : Int32 = 30000

///|
const BLOB_CACHE_MAX_BYTES : Int64 = 67108864L

///|
priv struct BatchOid {
  oid : String
  size : Int32
}

///|
priv struct BatchBlob {
  oid : String
  content : Bytes
}

///|
priv struct BlobCacheData {
  entries : @hashmap.HashMap[String, Bytes]
  total_bytes : Int64
  batch_disabled : Bool
  full : Bool
}

///|
priv struct BlobCache {
  data : Array[BlobCacheData]
}

///|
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
fn blob_cache_get(cache : BlobCache, oid : String) -> Bytes? {
  cache.data[0].entries.get(oid)
}

///|
fn blob_cache_contains(cache : BlobCache, oid : String) -> Bool {
  cache.data[0].entries.contains(oid)
}

///|
fn blob_cache_batch_disabled(cache : BlobCache) -> Bool {
  cache.data[0].batch_disabled
}

///|
fn blob_cache_is_full(cache : BlobCache) -> Bool {
  cache.data[0].full
}

///|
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
fn blob_cache_disable_batch(cache : BlobCache) -> Unit {
  let state = cache.data[0]
  if !state.batch_disabled {
    cache.data[0] = BlobCacheData::{ ..state, batch_disabled: true, }
  }
}

///|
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
fn pack_batch_oids(batch : Array[BatchOid]) -> Bytes {
  let sb = StringBuilder()
  for item in batch {
    sb.write_string(item.oid)
    sb.write_char('\n')
  }
  @encoding/utf8.encode(sb.to_string())
}

///|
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
