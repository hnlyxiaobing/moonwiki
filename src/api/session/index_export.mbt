// BM25 index export (additive to api:session@v2, task-10).
//
// `app:usecases` exposes only chunk *counts* (`IndexReport`), because the use
// case layer does no I/O by design. The entry layer must still materialize the
// product artifacts `.moonwiki/index/chunks.jsonl` + `manifest.json`
// (product-spec §8.4), so this additive facade re-runs the frozen snapshot +
// chunk pipeline over the session's `GitAccess` and returns the exact file
// contents as strings. The cli writes them through its own `FileSystem`; the
// api never touches the filesystem.
//
// SPEC-6 ruling: M2 ships BM25 only. No embedding provider is called here, the
// manifest records `index_mode = "bm25"`, and `embedding_model` stays absent:
// hybrid/vector output is never claimed without vectors.

// ---------------------------------------------------------------------------
// Export DTO
// ---------------------------------------------------------------------------

///|
/// The materialized BM25 index: counts for the run summary plus the exact file
/// contents for `.moonwiki/index/chunks.jsonl` and `manifest.json`.
///
/// Both blobs are deterministic functions of the snapshot and the inventory
/// policy: no clock, no randomness, stable key order and stable chunk order.
pub(all) struct IndexExport {
  /// The caller-supplied run id (echoed in the summary).
  run_id : String
  /// Number of chunk records written.
  chunk_count : Int32
  /// Eligible files that were indexed successfully.
  files_indexed : Int32
  /// Eligible files in the snapshot.
  files_eligible : Int32
  /// True when any eligible file failed to read/chunk (never hidden).
  partial : Bool
  /// Additive ADR-019 C0: eligible files skipped during chunking.
  skipped_files : Int32
  /// Additive ADR-019 C0: deterministic `(reason, count)` skip breakdown sorted
  /// by reason (`read-failed` / `empty-text` / `chunk-failed`).
  skipped_reasons : Array[(String, Int32)]
  /// `chunks.jsonl` contents (one JSON object per line, LF terminated).
  chunks_jsonl : String
  /// `manifest.json` contents (single deterministic JSON object).
  manifest_json : String
  /// Prebuilt BM25 store files (ADR-020), as `(relative_path, content)` pairs
  /// relative to the index directory: `bm25/manifest.json`, `bm25/docs.jsonl`
  /// and `bm25/postings.jsonl`, in that order. Deterministic; written in the
  /// same publish transaction as `chunks.jsonl` and `manifest.json`.
  bm25_files : Array[(String, String)]
}

// ---------------------------------------------------------------------------
// Small deterministic JSON helpers
// ---------------------------------------------------------------------------
//
// The index artifacts are multi-megabyte strings: `chunks.jsonl` for the
// reference repository is ~4.7 MB. Building them by repeated `out = out + ...`
// copies the prefix once per character/line (quadratic). Every helper below
// writes into one builder instead, so serialization stays linear. Field order,
// escaping rules and the LF terminator are unchanged byte for byte.

///|
/// Lowercase hex digits used by `\u00XX` escapes.
const EXPORT_HEX : String = "0123456789abcdef"

///|
/// Append a string escaped for a JSON string literal body (no quotes).
///
/// - `"` -> `\"`, `\` -> `\\`;
/// - every code unit below U+0020 -> `\u00xx` (lowercase hex, as before);
/// - everything else is copied verbatim, so non-ASCII text is not escaped.
fn export_json_escape(buf : StringBuilder, s : String) -> Unit {
  for c in s {
    let code = c.to_int()
    if c == '"' {
      buf.write_string("\\\"")
    } else if c == '\\' {
      buf.write_string("\\\\")
    } else if code < 32 {
      buf.write_string("\\u00")
      buf.write_view(EXPORT_HEX[code / 16:code / 16 + 1])
      buf.write_view(EXPORT_HEX[code % 16:code % 16 + 1])
    } else {
      buf.write_char(c)
    }
  }
}

///|
/// Append a string as a complete JSON string literal.
fn write_export_json_string(buf : StringBuilder, s : String) -> Unit {
  buf.write_char('"')
  export_json_escape(buf, s)
  buf.write_char('"')
}

