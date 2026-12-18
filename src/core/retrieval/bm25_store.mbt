// Private deterministic on-disk format for the prebuilt BM25 index (ADR-020).
//
// Pure serialization/deserialization only: no file system, network, clock,
// environment or random source is touched here. The caller writes the three
// returned relative files under `.moonwiki/index/bm25/`:
//
// - `manifest.json`: one JSON object with a fixed key order
//   (`format_version`, `schema_version`, `k1`, `b`, `token_policy`,
//   `chunk_count`, `term_count`, `content_digest`, `complete`), LF terminated;
// - `docs.jsonl`: one JSON object per chunk, sorted by chunk id ascending,
//   fixed field order (`schema_version`, `id`, `path`, `start_line`,
//   `end_line`, `language`, `kind`, `heading_path`, `content_hash`, `text`,
//   `token_count`), each line LF terminated;
// - `postings.jsonl`: one JSON object per term, terms in ascending
//   lexicographic order, fixed key order (`term`, `df`, `postings`), where
//   `postings` is `[[doc_index, tf], ...]` with ascending `doc_index` and
//   `doc_index` indexing `docs.jsonl` (0-based), each line LF terminated.
//
// `content_digest` is `fnv1a32:` followed by eight lowercase hexadecimal
// digits: the FNV-1a 32-bit hash over the UTF-8 bytes of `docs.jsonl` followed
// directly by the UTF-8 bytes of `postings.jsonl` (see
// `bm25_store_content_digest`). Strings are escaped as JSON string literals
// with `"` -> `\"`, `\` -> `\\` and every code unit below U+0020 -> `\u00xx`
// (lowercase hex); all other characters are emitted verbatim as UTF-8, matching
// the existing `chunks.jsonl` exporter. Same input yields byte-identical files
// on every run and every backend.

///|
/// Format version written to the store manifest (`1`).
pub const BM25_STORE_FORMAT_VERSION : Int32 = 1

///|
/// Relative name of the store manifest file under `.moonwiki/index/bm25/`.
pub const BM25_STORE_MANIFEST_FILE : String = "manifest.json"

///|
/// Relative name of the chunk records file under `.moonwiki/index/bm25/`.
pub const BM25_STORE_DOCS_FILE : String = "docs.jsonl"

///|
/// Relative name of the term postings file under `.moonwiki/index/bm25/`.
pub const BM25_STORE_POSTINGS_FILE : String = "postings.jsonl"

// ---------------------------------------------------------------------------
// Deterministic serialization helpers
// ---------------------------------------------------------------------------

///|
/// Lowercase hexadecimal digits used by `\u00xx` escapes.
const BM25_STORE_HEX : String = "0123456789abcdef"

///|
/// Append `s` as a complete JSON string literal using the same escaping as the
/// existing index exporter (controls below U+0020 become `\u00xx`).
fn bm25_store_write_json_string(buf : StringBuilder, s : String) -> Unit {
  buf.write_char('"')
  for c in s {
    let code = c.to_int()
    if c == '"' {
      buf.write_string("\\\"")
    } else if c == '\\' {
      buf.write_string("\\\\")
    } else if code < 32 {
      buf.write_string("\\u00")
      buf.write_view(BM25_STORE_HEX[code / 16:code / 16 + 1])
      buf.write_view(BM25_STORE_HEX[code % 16:code % 16 + 1])
    } else {
      buf.write_char(c)
    }
  }
  buf.write_char('"')
}

///|
/// Append a JSON boolean literal.
fn bm25_store_write_bool(buf : StringBuilder, value : Bool) -> Unit {
  if value {
    buf.write_string("true")
  } else {
    buf.write_string("false")
  }
}

///|
/// Append a JSON number for a finite BM25 parameter; zero is canonicalised so
/// `-0.0` and `0.0` serialize identically.
fn bm25_store_write_double(buf : StringBuilder, value : Double) -> Unit {
  if value == 0.0 {
    buf.write_string("0")
  } else {
    buf.write_string(value.to_string())
  }
}

///|
/// Verbatim informational checksum label; not a cryptographic digest.
const BM25_STORE_FNV_OFFSET_BASIS : Int64 = 2166136261

