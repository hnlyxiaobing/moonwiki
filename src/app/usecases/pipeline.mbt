// Shared internal pipeline primitives reused by generate / update.
//
// These are package-private (`fn`, not `pub`) so the public surface stays
// limited to the seven use-case functions. They encapsulate the two things
// the use-case layer owns that core cannot:
//   1. driving the injected SPI (git / model / progress) across the run-level
//      cancellation token;
//   2. budget discipline around every model attempt (reserve before, settle
//      or cancel after — architecture §8.1).

// ---------------------------------------------------------------------------
// Cancellation + progress
// ---------------------------------------------------------------------------

///|
/// Check the run-level token; short-circuit to `Cancelled` if it fired.
fn[C : @spi.CancellationToken] check_cancel(
  cancel : C,
) -> Result[Unit, UseCaseError] {
  if cancel.is_cancelled() {
    Err(Cancelled)
  } else {
    Ok(())
  }
}

///|
/// Emit a progress event if it could be constructed, degrading all errors to
/// silent no-ops (a progress failure must never abort the pipeline — §6.1).
fn[P : @spi.ProgressSink] emit_progress(
  sink : P,
  event : Result[@spi.RunEvent, UseCaseError],
) -> Unit {
  match event {
    Ok(e) => {
      let _ = sink.emit(e)
    }
    Err(_) => ()
  }
}

// ---------------------------------------------------------------------------
// UTF-8 decoding (shared by graph manifest reads + retrieval chunk reads)
// ---------------------------------------------------------------------------

///|
/// Decode a byte view as UTF-8 text, lossy on invalid bytes. Lossy decoding
/// is intentional: one malformed source file must never abort the whole run;
/// retrieval chunking and graph parsing degrade gracefully on replacement
/// characters instead of failing the pipeline.
fn decode_text(view : ArrayView[Byte]) -> String {
  // ReadOutput::content yields a generic ArrayView[Byte]; the utf8 decoder
  // operates on the builtin BytesView, so lift the view through Bytes (Bytes
  // coerces to BytesView). from_array is zero-copy when the view is uniquely
  // owned and covers the whole buffer.
  @encoding/utf8.decode_lossy(Bytes::from_array(view))
}

// ---------------------------------------------------------------------------
// Snapshot: git.prepare -> manifest stream -> inventory.build_manifest
// ---------------------------------------------------------------------------

///|
/// Drive `git.manifest` and collect the streamed metadata into raw file
/// entries for `inventory.build_manifest`.
fn[G : @spi.GitAccess, C : @spi.CancellationToken] collect_raw_files(
  git : G,
  handle : @spi.SnapshotHandle,
  cancel : C,
) -> Result[Array[@inventory.RawFileEntry], UseCaseError] {
  match check_cancel(cancel) {
    Err(e) => return Err(e)
    _ => ()
  }
  let stream = match git.manifest(handle) {
    Ok(s) => s
    Err(e) => return Err(from_spi(e))
  }
  let out : Array[@inventory.RawFileEntry] = []
  let mut more = true
  while more {
    match check_cancel(cancel) {
      Err(e) => return Err(e)
      _ => ()
    }
    let batch = match stream.next_batch(256) {
      Ok(b) => b
      Err(e) => return Err(from_spi(e))
    }
    if batch.length() == 0 {
      more = false
    } else {
      for meta in batch {
        out.push(raw_from_entry(meta.entry()))
      }
    }
  }
  Ok(out)
}

///|
/// Convert a model FileEntry into an inventory RawFileEntry. Sensitivity is
/// the only field not 1:1 (FileEntry::sensitivity is an enum, RawFileEntry
/// wants a bool).
fn raw_from_entry(e : @model.FileEntry) -> @inventory.RawFileEntry {
  let sensitive = match e.sensitivity() {
    @model.Sensitivity::Sensitive => true
    _ => false
  }
  @inventory.RawFileEntry::make(
    e.path().to_string(),
    e.size(),
    e.language(),
    e.kind(),
    e.content_hash(),
    false,
    sensitive,
  )
}