// ---------------------------------------------------------------------------
// Facade
// ---------------------------------------------------------------------------

///|
/// Rebuild the BM25 index over the session's source and return the artifact
/// contents (product-spec §8.4). Zero model, zero embedding, zero network for
/// a local source; a remote source uses the already-wired `GitAccess`.
///
/// A closed session or an already-cancelled caller token is rejected before
/// any provider is touched, mirroring the other facades.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] Session::export_index_reusing(
  self : Session[G, M, E],
  options : IndexOptions,
  materialization : @usecases.IndexMaterialization?,
  rc : RunControl[P, C],
) -> Result[IndexExport, SessionError] {
  if self.is_closed() {
    return Err(Closed("session is closed"))
  }
  if rc.cancel.is_cancelled() {
    return Err(UseCase(@usecases.UseCaseError::Cancelled))
  }
  let run_token = @spi.FakeCancellationToken::make()
  let reg = rc.cancel.on_cancel(fn(_ : Unit) { run_token.cancel() })
  let seq : Array[Int32] = [0]
  emit_index_progress(rc.progress, "index.export.start", options.run_id, seq[0])
  seq[0] = seq[0] + 1
  let usable = match materialization {
    Some(mat) =>
      mat.source_key ==
      @usecases.index_materialization_source_key(
        options.source,
        options.inventory_policy,
      ) &&
      mat.chunks.length() <= @usecases.INDEX_MATERIALIZATION_MAX_CHUNKS &&
      mat.total_chunk_chars <= @usecases.INDEX_MATERIALIZATION_MAX_CHUNK_CHARS
    None => false
  }
  let result = if usable {
    let mat = match materialization {
      Some(value) => value
      None => abort("unreachable: usable materialization is present")
    }
    emit_index_export_mode(rc.progress, options.run_id, seq, "shared")
    export_index_blobs_from_materialization(options, mat, run_token)
  } else {
    emit_index_export_mode(rc.progress, options.run_id, seq, "fallback")
    export_index_blobs(
      rc.progress,
      options.run_id,
      seq,
      self.git,
      options,
      self.snapshot_commit_resolver[0],
      run_token,
    )
  }
  reg.dispose()
  match result {
    Ok(exported) => {
      emit_index_progress(
        rc.progress,
        "index.export.done",
        options.run_id,
        seq[0],
      )
      seq[0] = seq[0] + 1
      Ok(exported)
    }
    Err(e) => Err(e)
  }
}

///|
/// Emit the additive shared-materialization mode event consumed by the ledger
/// recorder (`mode=shared|fallback`).
fn[P : @spi.ProgressSink] emit_index_export_mode(
  progress : P,
  run_id : String,
  seq : Array[Int32],
  mode : String,
) -> Unit {
  match
    @spi.RunEvent::make(
      "index.export.mode",
      run_id,
      seq[0],
      @spi.RunEventPayload::Text("mode=" + mode),
      None,
    ) {
    Ok(event) => {
      let _ = progress.emit(event)
      seq[0] = seq[0] + 1
    }
    Err(_) => ()
  }
}

///|
/// Rebuild the BM25 index over the session's source and return the artifact
/// contents (product-spec §8.4). Zero model, zero embedding, zero network for
/// a local source; a remote source uses the already-wired `GitAccess`.
///
/// A closed session or an already-cancelled caller token is rejected before
/// any provider is touched, mirroring the other facades.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] Session::export_index(
  self : Session[G, M, E],
  options : IndexOptions,
  rc : RunControl[P, C],
) -> Result[IndexExport, SessionError] {
  if self.is_closed() {
    return Err(Closed("session is closed"))
  }
  if rc.cancel.is_cancelled() {
    return Err(UseCase(@usecases.UseCaseError::Cancelled))
  }
  let run_token = @spi.FakeCancellationToken::make()
  let reg = rc.cancel.on_cancel(fn(_ : Unit) { run_token.cancel() })
  // The export allocates event sequences from its own local counter. The CLI
  // progress sinks renumber defensively (monotonic within the run) so a
  // generate run that already consumed sequences cannot regress.
  let seq : Array[Int32] = [0]
  emit_index_progress(rc.progress, "index.export.start", options.run_id, seq[0])
  seq[0] = seq[0] + 1
  let result = export_index_blobs(
    rc.progress,
    options.run_id,
    seq,
    self.git,
    options,
    self.snapshot_commit_resolver[0],
    run_token,
  )
  reg.dispose()
  match result {
    Ok(exported) => {
      emit_index_progress(
        rc.progress,
        "index.export.done",
        options.run_id,
        seq[0],
      )
      seq[0] = seq[0] + 1
      Ok(exported)
    }
    Err(e) => Err(e)
  }
}