///|
/// FNV-1a 32-bit prime.
const BM25_STORE_FNV_PRIME : Int64 = 16777619

///|
/// Explicit modulus 2^32 so the hash never depends on backend overflow.
const BM25_STORE_MOD_32 : Int64 = 4294967296

///|
/// Fold one UTF-8 byte into the FNV-1a accumulator.
fn bm25_store_fnv_byte(state : Int64, byte : Int32) -> Int64 {
  (state ^ byte.to_int64()) * BM25_STORE_FNV_PRIME % BM25_STORE_MOD_32
}

///|
/// Deterministic content digest of `docs.jsonl` + `postings.jsonl`:
/// FNV-1a 32-bit over the UTF-8 bytes of the two files concatenated in that
/// order, rendered as `fnv1a32:` plus eight lowercase hexadecimal digits.
fn bm25_store_content_digest(
  docs_jsonl : String,
  postings_jsonl : String,
) -> String {
  let mut state : Int64 = BM25_STORE_FNV_OFFSET_BASIS
  for byte in @encoding/utf8.encode(docs_jsonl) {
    state = bm25_store_fnv_byte(state, byte.to_int())
  }
  for byte in @encoding/utf8.encode(postings_jsonl) {
    state = bm25_store_fnv_byte(state, byte.to_int())
  }
  let mut hex = state.to_string(radix=16)
  while hex.length() < 8 {
    hex = "0" + hex
  }
  "fnv1a32:" + hex
}

///|
/// Append one `docs.jsonl` line (without trailing LF) for `entry`.
fn bm25_store_write_doc_line(buf : StringBuilder, entry : ChunkEntry) -> Unit {
  let chunk = entry.chunk()
  buf.write_string("{\"schema_version\":")
  buf.write_string(chunk.schema_version().to_string())
  buf.write_string(",\"id\":")
  bm25_store_write_json_string(buf, chunk.id())
  buf.write_string(",\"path\":")
  bm25_store_write_json_string(buf, chunk.path())
  buf.write_string(",\"start_line\":")
  buf.write_string(chunk.start_line().to_string())
  buf.write_string(",\"end_line\":")
  buf.write_string(chunk.end_line().to_string())
  buf.write_string(",\"language\":")
  bm25_store_write_json_string(buf, chunk.language())
  buf.write_string(",\"kind\":")
  bm25_store_write_json_string(buf, chunk.kind().schema_string())
  buf.write_string(",\"heading_path\":[")
  let mut first = true
  for heading in chunk.heading_path() {
    if !first {
      buf.write_char(',')
    }
    first = false
    bm25_store_write_json_string(buf, heading)
  }
  buf.write_string("]")
  buf.write_string(",\"content_hash\":")
  bm25_store_write_json_string(buf, chunk.content_hash())
  buf.write_string(",\"text\":")
  bm25_store_write_json_string(buf, chunk.text())
  buf.write_string(",\"token_count\":")
  buf.write_string(entry.token_count().to_string())
  buf.write_char('}')
}