///|
/// Build the canonical `@model.Snapshot` via `inventory.build_manifest` from
/// the upstream-provided `SnapshotHandle` + raw files. This is the authority
/// used by every downstream stage (graph / plan / retrieval / change), per
/// architecture §6.1 — the git snapshot is opaque input, not the truth.
///
/// The caller-supplied SPI policy (limits + include/exclude narrowing, already
/// trust-domain checked at the assembly boundary) is translated into the core
/// inventory policy; the safe defaults supply the per-file cap, skip
/// categories and sensitive-path rules. Before this translation existed the
/// user policy was silently replaced by the defaults, so repository limits and
/// include/exclude never reached the inventory stage.
fn build_canonical_snapshot(
  handle : @spi.SnapshotHandle,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  raw : Array[@inventory.RawFileEntry],
) -> Result[@model.Snapshot, UseCaseError] {
  let source_kind = if source.is_local() {
    @model.SourceKind::LocalDirectory
  } else {
    @model.SourceKind::Git
  }
  let defaults = @inventory.InventoryPolicy::default_safe()
  let includes : Array[String] = []
  for pattern in policy.includes() {
    includes.push(pattern)
  }
  let excludes : Array[String] = []
  for pattern in policy.exclude() {
    excludes.push(pattern)
  }
  let sensitive : Array[String] = []
  for pattern in defaults.sensitive_paths() {
    sensitive.push(pattern)
  }
  let core_policy = match
    @inventory.InventoryPolicy::make(
      policy.max_bytes(),
      policy.max_files(),
      defaults.max_file_bytes(),
      includes,
      excludes,
      defaults.skip(),
      sensitive,
    ) {
    Ok(p) => p
    Err(e) => return Err(from_inventory(e))
  }
  // M1: manifest_hash is a deterministic identity placeholder; a real
  // content hash is wired when the persistent manifest layer lands. It must
  // be non-empty (model.Snapshot invariant) and stable across reruns.
  let manifest_hash = "m-" + handle.snapshot_id()
  let input = @inventory.InventoryInput::make(
    handle.snapshot_id(),
    source.commit(),
    source_kind,
    source.subdir(),
    policy.policy_hash(),
    manifest_hash,
    raw,
  )
  match @inventory.build_manifest(core_policy, input) {
    Ok(r) => Ok(r.snapshot())
    Err(e) => Err(from_inventory(e))
  }
}

// ---------------------------------------------------------------------------
// Graph: read manifest texts -> graph.analyze
// ---------------------------------------------------------------------------

///|
/// Read every recognized manifest file in the snapshot and assemble
/// `ManifestText` values for `graph.analyze`. Read failures are skipped so
/// one bad manifest never blocks the graph (§6.1 degrade).
fn[G : @spi.GitAccess, C : @spi.CancellationToken] collect_manifest_texts(
  git : G,
  handle : @spi.SnapshotHandle,
  snapshot : @model.Snapshot,
  cancel : C,
) -> Result[Array[@graph.ManifestText], UseCaseError] {
  let out : Array[@graph.ManifestText] = []
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    let path_str = entry.path().to_string()
    let kind = @graph.ManifestKind::from_file_name(path_str)
    match kind {
      None => continue
      Some(_) => ()
    }
    match check_cancel(cancel) {
      Err(e) => return Err(e)
      _ => ()
    }
    match git.read(handle, entry.path().to_string(), 262144) {
      Err(_) => continue
      Ok(view) => {
        let text = decode_text(view.content())
        out.push(@graph.ManifestText::make(entry.path(), text))
      }
    }
  }
  Ok(out)
}

///|
/// Run `graph.analyze` and map its error.
fn build_graph(
  snapshot : @model.Snapshot,
  manifests : Array[@graph.ManifestText],
) -> Result[@graph.PackageGraph, UseCaseError] {
  // GraphInput::make validates the snapshot/manifest pairing (returns Result);
  // graph.analyze is total once given a valid input (returns PackageGraph).
  match @graph.GraphInput::make(snapshot, manifests) {
    Err(e) => Err(from_graph(e))
    Ok(input) => Ok(@graph.analyze(input))
  }
}

// ---------------------------------------------------------------------------
// Retrieval: chunk eligible files -> BM25 index (side product of generate)
// ---------------------------------------------------------------------------

///|
/// Chunk every eligible source file in the snapshot. Files that fail to read
/// are skipped (retrieval must not abort generation). Returns the chunks and
/// the built BM25 index.
fn[G : @spi.GitAccess, C : @spi.CancellationToken] build_chunks_and_index(
  git : G,
  handle : @spi.SnapshotHandle,
  snapshot : @model.Snapshot,
  cancel : C,
) -> Result[(Array[@retrieval.Chunk], @retrieval.Bm25Index), UseCaseError] {
  let chunks : Array[@retrieval.Chunk] = []
  let policy = @retrieval.ChunkPolicy::default()
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    match check_cancel(cancel) {
      Err(e) => return Err(e)
      _ => ()
    }
    match git.read(handle, entry.path().to_string(), 1048576) {
      Err(_) => continue
      Ok(view) => {
        let text = decode_text(view.content())
        // ChunkInput::takes a RepoPath (first arg) and returns Result because it
        // validates the line range / text invariants; chunk_file is total on a
        // valid input.
        match
          @retrieval.ChunkInput::make(
            entry.path(),
            entry.language(),
            entry.kind(),
            entry.content_hash(),
            text,
          ) {
          Err(_) => continue
          Ok(input) =>
            match @retrieval.chunk_file(input, policy) {
              Ok(more) =>
                for c in more {
                  chunks.push(c)
                }
              Err(_) => continue
            }
        }
      }
    }
  }
  let index = @retrieval.build_index(chunks, @retrieval.Bm25Params::default())
  Ok((chunks, index))
}