///|
/// Emit one progress event; a sink failure never aborts the export (a progress
/// failure must not change the artifact contents — architecture §6.1).
fn[P : @spi.ProgressSink] emit_index_progress(
  progress : P,
  kind : String,
  run_id : String,
  seq : Int32,
) -> Unit {
  match
    @spi.RunEvent::make(
      kind,
      run_id,
      seq,
      @spi.RunEventPayload::Text("chunks"),
      None,
    ) {
    Ok(event) => {
      let _ = progress.emit(event)
    }
    Err(_) => ()
  }
}

///|
/// Emit a rate-limited file-count progress metric (throttled to one event per
/// `INDEX_EXPORT_PROGRESS_EVERY` files so the channel stays bounded even on a
/// 50k-file repository).
fn[P : @spi.ProgressSink] emit_index_export_metric(
  progress : P,
  run_id : String,
  seq : Int32,
  name : String,
  files : Int32,
) -> Unit {
  match
    @spi.RunEvent::make(
      "index.export.progress",
      run_id,
      seq,
      @spi.RunEventPayload::Metric(name, files.to_int64().to_double()),
      None,
    ) {
    Ok(event) => {
      let _ = progress.emit(event)
    }
    Err(_) => ()
  }
}

///|
/// One status metric per 50 indexed files (plus the final count): bounded
/// progress for the long index-export tail without a per-file event storm.
const INDEX_EXPORT_PROGRESS_EVERY : Int32 = 50