///|
/// Serialize a deterministic BM25 index into the three private store files.
///
/// Returns the pairs `("manifest.json", ...)`, `("docs.jsonl", ...)` and
/// `("postings.jsonl", ...)` in that order. The names are relative to
/// `.moonwiki/index/bm25/`; the caller joins them with its directory. Every
/// string is UTF-8, lines are LF terminated and key order is fixed, so the
/// output is byte-identical for equal indexes. `complete` is always `true`.
pub fn serialize_bm25_index(index : Bm25Index) -> Array[(String, String)] {
  let entries = index.entries()
  let docs_buf = StringBuilder()
  for entry in entries {
    bm25_store_write_doc_line(docs_buf, entry)
    docs_buf.write_char('\n')
  }
  let docs_jsonl = docs_buf.to_string()
  // Index postings by term once; entries are already sorted by chunk id, so
  // each term's doc indexes are appended in ascending order.
  let postings_by_term : @hashmap.HashMap[String, Array[(Int32, Int32)]] = @hashmap.HashMap([],
  )
  let mut doc_index = 0
  while doc_index < entries.length() {
    for frequency in entries[doc_index].term_frequencies() {
      let posting : (Int32, Int32) = (doc_index, frequency.frequency())
      match postings_by_term.get(frequency.term()) {
        Some(list) => list.push(posting)
        None => {
          let created : Array[(Int32, Int32)] = [posting]
          postings_by_term.set(frequency.term(), created)
        }
      }
    }
    doc_index = doc_index + 1
  }
  let postings_buf = StringBuilder()
  for frequency in index.document_frequencies() {
    let term = frequency.term()
    postings_buf.write_string("{\"term\":")
    bm25_store_write_json_string(postings_buf, term)
    postings_buf.write_string(",\"df\":")
    postings_buf.write_string(frequency.frequency().to_string())
    postings_buf.write_string(",\"postings\":[")
    match postings_by_term.get(term) {
      Some(list) => {
        let mut first = true
        for posting in list {
          if !first {
            postings_buf.write_char(',')
          }
          first = false
          let (posting_doc_index, tf) = posting
          postings_buf.write_char('[')
          postings_buf.write_string(posting_doc_index.to_string())
          postings_buf.write_char(',')
          postings_buf.write_string(tf.to_string())
          postings_buf.write_char(']')
        }
      }
      None => ()
    }
    postings_buf.write_string("]}")
    postings_buf.write_char('\n')
  }
  let postings_jsonl = postings_buf.to_string()
  let policy = index.token_policy()
  let params = index.params()
  let manifest_buf = StringBuilder()
  manifest_buf.write_string("{\"format_version\":")
  manifest_buf.write_string(BM25_STORE_FORMAT_VERSION.to_string())
  manifest_buf.write_string(",\"schema_version\":")
  manifest_buf.write_string(index.schema_version().to_string())
  manifest_buf.write_string(",\"k1\":")
  bm25_store_write_double(manifest_buf, params.k1())
  manifest_buf.write_string(",\"b\":")
  bm25_store_write_double(manifest_buf, params.b())
  manifest_buf.write_string(",\"token_policy\":{\"min_length\":")
  manifest_buf.write_string(policy.min_length().to_string())
  manifest_buf.write_string(",\"split_identifiers\":")
  bm25_store_write_bool(manifest_buf, policy.split_identifiers())
  manifest_buf.write_string(",\"lowercase\":")
  bm25_store_write_bool(manifest_buf, policy.lowercase())
  manifest_buf.write_string(",\"cjk_bigrams\":")
  bm25_store_write_bool(manifest_buf, policy.cjk_bigrams())
  manifest_buf.write_string(",\"stop_words\":[")
  let mut first_stop = true
  for stop_word in policy.stop_words() {
    if !first_stop {
      manifest_buf.write_char(',')
    }
    first_stop = false
    bm25_store_write_json_string(manifest_buf, stop_word)
  }
  manifest_buf.write_string("]}")
  manifest_buf.write_string(",\"chunk_count\":")
  manifest_buf.write_string(index.length().to_string())
  manifest_buf.write_string(",\"term_count\":")
  manifest_buf.write_string(index.document_frequencies().length().to_string())
  manifest_buf.write_string(",\"content_digest\":")
  bm25_store_write_json_string(
    manifest_buf,
    bm25_store_content_digest(docs_jsonl, postings_jsonl),
  )
  manifest_buf.write_string(",\"complete\":")
  bm25_store_write_bool(manifest_buf, true)
  manifest_buf.write_char('}')
  manifest_buf.write_char('\n')
  let manifest_json = manifest_buf.to_string()
  [
    (BM25_STORE_MANIFEST_FILE, manifest_json),
    (BM25_STORE_DOCS_FILE, docs_jsonl),
    (BM25_STORE_POSTINGS_FILE, postings_jsonl),
  ]
}

// ---------------------------------------------------------------------------
// Parsing and validation helpers
// ---------------------------------------------------------------------------

///|
/// Find one store file by relative name; the `bm25/`-prefixed spelling is
/// accepted as well. Duplicate entries and missing files are errors.
fn bm25_store_lookup_file(
  files : Array[(String, String)],
  name : String,
) -> Result[String, RetrievalError] {
  let prefixed = "bm25/" + name
  let mut found : String? = None
  for entry in files {
    let (key, content) = entry
    if key == name || key == prefixed {
      match found {
        Some(_) =>
          return Err(InvalidBm25Store("duplicate store file entry: " + name))
        None => found = Some(content)
      }
    }
  }
  match found {
    Some(content) => Ok(content)
    None => Err(InvalidBm25Store("missing store file: " + name))
  }
}

