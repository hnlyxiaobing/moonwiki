///|
pub(all) struct IndexExport {
  run_id : String
  chunk_count : Int32
  files_indexed : Int32
  files_eligible : Int32
  partial : Bool
  skipped_files : Int32
  skipped_reasons : Array[(String, Int32)]
  chunks_jsonl : String
  manifest_json : String
  bm25_files : Array[(String, String)]
}

///|
const EXPORT_HEX : String = "0123456789abcdef"

///|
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
fn write_export_json_string(buf : StringBuilder, s : String) -> Unit {
  buf.write_char('"')
  export_json_escape(buf, s)
  buf.write_char('"')
}

///|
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
const INDEX_EXPORT_PROGRESS_EVERY : Int32 = 50

///|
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

///|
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