///|
/// Prepare -> manifest -> inventory snapshot -> chunk -> serialize. Emits
/// rate-limited file-count progress metrics through the run's progress sink.
fn[G : @spi.GitAccess, P : @spi.ProgressSink] export_index_blobs(
  progress : P,
  run_id : String,
  seq : Array[Int32],
  git : G,
  options : IndexOptions,
  snapshot_commit : (@spi.SnapshotHandle) -> String?,
  cancel : @spi.FakeCancellationToken,
) -> Result[IndexExport, SessionError] {
  let handle = match
    git.prepare(options.source, options.inventory_policy, cancel) {
    Ok(h) => h
    Err(e) => return Err(UseCase(@usecases.from_spi(e)))
  }
  let raw = match collect_export_files(git, handle, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let snapshot = match
    build_export_snapshot(
      handle,
      options.source,
      options.inventory_policy,
      raw,
      snapshot_commit(handle),
    ) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let chunks : Array[@retrieval.Chunk] = []
  let mut skipped : Int32 = 0
  let skip_reasons : Array[(String, Int32)] = []
  let mut eligible : Int32 = 0
  let mut last_reported : Int32 = 0
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    eligible = eligible + 1
    if cancel.is_cancelled() {
      return Err(UseCase(@usecases.UseCaseError::Cancelled))
    }
    match git.read(handle, entry.path().to_string(), 1048576) {
      Err(_) => {
        skipped = skipped + 1
        record_export_skip(skip_reasons, "read-failed")
      }
      Ok(view) => {
        let text = @encoding/utf8.decode_lossy(
          Bytes::from_array(view.content()),
        )
        if text.length() == 0 {
          skipped = skipped + 1
          record_export_skip(skip_reasons, "empty-text")
        } else {
          // ADR-019 C0: the same deterministic language normalisation as the
          // app chunk path keeps index/generate/search chunk identities equal.
          let language = @retrieval.normalize_chunk_language(entry.language())
          match
            @retrieval.ChunkInput::make(
              entry.path(),
              language,
              entry.kind(),
              entry.content_hash(),
              text,
            ) {
            Err(_) => {
              skipped = skipped + 1
              record_export_skip(skip_reasons, "chunk-failed")
            }
            Ok(input) =>
              match
                @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
                Ok(more) =>
                  for chunk in more {
                    chunks.push(chunk)
                  }
                Err(_) => {
                  skipped = skipped + 1
                  record_export_skip(skip_reasons, "chunk-failed")
                }
              }
          }
        }
      }
    }
    // Rate-limited progress: one metric per N processed files so the long
    // tail stays visible without flooding the channel (architecture §5.5).
    if eligible - last_reported >= INDEX_EXPORT_PROGRESS_EVERY {
      emit_index_export_metric(progress, run_id, seq[0], "files_done", eligible)
      seq[0] = seq[0] + 1
      emit_index_export_metric(
        progress,
        run_id,
        seq[0],
        "files_total",
        eligible,
      )
      seq[0] = seq[0] + 1
      last_reported = eligible
    }
  }
  if eligible != last_reported {
    emit_index_export_metric(progress, run_id, seq[0], "files_done", eligible)
    seq[0] = seq[0] + 1
    emit_index_export_metric(progress, run_id, seq[0], "files_total", eligible)
    seq[0] = seq[0] + 1
  }
  let (chunks_jsonl, languages) = serialize_export_chunks(chunks)
  let partial = skipped > 0
  // ADR-020: serialize the deterministic prebuilt BM25 store alongside the
  // public chunk records. The store files are published in the same index
  // directory and recorded additively in `manifest.json`.
  let bm25_index = @retrieval.build_index(
    chunks,
    @retrieval.Bm25Params::default(),
  )
  let bm25_files = serialize_export_bm25(bm25_index)
  let bm25_file_names = export_bm25_file_names(bm25_files)
  let repo_url = export_repo_url(options.source)
  let manifest = match
    @reporting.IndexManifest::make(
      @reporting.INDEX_SCHEMA_VERSION,
      repo_url,
      snapshot.commit(),
      "1970-01-01T00:00:00Z",
      eligible,
      chunks.length(),
      languages,
      @reporting.IndexMode::Bm25,
      None,
      !partial,
    ) {
    Ok(m) => m
    Err(e) => return Err(UseCase(@usecases.from_reporting(e)))
  }
  let bm25_info = match
    @reporting.Bm25IndexInfo::make(
      @retrieval.BM25_STORE_FORMAT_VERSION,
      chunks.length(),
      bm25_file_names,
      true,
    ) {
    Ok(info) => info
    Err(e) => return Err(UseCase(@usecases.from_reporting(e)))
  }
  let manifest = match snapshot.commit_reason() {
    Some(reason) => manifest.with_commit_reason(reason)
    None => manifest
  }
  let manifest = manifest.with_bm25_index(bm25_info)
  let skipped_sorted : Array[(String, Int32)] = []
  for pair in skip_reasons {
    skipped_sorted.push(pair)
  }
  skipped_sorted.sort_by(fn(a, b) { a.0.lexical_compare(b.0) })
  let manifest = match manifest.with_skipped_summary(skipped, skipped_sorted) {
    Ok(value) => value
    Err(e) => return Err(UseCase(@usecases.from_reporting(e)))
  }
  Ok(IndexExport::{
    run_id: options.run_id,
    chunk_count: chunks.length(),
    files_indexed: eligible - skipped,
    files_eligible: eligible,
    partial,
    skipped_files: skipped,
    skipped_reasons: skipped_sorted,
    chunks_jsonl,
    manifest_json: manifest.to_json(),
    bm25_files,
  })
}

///|
/// Serialize chunks to the public `chunks.jsonl` text and collect the
/// first-seen language list (shared by step and materialized export paths so
/// both produce byte-identical output).
fn serialize_export_chunks(
  chunks : Array[@retrieval.Chunk],
) -> (String, Array[String]) {
  let jsonl = StringBuilder()
  let languages : Array[String] = []
  for chunk in chunks {
    write_chunk_json_line(jsonl, chunk)
    jsonl.write_char('\n')
    let language = chunk.language()
    let mut seen = false
    for existing in languages {
      if existing == language {
        seen = true
      }
    }
    if !seen {
      languages.push(language)
    }
  }
  (jsonl.to_string(), languages)
}