///|
/// Whether a parsed JSON value is an object.
fn bm25_store_is_object(value : @json.Json) -> Bool {
  match value {
    @json.Json::Object(_) => true
    _ => false
  }
}

///|
/// Read a named field of a parsed JSON value, or `None` when absent or when
/// the value is not an object.
fn bm25_store_field(value : @json.Json, name : String) -> @json.Json? {
  match value {
    @json.Json::Object(fields) => fields.get(name)
    _ => None
  }
}

///|
/// Parse a JSON number as an integral `Int32`.
fn bm25_store_json_int(
  value : @json.Json,
  context : String,
) -> Result[Int32, RetrievalError] {
  match value {
    @json.Json::Number(number, ..) => {
      if !(number >= -2147483648.0) || !(number <= 2147483647.0) {
        return Err(InvalidBm25Store(context + " is out of Int32 range"))
      }
      let truncated = number.to_int()
      if truncated.to_double() != number {
        return Err(InvalidBm25Store(context + " must be an integer"))
      }
      Ok(truncated)
    }
    _ => Err(InvalidBm25Store(context + " must be an integer"))
  }
}

///|
/// Read a required integral `Int32` field.
fn bm25_store_int_field(
  value : @json.Json,
  name : String,
) -> Result[Int32, RetrievalError] {
  match bm25_store_field(value, name) {
    Some(field) => bm25_store_json_int(field, "field '" + name + "'")
    None => Err(InvalidBm25Store("missing field '" + name + "'"))
  }
}

///|
/// Read a required string field.
fn bm25_store_string_field(
  value : @json.Json,
  name : String,
) -> Result[String, RetrievalError] {
  match bm25_store_field(value, name) {
    Some(@json.Json::String(text)) => Ok(text)
    Some(_) => Err(InvalidBm25Store("field '" + name + "' must be a string"))
    None => Err(InvalidBm25Store("missing field '" + name + "'"))
  }
}

///|
/// Read a required boolean field.
fn bm25_store_bool_field(
  value : @json.Json,
  name : String,
) -> Result[Bool, RetrievalError] {
  match bm25_store_field(value, name) {
    Some(@json.Json::True) => Ok(true)
    Some(@json.Json::False) => Ok(false)
    Some(_) => Err(InvalidBm25Store("field '" + name + "' must be a boolean"))
    None => Err(InvalidBm25Store("missing field '" + name + "'"))
  }
}

///|
/// Read a required number field as a `Double`.
fn bm25_store_double_field(
  value : @json.Json,
  name : String,
) -> Result[Double, RetrievalError] {
  match bm25_store_field(value, name) {
    Some(@json.Json::Number(number, ..)) => Ok(number)
    Some(_) => Err(InvalidBm25Store("field '" + name + "' must be a number"))
    None => Err(InvalidBm25Store("missing field '" + name + "'"))
  }
}

///|
/// Read a required array-of-strings field.
fn bm25_store_string_array_field(
  value : @json.Json,
  name : String,
) -> Result[Array[String], RetrievalError] {
  let items = match bm25_store_field(value, name) {
    Some(@json.Json::Array(items)) => items
    Some(_) =>
      return Err(InvalidBm25Store("field '" + name + "' must be an array"))
    None => return Err(InvalidBm25Store("missing field '" + name + "'"))
  }
  let out : Array[String] = []
  for item in items {
    match item {
      @json.Json::String(text) => out.push(text)
      _ =>
        return Err(
          InvalidBm25Store("field '" + name + "' must contain only strings"),
        )
    }
  }
  Ok(out)
}