///|
/// Like `build_chunks_and_index` but also reports how many eligible files were
/// skipped (read failure / chunk failure), so callers can surface a partial
/// index (architecture §6.3: a partial index must show partial status).
fn[G : @spi.GitAccess, C : @spi.CancellationToken] build_chunks_and_index_tracked(
  git : G,
  handle : @spi.SnapshotHandle,
  snapshot : @model.Snapshot,
  cancel : C,
) -> Result[
  (Array[@retrieval.Chunk], @retrieval.Bm25Index, Int32),
  UseCaseError,
] {
  let chunks : Array[@retrieval.Chunk] = []
  let policy = @retrieval.ChunkPolicy::default()
  let mut skipped : Int32 = 0
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    match check_cancel(cancel) {
      Err(e) => return Err(e)
      _ => ()
    }
    match git.read(handle, entry.path().to_string(), 1048576) {
      Err(_) => {
        skipped = skipped + 1
        continue
      }
      Ok(view) => {
        let text = decode_text(view.content())
        match
          @retrieval.ChunkInput::make(
            entry.path(),
            entry.language(),
            entry.kind(),
            entry.content_hash(),
            text,
          ) {
          Err(_) => {
            skipped = skipped + 1
            continue
          }
          Ok(input) =>
            match @retrieval.chunk_file(input, policy) {
              Ok(more) =>
                for c in more {
                  chunks.push(c)
                }
              Err(_) => {
                skipped = skipped + 1
                continue
              }
            }
        }
      }
    }
  }
  let index = @retrieval.build_index(chunks, @retrieval.Bm25Params::default())
  Ok((chunks, index, skipped))
}

// ---------------------------------------------------------------------------
// Model attempt with budget discipline (the critical §8.1 boundary)
// ---------------------------------------------------------------------------

///|
/// A single model attempt: reserve worst-case tokens/cost on the ledger,
/// invoke the provider, then settle with actuals. On provider error or
/// cancellation the reserve is cancelled so the ledger never leaks.
///
/// Returns the model response on success. Retry orchestration lives in
/// `retry.mbt` (`model_attempt_with_retry`), which calls this function once per
/// attempt with a unique reserve id: every attempt is a fresh
/// reserve/settle cycle and is charged to the same repository budget (§8.1).
///
/// Embedding/SPEC-6 note: M2 ships BM25 only. This layer adds no embedding call
/// path (the `E` type parameter on `Services` stays unconstrained and
/// `rebuild_index` never calls a model). Any future embedding attempt wired by
/// v0.2 must follow the same reserve -> settle/cancel rule, and an embedding
/// failure must degrade to `index_mode=bm25` with a non-zero warning - the
/// hybrid mode must never be claimed without vectors.
fn[M : @spi.ModelProvider, C : @spi.CancellationToken] model_attempt(
  model : M,
  request : @spi.ModelRequest,
  ledger : @runner.BudgetLedger,
  reserve_id : String,
  worst_tokens : Int64,
  worst_cost : Int64,
  price_per_1k : Double,
  cancel : C,
) -> Result[@spi.ModelResponse, UseCaseError] {
  match check_cancel(cancel) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match ledger.reserve(reserve_id, worst_tokens, worst_cost) {
    Err(e) => return Err(from_runner(e))
    Ok(_) => ()
  }
  match model.complete(request, cancel) {
    Err(e) => {
      // Release the unused reservation before surfacing the error.
      let _ = ledger.cancel(reserve_id)
      Err(from_spi(e))
    }
    Ok(resp) => {
      let usage = resp.usage()
      // spi Usage carries token counts but not a billed cost; actual cost is
      // estimated from settled tokens so the ledger's cost accounting stays
      // meaningful (0 at price 0, deterministic in L0). settle failure must
      // not lose the response: commit_state still guards a non-idle ledger.
      let tokens = usage.total_tokens().to_int64()
      let cost = @plan.estimate_cost_cents(tokens, price_per_1k)
      let _ = ledger.settle(reserve_id, tokens, cost)
      Ok(resp)
    }
  }
}

// ---------------------------------------------------------------------------
// Path containment (shared by page-scoped evidence and page dependencies)
// ---------------------------------------------------------------------------

///|
/// Whether a repository-relative path belongs to one package root.
///
/// The repository root (`""`) contains every file; otherwise a path belongs to
/// the root when it is the root itself or sits below `root + "/"`. This is the
/// same containment rule core:plan uses for token estimates and core:change uses
/// for package mapping, so the page-scoped evidence, the recorded page
/// dependencies and the plan estimates all agree.
fn path_under_root(path : String, root : String) -> Bool {
  root.length() == 0 || path == root || path.has_prefix(root + "/")
}