///|
/// Serialize the deterministic BM25 store files with their index-relative
/// paths (`bm25/<name>`), in the same order as the existing step path.
fn serialize_export_bm25(
  bm25_index : @retrieval.Bm25Index,
) -> Array[(String, String)] {
  let bm25_files : Array[(String, String)] = []
  for pair in @retrieval.serialize_bm25_index(bm25_index) {
    let (name, content) = pair
    bm25_files.push(("bm25/" + name, content))
  }
  bm25_files
}

///|
fn export_bm25_file_names(
  bm25_files : Array[(String, String)],
) -> Array[String] {
  let names : Array[String] = []
  for pair in bm25_files {
    names.push(pair.0)
  }
  names
}

///|
/// Serialize the four index files directly from a bounded prebuilt
/// materialization (no snapshot prepare, no file reads, no re-chunking).
fn export_index_blobs_from_materialization(
  options : IndexOptions,
  mat : @usecases.IndexMaterialization,
  cancel : @spi.FakeCancellationToken,
) -> Result[IndexExport, SessionError] {
  if cancel.is_cancelled() {
    return Err(UseCase(@usecases.UseCaseError::Cancelled))
  }
  let chunks = mat.chunks
  let (chunks_jsonl, languages) = serialize_export_chunks(chunks)
  let partial = mat.skipped_files > 0
  let bm25_files = serialize_export_bm25(mat.bm25)
  let bm25_file_names = export_bm25_file_names(bm25_files)
  let repo_url = export_repo_url(options.source)
  let manifest = match
    @reporting.IndexManifest::make(
      @reporting.INDEX_SCHEMA_VERSION,
      repo_url,
      mat.commit,
      "1970-01-01T00:00:00Z",
      mat.files_eligible,
      chunks.length(),
      languages,
      @reporting.IndexMode::Bm25,
      None,
      !partial,
    ) {
    Ok(m) => m
    Err(e) => return Err(UseCase(@usecases.from_reporting(e)))
  }
  let bm25_info = match
    @reporting.Bm25IndexInfo::make(
      @retrieval.BM25_STORE_FORMAT_VERSION,
      chunks.length(),
      bm25_file_names,
      true,
    ) {
    Ok(info) => info
    Err(e) => return Err(UseCase(@usecases.from_reporting(e)))
  }
  let manifest = match mat.commit_reason {
    Some(reason) => manifest.with_commit_reason(reason)
    None => manifest
  }
  let manifest = manifest.with_bm25_index(bm25_info)
  let manifest = match
    manifest.with_skipped_summary(mat.skipped_files, mat.skipped_reasons) {
    Ok(value) => value
    Err(e) => return Err(UseCase(@usecases.from_reporting(e)))
  }
  Ok(IndexExport::{
    run_id: options.run_id,
    chunk_count: chunks.length(),
    files_indexed: mat.files_indexed,
    files_eligible: mat.files_eligible,
    partial,
    skipped_files: mat.skipped_files,
    skipped_reasons: mat.skipped_reasons,
    chunks_jsonl,
    manifest_json: manifest.to_json(),
    bm25_files,
  })
}

///|
/// Record one skipped eligible file's stable reason category in the
/// deterministic skip breakdown (ADR-019 C0).
fn record_export_skip(skips : Array[(String, Int32)], reason : String) -> Unit {
  let mut i = 0
  while i < skips.length() {
    if skips[i].0 == reason {
      skips[i] = (skips[i].0, skips[i].1 + 1)
      return
    }
    i = i + 1
  }
  skips.push((reason, 1))
}

///|
/// Credential-free repository locator for the index manifest: a remote URL is
/// passed through the platform git redaction, a local directory becomes
/// `local:<path>` (never a fabricated commit).
fn export_repo_url(source : @spi.Source) -> String {
  match source.url() {
    Some(url) => @git.redact_userinfo(url)
    None => {
      let local_root = match source.local_path() {
        Some(path) => path
        None => "."
      }
      "local:" + local_root
    }
  }
}