///|
/// Validate and parse the manifest, returning parameters, token policy and the
/// declared counts. The digest is checked against the raw docs/postings text.
fn bm25_store_parse_manifest(
  manifest_text : String,
  docs_jsonl : String,
  postings_jsonl : String,
) -> Result[(Bm25Params, TokenPolicy, Int32, Int32), RetrievalError] {
  let manifest = @json.parse(manifest_text, reject_duplicate_keys=true) catch {
    _ => return Err(InvalidBm25Store("manifest.json is not valid JSON"))
  }
  if !bm25_store_is_object(manifest) {
    return Err(InvalidBm25Store("manifest.json must be a JSON object"))
  }
  let format_version = match bm25_store_int_field(manifest, "format_version") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if format_version != BM25_STORE_FORMAT_VERSION {
    return Err(
      InvalidBm25Store(
        "unsupported format_version: expected " +
        BM25_STORE_FORMAT_VERSION.to_string() +
        ", got " +
        format_version.to_string(),
      ),
    )
  }
  let schema_version = match bm25_store_int_field(manifest, "schema_version") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if schema_version != INDEX_SCHEMA_VERSION {
    return Err(
      InvalidBm25Store(
        "unsupported schema_version: expected " +
        INDEX_SCHEMA_VERSION.to_string() +
        ", got " +
        schema_version.to_string(),
      ),
    )
  }
  let k1 = match bm25_store_double_field(manifest, "k1") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let b = match bm25_store_double_field(manifest, "b") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let params = match Bm25Params::make(k1, b) {
    Ok(params) => params
    Err(e) =>
      return Err(InvalidBm25Store("invalid bm25 params: " + e.message()))
  }
  let policy_value = match bm25_store_field(manifest, "token_policy") {
    Some(value) => value
    None =>
      return Err(InvalidBm25Store("manifest missing field 'token_policy'"))
  }
  if !bm25_store_is_object(policy_value) {
    return Err(InvalidBm25Store("field 'token_policy' must be an object"))
  }
  let min_length = match bm25_store_int_field(policy_value, "min_length") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let split_identifiers = match
    bm25_store_bool_field(policy_value, "split_identifiers") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let lowercase = match bm25_store_bool_field(policy_value, "lowercase") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let cjk_bigrams = match bm25_store_bool_field(policy_value, "cjk_bigrams") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  // `stop_words` is written by this serializer so custom policies round-trip;
  // it is optional for compatibility with minimal hand-written manifests.
  let stop_words = match bm25_store_field(policy_value, "stop_words") {
    Some(_) =>
      match bm25_store_string_array_field(policy_value, "stop_words") {
        Ok(words) => words
        Err(e) => return Err(e)
      }
    None => []
  }
  let policy = match
    TokenPolicy::make(min_length, split_identifiers, lowercase, stop_words) {
    Ok(policy) => policy.with_cjk_bigrams(cjk_bigrams)
    Err(e) =>
      return Err(InvalidBm25Store("invalid token_policy: " + e.message()))
  }
  let chunk_count = match bm25_store_int_field(manifest, "chunk_count") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if chunk_count < 0 {
    return Err(InvalidBm25Store("chunk_count must be >= 0"))
  }
  let term_count = match bm25_store_int_field(manifest, "term_count") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if term_count < 0 {
    return Err(InvalidBm25Store("term_count must be >= 0"))
  }
  let digest = match bm25_store_string_field(manifest, "content_digest") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let expected_digest = bm25_store_content_digest(docs_jsonl, postings_jsonl)
  if digest != expected_digest {
    return Err(
      InvalidBm25Store(
        "content_digest mismatch: manifest has " +
        digest +
        ", computed " +
        expected_digest,
      ),
    )
  }
  let complete = match bm25_store_bool_field(manifest, "complete") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if !complete {
    return Err(InvalidBm25Store("manifest complete is false"))
  }
  Ok((params, policy, chunk_count, term_count))
}

///|
/// Split a JSONL file into its lines. LF terminates every line; a final LF is
/// optional, and empty lines inside the file are rejected as corruption.
fn bm25_store_jsonl_lines(
  content : String,
  file_name : String,
) -> Result[Array[String], RetrievalError] {
  let out : Array[String] = []
  if content.length() == 0 {
    return Ok(out)
  }
  let parts : Array[String] = []
  for part in content.split("\n") {
    parts.push(part.to_owned())
  }
  let mut i = 0
  while i < parts.length() {
    let line = parts[i]
    let is_last = i == parts.length() - 1
    if is_last && line.length() == 0 {
      break
    }
    if line.length() == 0 {
      return Err(
        InvalidBm25Store(
          file_name + " has an empty line at line " + (i + 1).to_string(),
        ),
      )
    }
    out.push(line)
    i = i + 1
  }
  Ok(out)
}

