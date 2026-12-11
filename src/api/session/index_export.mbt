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
  /// `chunks.jsonl` contents (one JSON object per line, LF terminated).
  chunks_jsonl : String
  /// `manifest.json` contents (single deterministic JSON object).
  manifest_json : String
}

// ---------------------------------------------------------------------------
// Small deterministic JSON helpers
// ---------------------------------------------------------------------------

///|
/// Escape a string for embedding inside a JSON string literal.
fn export_json_escape(s : String) -> String {
  let mut out = ""
  for c in s {
    let code = c.to_int()
    if c == '"' {
      out = out + "\\\""
    } else if c == '\\' {
      out = out + "\\\\"
    } else if code < 32 {
      out = out + "\\u00"
      let hex = "0123456789abcdef"
      out = out + hex[code / 16:code / 16 + 1].to_owned()
      out = out + hex[code % 16:code % 16 + 1].to_owned()
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
/// Encode a string as a JSON string literal.
fn export_json_string(s : String) -> String {
  "\"" + export_json_escape(s) + "\""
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
  emit_index_progress(rc.progress, "index.export.start", options.run_id, 0)
  let result = export_index_blobs(self.git, options, run_token)
  reg.dispose()
  match result {
    Ok(exported) => {
      emit_index_progress(rc.progress, "index.export.done", options.run_id, 1)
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
/// Prepare -> manifest -> inventory snapshot -> chunk -> serialize.
fn[G : @spi.GitAccess] export_index_blobs(
  git : G,
  options : IndexOptions,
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
      options.inventory_policy.policy_hash(),
      raw,
    ) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let chunks : Array[@retrieval.Chunk] = []
  let mut skipped : Int32 = 0
  let mut eligible : Int32 = 0
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    eligible = eligible + 1
    if cancel.is_cancelled() {
      return Err(UseCase(@usecases.UseCaseError::Cancelled))
    }
    match git.read(handle, entry.path().to_string(), 1048576) {
      Err(_) => skipped = skipped + 1
      Ok(view) => {
        let text = @encoding/utf8.decode_lossy(
          Bytes::from_array(view.content()),
        )
        match
          @retrieval.ChunkInput::make(
            entry.path(),
            entry.language(),
            entry.kind(),
            entry.content_hash(),
            text,
          ) {
          Err(_) => skipped = skipped + 1
          Ok(input) =>
            match
              @retrieval.chunk_file(input, @retrieval.ChunkPolicy::default()) {
              Ok(more) =>
                for chunk in more {
                  chunks.push(chunk)
                }
              Err(_) => skipped = skipped + 1
            }
        }
      }
    }
  }
  let mut chunks_jsonl = ""
  let languages : Array[String] = []
  for chunk in chunks {
    chunks_jsonl = chunks_jsonl + chunk_json_line(chunk) + "\n"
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
  let partial = skipped > 0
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
  Ok(IndexExport::{
    run_id: options.run_id,
    chunk_count: chunks.length(),
    files_indexed: eligible - skipped,
    files_eligible: eligible,
    partial,
    chunks_jsonl,
    manifest_json: manifest.to_json(),
  })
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
/// Serialize one `chunks.jsonl` line: every product-spec §8.4 field with a
/// stable field order.
fn chunk_json_line(chunk : @retrieval.Chunk) -> String {
  let mut heading = "["
  let mut first = true
  for heading_part in chunk.heading_path() {
    if !first {
      heading = heading + ","
    }
    first = false
    heading = heading + export_json_string(heading_part)
  }
  heading = heading + "]"
  "{\"schema_version\":" +
  chunk.schema_version().to_string() +
  ",\"id\":" +
  export_json_string(chunk.id()) +
  ",\"path\":" +
  export_json_string(chunk.path()) +
  ",\"start_line\":" +
  chunk.start_line().to_string() +
  ",\"end_line\":" +
  chunk.end_line().to_string() +
  ",\"language\":" +
  export_json_string(chunk.language()) +
  ",\"kind\":" +
  export_json_string(chunk.kind().schema_string()) +
  ",\"heading_path\":" +
  heading +
  ",\"content_hash\":" +
  export_json_string(chunk.content_hash()) +
  ",\"text\":" +
  export_json_string(chunk.text()) +
  "}"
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
/// Build the canonical snapshot (the same inventory policy + placeholder
/// manifest hash the frozen use case uses), so chunk identity matches the
/// `IndexReport` counts exactly.
fn build_export_snapshot(
  handle : @spi.SnapshotHandle,
  source : @spi.Source,
  policy_hash : String,
  raw : Array[@inventory.RawFileEntry],
) -> Result[@model.Snapshot, SessionError] {
  let source_kind = if source.is_local() {
    @model.SourceKind::LocalDirectory
  } else {
    @model.SourceKind::Git
  }
  let policy = @inventory.InventoryPolicy::default_safe()
  let manifest_hash = "m-" + handle.snapshot_id()
  let input = @inventory.InventoryInput::make(
    handle.snapshot_id(),
    source.commit(),
    source_kind,
    source.subdir(),
    policy_hash,
    manifest_hash,
    raw,
  )
  match @inventory.build_manifest(policy, input) {
    Ok(result) => Ok(result.snapshot())
    Err(e) => Err(UseCase(@usecases.from_inventory(e)))
  }
}