///|
/// Append one `chunks.jsonl` line: every product-spec §8.4 field in a stable
/// field order, without the trailing LF (the caller adds it).
fn write_chunk_json_line(buf : StringBuilder, chunk : @retrieval.Chunk) -> Unit {
  buf.write_string("{\"schema_version\":")
  buf.write_string(chunk.schema_version().to_string())
  buf.write_string(",\"id\":")
  write_export_json_string(buf, chunk.id())
  buf.write_string(",\"path\":")
  write_export_json_string(buf, chunk.path())
  buf.write_string(",\"start_line\":")
  buf.write_string(chunk.start_line().to_string())
  buf.write_string(",\"end_line\":")
  buf.write_string(chunk.end_line().to_string())
  buf.write_string(",\"language\":")
  write_export_json_string(buf, chunk.language())
  buf.write_string(",\"kind\":")
  write_export_json_string(buf, chunk.kind().schema_string())
  buf.write_string(",\"heading_path\":[")
  let mut first = true
  for heading_part in chunk.heading_path() {
    if !first {
      buf.write_char(',')
    }
    first = false
    write_export_json_string(buf, heading_part)
  }
  buf.write_string("]")
  buf.write_string(",\"content_hash\":")
  write_export_json_string(buf, chunk.content_hash())
  buf.write_string(",\"text\":")
  write_export_json_string(buf, chunk.text())
  buf.write_char('}')
}

// ---------------------------------------------------------------------------
// Snapshot building (mirrors the frozen use-case pipeline; read-only)
// ---------------------------------------------------------------------------

///|
/// Collect the streamed manifest metadata into inventory raw entries.
fn[G : @spi.GitAccess] collect_export_files(
  git : G,
  handle : @spi.SnapshotHandle,
  cancel : @spi.FakeCancellationToken,
) -> Result[Array[@inventory.RawFileEntry], SessionError] {
  let stream = match git.manifest(handle) {
    Ok(s) => s
    Err(e) => return Err(UseCase(@usecases.from_spi(e)))
  }
  let out : Array[@inventory.RawFileEntry] = []
  let mut more = true
  while more {
    if cancel.is_cancelled() {
      return Err(UseCase(@usecases.UseCaseError::Cancelled))
    }
    let batch = match stream.next_batch(256) {
      Ok(b) => b
      Err(e) => return Err(UseCase(@usecases.from_spi(e)))
    }
    if batch.length() == 0 {
      more = false
    } else {
      for meta in batch {
        out.push(export_raw_entry(meta.entry()))
      }
    }
  }
  Ok(out)
}

///|
/// Map a `FileEntry` to an inventory `RawFileEntry`.
fn export_raw_entry(entry : @model.FileEntry) -> @inventory.RawFileEntry {
  let sensitive = match entry.sensitivity() {
    @model.Sensitivity::Sensitive => true
    _ => false
  }
  @inventory.RawFileEntry::make(
    entry.path().to_string(),
    entry.size(),
    entry.language(),
    entry.kind(),
    entry.content_hash(),
    false,
    sensitive,
  )
}

///|
/// Build the canonical snapshot through the exact shared use-case helper
/// (ADR-019 G-HANDOFF): the user inventory policy (limits + include/exclude
/// narrowing) is translated exactly like generate/update/rebuild_index, so
/// `export_index` and generate produce identical snapshots, chunks and
/// manifests for the same source/policy.
fn build_export_snapshot(
  handle : @spi.SnapshotHandle,
  source : @spi.Source,
  inventory_policy : @spi.InventoryPolicy,
  raw : Array[@inventory.RawFileEntry],
  resolved_commit : String?,
) -> Result[@model.Snapshot, SessionError] {
  match
    @usecases.build_canonical_snapshot_with_commit(
      handle, source, inventory_policy, raw, resolved_commit,
    ) {
    Ok(snapshot) => Ok(snapshot)
    Err(e) => Err(UseCase(e))
  }
}