///|
/// Map a chunk kind schema spelling back to the inventory file kind used by
/// `Chunk::make`; every `ChunkKind` has an exact inverse here.
fn bm25_store_file_kind_from_schema(kind : String) -> @model.FileKind? {
  if kind == "code" {
    Some(@model.FileKind::Source)
  } else if kind == "doc" {
    Some(@model.FileKind::Documentation)
  } else if kind == "config" {
    Some(@model.FileKind::Config)
  } else if kind == "manifest" {
    Some(@model.FileKind::Manifest)
  } else if kind == "other" {
    Some(@model.FileKind::Other)
  } else {
    None
  }
}

///|
/// Parse one `docs.jsonl` line into the chunk and its recorded token count.
fn bm25_store_parse_doc_line(
  line : String,
  line_number : Int32,
) -> Result[(Chunk, Int32), RetrievalError] {
  let context = "docs.jsonl line " + line_number.to_string()
  let parsed = @json.parse(line, reject_duplicate_keys=true) catch {
    _ => return Err(InvalidBm25Store(context + " is not valid JSON"))
  }
  if !bm25_store_is_object(parsed) {
    return Err(InvalidBm25Store(context + " must be a JSON object"))
  }
  let schema_version = match bm25_store_int_field(parsed, "schema_version") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if schema_version != CHUNK_SCHEMA_VERSION {
    return Err(
      InvalidBm25Store(
        context +
        " has unsupported schema_version " +
        schema_version.to_string(),
      ),
    )
  }
  let id = match bm25_store_string_field(parsed, "id") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let path_text = match bm25_store_string_field(parsed, "path") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let start_line = match bm25_store_int_field(parsed, "start_line") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let end_line = match bm25_store_int_field(parsed, "end_line") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let language = match bm25_store_string_field(parsed, "language") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let kind_text = match bm25_store_string_field(parsed, "kind") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let file_kind = match bm25_store_file_kind_from_schema(kind_text) {
    Some(kind) => kind
    None =>
      return Err(InvalidBm25Store(context + " has unknown kind: " + kind_text))
  }
  let heading_path = match
    bm25_store_string_array_field(parsed, "heading_path") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let content_hash = match bm25_store_string_field(parsed, "content_hash") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let text = match bm25_store_string_field(parsed, "text") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let token_count = match bm25_store_int_field(parsed, "token_count") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if token_count < 0 {
    return Err(InvalidBm25Store(context + " token_count must be >= 0"))
  }
  let path = match @model.RepoPath::parse(path_text) {
    Ok(path) => path
    Err(e) =>
      return Err(
        InvalidBm25Store(context + " has invalid path: " + e.message()),
      )
  }
  let chunk = match
    Chunk::make(
      path, start_line, end_line, language, file_kind, heading_path, content_hash,
      text,
    ) {
    Ok(chunk) => chunk
    Err(e) => return Err(InvalidBm25Store(context + ": " + e.message()))
  }
  if chunk.id() != id {
    return Err(
      InvalidBm25Store(context + " id does not match path and line range"),
    )
  }
  Ok((chunk, token_count))
}

///|
/// Parse one `postings.jsonl` line into `(term, df, [(doc_index, tf), ...])`.
fn bm25_store_parse_postings_line(
  line : String,
  line_number : Int32,
  doc_count : Int32,
) -> Result[(String, Int32, Array[(Int32, Int32)]), RetrievalError] {
  let context = "postings.jsonl line " + line_number.to_string()
  let parsed = @json.parse(line, reject_duplicate_keys=true) catch {
    _ => return Err(InvalidBm25Store(context + " is not valid JSON"))
  }
  if !bm25_store_is_object(parsed) {
    return Err(InvalidBm25Store(context + " must be a JSON object"))
  }
  let term = match bm25_store_string_field(parsed, "term") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  if term.length() == 0 {
    return Err(InvalidBm25Store(context + " has an empty term"))
  }
  let df = match bm25_store_int_field(parsed, "df") {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let raw_postings = match bm25_store_field(parsed, "postings") {
    Some(@json.Json::Array(items)) => items
    Some(_) =>
      return Err(InvalidBm25Store(context + " postings must be an array"))
    None => return Err(InvalidBm25Store(context + " missing field 'postings'"))
  }
  if df < 1 || df != raw_postings.length() {
    return Err(
      InvalidBm25Store(
        context + " df must equal the number of postings and be >= 1",
      ),
    )
  }
  let postings : Array[(Int32, Int32)] = []
  let mut previous_doc_index = -1
  let mut i = 0
  while i < raw_postings.length() {
    let pair = match raw_postings[i] {
      @json.Json::Array(items) => items
      _ =>
        return Err(
          InvalidBm25Store(
            context + " postings entries must be [doc_index, tf]",
          ),
        )
    }
    if pair.length() != 2 {
      return Err(
        InvalidBm25Store(context + " postings entries must be [doc_index, tf]"),
      )
    }
    let doc_index = match bm25_store_json_int(pair[0], context + " doc_index") {
      Ok(value) => value
      Err(e) => return Err(e)
    }
    let tf = match bm25_store_json_int(pair[1], context + " tf") {
      Ok(value) => value
      Err(e) => return Err(e)
    }
    if doc_index < 0 || doc_index >= doc_count {
      return Err(
        InvalidBm25Store(
          context +
          " doc_index " +
          doc_index.to_string() +
          " is out of range for " +
          doc_count.to_string() +
          " docs",
        ),
      )
    }
    if doc_index <= previous_doc_index {
      return Err(
        InvalidBm25Store(
          context + " postings doc_index must be strictly ascending",
        ),
      )
    }
    if tf < 1 {
      return Err(InvalidBm25Store(context + " tf must be >= 1"))
    }
    previous_doc_index = doc_index
    postings.push((doc_index, tf))
    i = i + 1
  }
  Ok((term, df, postings))
}

///|
/// Parse and validate the private BM25 store files back into a `Bm25Index`.
///
/// `files` holds `(relative_name, content)` pairs; the three required names are
/// `manifest.json`, `docs.jsonl` and `postings.jsonl` (the `bm25/`-prefixed
/// spelling is accepted too). The function is the inverse of
/// `serialize_bm25_index`: for any index built by `build_index` /
/// `build_index_with_policy`, parsing its serialized files yields an index
/// structurally equal (`==`) to the original, including the restored
/// `token_policy` (`Bm25Index::token_policy`). Query text tokenized with that
/// policy therefore reproduces `search` results exactly.
///
/// Validation is fail-closed and returns `Err(InvalidBm25Store(...))` — never a
/// panic — for missing or duplicate files, malformed or truncated JSON,
/// unsupported `format_version` / `schema_version` / chunk schema version,
/// invalid BM25 parameters or token policy, `complete = false`, digest or
/// declared-count mismatches, chunk ids that are not strictly increasing
/// (including duplicates), unknown chunk kinds, terms that are not strictly
/// increasing (including duplicates), postings whose `doc_index` is out of
/// range or not strictly ascending, and token counts that disagree with the
/// postings.
pub fn parse_bm25_index(
  files : Array[(String, String)],
) -> Result[Bm25Index, RetrievalError] {
  let manifest_text = match
    bm25_store_lookup_file(files, BM25_STORE_MANIFEST_FILE) {
    Ok(text) => text
    Err(e) => return Err(e)
  }
  let docs_text = match bm25_store_lookup_file(files, BM25_STORE_DOCS_FILE) {
    Ok(text) => text
    Err(e) => return Err(e)
  }
  let postings_text = match
    bm25_store_lookup_file(files, BM25_STORE_POSTINGS_FILE) {
    Ok(text) => text
    Err(e) => return Err(e)
  }
  let (params, policy, chunk_count, term_count) = match
    bm25_store_parse_manifest(manifest_text, docs_text, postings_text) {
    Ok(parsed) => parsed
    Err(e) => return Err(e)
  }
  let doc_lines = match
    bm25_store_jsonl_lines(docs_text, BM25_STORE_DOCS_FILE) {
    Ok(lines) => lines
    Err(e) => return Err(e)
  }
  if doc_lines.length() != chunk_count {
    return Err(
      InvalidBm25Store(
        "chunk_count mismatch: manifest declares " +
        chunk_count.to_string() +
        ", docs.jsonl has " +
        doc_lines.length().to_string() +
        " line(s)",
      ),
    )
  }
  let chunks : Array[Chunk] = []
  let token_counts : Array[Int32] = []
  let mut previous_id : String? = None
  let mut i = 0
  while i < doc_lines.length() {
    let (chunk, token_count) = match
      bm25_store_parse_doc_line(doc_lines[i], i + 1) {
      Ok(parsed) => parsed
      Err(e) => return Err(e)
    }
    match previous_id {
      Some(previous) =>
        if previous.lexical_compare(chunk.id()) >= 0 {
          return Err(
            InvalidBm25Store(
              "docs.jsonl chunk id must be strictly increasing (duplicate or out-of-order: " +
              chunk.id() +
              ")",
            ),
          )
        }
      None => ()
    }
    previous_id = Some(chunk.id())
    chunks.push(chunk)
    token_counts.push(token_count)
    i = i + 1
  }
  let postings_lines = match
    bm25_store_jsonl_lines(postings_text, BM25_STORE_POSTINGS_FILE) {
    Ok(lines) => lines
    Err(e) => return Err(e)
  }
  if postings_lines.length() != term_count {
    return Err(
      InvalidBm25Store(
        "term_count mismatch: manifest declares " +
        term_count.to_string() +
        ", postings.jsonl has " +
        postings_lines.length().to_string() +
        " line(s)",
      ),
    )
  }
  let term_frequencies_per_doc : Array[Array[TermFrequency]] = []
  let tf_sums : Array[Int64] = []
  let mut d = 0
  while d < chunks.length() {
    let frequencies : Array[TermFrequency] = []
    term_frequencies_per_doc.push(frequencies)
    tf_sums.push(0L)
    d = d + 1
  }
  let global_frequencies : Array[TermFrequency] = []
  let mut previous_term : String? = None
  let mut p = 0
  while p < postings_lines.length() {
    let (term, df, postings) = match
      bm25_store_parse_postings_line(postings_lines[p], p + 1, chunks.length()) {
      Ok(parsed) => parsed
      Err(e) => return Err(e)
    }
    match previous_term {
      Some(previous) =>
        if previous.lexical_compare(term) >= 0 {
          return Err(
            InvalidBm25Store(
              "postings.jsonl term must be strictly increasing (duplicate or out-of-order: " +
              term +
              ")",
            ),
          )
        }
      None => ()
    }
    previous_term = Some(term)
    global_frequencies.push(TermFrequency::{ term, frequency: df, })
    for posting in postings {
      let (doc_index, tf) = posting
      term_frequencies_per_doc[doc_index].push(TermFrequency::{
        term,
        frequency: tf,
      })
      tf_sums[doc_index] = tf_sums[doc_index] + tf.to_int64()
    }
    p = p + 1
  }
  let entries : Array[ChunkEntry] = []
  let mut total_tokens : Int64 = 0L
  let mut e = 0
  while e < chunks.length() {
    if tf_sums[e] != token_counts[e].to_int64() {
      return Err(
        InvalidBm25Store(
          "token_count mismatch for chunk " +
          chunks[e].id() +
          ": docs.jsonl declares " +
          token_counts[e].to_string() +
          " but postings sum to " +
          tf_sums[e].to_string(),
        ),
      )
    }
    entries.push(ChunkEntry::{
      chunk: chunks[e],
      token_count: token_counts[e],
      term_frequencies: term_frequencies_per_doc[e],
    })
    total_tokens = total_tokens + token_counts[e].to_int64()
    e = e + 1
  }
  if total_tokens > 2147483647L {
    return Err(InvalidBm25Store("total token count exceeds Int32 range"))
  }
  Ok(Bm25Index::{
    schema_version: INDEX_SCHEMA_VERSION,
    params,
    entries,
    document_frequencies: global_frequencies,
    total_token_count: total_tokens.to_int(),
    token_policy: policy,
  })
}
