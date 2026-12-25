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

///|
/// Report one deterministic profiling stage mark to the optional injected hook
/// (ADR-033 Phase 0). No-op when no hook is installed; never reads a clock.
fn[G, M, E, P] profile_mark(
  services : Services[G, M, E, P],
  name : String,
) -> Unit {
  match services.profile_hook {
    Some(hook) => hook(name)
    None => ()
  }
}

// ---------------------------------------------------------------------------
// Sensitive-scan aggregation (product-spec §10.3, G-REPORT ruling)
// ---------------------------------------------------------------------------

///|
/// Package-private aggregate of one sensitive-scan pass: the total finding
/// count plus per-kind counts (kind labels are the canonical
/// `SensitiveKind::label()` strings). The pre-send scan behaviour is
/// unchanged; only the record granularity moved from per-finding warning
/// lines to this aggregate (the report stores counts, never evidence ids /
/// paths / offsets).
priv struct SensitiveFileStat {
  path_label : String
  count : Int32
  severity : String
  kinds : Array[(String, Int32)]
}

///|
priv struct SensitiveScanStats {
  total : Int32
  by_kind : Array[(String, Int32)]
  /// Per-file aggregated, log-safe warning lines (L0-8).
  warnings : Array[String]
  files : Array[SensitiveFileStat]
}

///|
/// Merge per-kind count pairs into a deterministic buffer (first-seen order;
/// the reporting constructor sorts canonically).
fn merge_kind_counts(
  target : Array[(String, Int32)],
  incoming : Array[(String, Int32)],
) -> Array[(String, Int32)] {
  let merged : Array[(String, Int32)] = []
  for pair in target {
    merged.push(pair)
  }
  for pair in incoming {
    let mut found = false
    let mut i = 0
    while i < merged.length() {
      if merged[i].0 == pair.0 {
        merged[i] = (pair.0, merged[i].1 + pair.1)
        found = true
        break
      }
      i = i + 1
    }
    if !found {
      merged.push(pair)
    }
  }
  merged
}

///|
/// Aggregate findings into per-kind counts. Labels keep first-seen order;
/// `core:reporting.SensitiveScanSummary::make` re-sorts them canonically.
fn sensitive_stats_of(
  findings : Array[@context.SensitiveFinding],
) -> SensitiveScanStats {
  let mut total : Int32 = 0
  let labels : Array[String] = []
  let counts : Array[Int32] = []
  for finding in findings {
    total = total + 1
    let label = finding.kind().label()
    let mut found = false
    let mut i = 0
    for existing in labels {
      if existing == label {
        counts[i] = counts[i] + 1
        found = true
        break
      }
      i = i + 1
    }
    if !found {
      labels.push(label)
      counts.push(1)
    }
  }
  let by_kind : Array[(String, Int32)] = []
  for i in 0..<labels.length() {
    by_kind.push((labels[i], counts[i]))
  }
  let warnings : Array[String] = []
  let files : Array[SensitiveFileStat] = []
  for summary in @context.aggregate_sensitive_findings(findings) {
    warnings.push(summary.warning_line())
    let severity = if summary.severity() == @context.SensitiveSeverity::Warning {
      "warn"
    } else {
      "info"
    }
    files.push(SensitiveFileStat::{
      path_label: summary.path_label(),
      count: summary.count(),
      severity,
      kinds: summary.kinds(),
    })
  }
  SensitiveScanStats::{ total, by_kind, warnings, files, }
}

///|
/// Merge `other` into `self` (used to accumulate per-page scan aggregates on
/// the incremental path).
fn sensitive_stats_merge(
  self : SensitiveScanStats,
  other : SensitiveScanStats,
) -> SensitiveScanStats {
  let total = self.total + other.total
  let by_kind : Array[(String, Int32)] = []
  for pair in self.by_kind {
    by_kind.push(pair)
  }
  for pair in other.by_kind {
    let mut found = false
    let mut i = 0
    for existing in by_kind {
      if existing.0 == pair.0 {
        by_kind[i] = (existing.0, existing.1 + pair.1)
        found = true
        break
      }
      i = i + 1
    }
    if !found {
      by_kind.push(pair)
    }
  }
  let warnings : Array[String] = []
  for line in self.warnings {
    warnings.push(line)
  }
  for line in other.warnings {
    let mut found = false
    for existing in warnings {
      if existing == line {
        found = true
        break
      }
    }
    if !found {
      warnings.push(line)
    }
  }
  let files : Array[SensitiveFileStat] = []
  for entry in self.files {
    files.push(SensitiveFileStat::{
      path_label: entry.path_label,
      count: entry.count,
      severity: entry.severity,
      kinds: entry.kinds.copy(),
    })
  }
  for entry in other.files {
    let mut merged = false
    let mut i = 0
    while i < files.length() {
      if files[i].path_label == entry.path_label {
        files[i] = SensitiveFileStat::{
          path_label: entry.path_label,
          count: files[i].count + entry.count,
          severity: if files[i].severity == "warn" || entry.severity == "warn" {
            "warn"
          } else {
            "info"
          },
          kinds: merge_kind_counts(files[i].kinds, entry.kinds),
        }
        merged = true
        break
      }
      i = i + 1
    }
    if !merged {
      files.push(entry)
    }
  }
  SensitiveScanStats::{ total, by_kind, warnings, files, }
}

///|
/// Convert the aggregate into the reporting value (deterministic: the
/// constructor sorts by label). The input is always consistent with itself,
/// so an error here is a programming bug surfaced as an internal error.
fn sensitive_summary_of(
  stats : SensitiveScanStats,
) -> Result[@reporting.SensitiveScanSummary, UseCaseError] {
  match @reporting.SensitiveScanSummary::make(stats.total, stats.by_kind) {
    Ok(base) => {
      let files : Array[@reporting.SensitiveFileAggregate] = []
      for entry in stats.files {
        match
          @reporting.SensitiveFileAggregate::make(
            entry.path_label,
            entry.count,
            entry.severity,
            entry.kinds,
          ) {
          Ok(value) => files.push(value)
          Err(e) => return Err(from_reporting(e))
        }
      }
      match base.with_files(files) {
        Ok(value) => Ok(value)
        Err(e) => Err(from_reporting(e))
      }
    }
    Err(e) => Err(from_reporting(e))
  }
}

///|
/// Emit the sensitive-scan aggregate as numeric metric events (JSON machine
/// channel / verbose summary only; no finding detail is ever carried). The
/// event kind follows the emitting use case (`generate.metric` /
/// `update.metric`) so JSON consumers group metrics per command.
fn[P : @spi.ProgressSink] emit_sensitive_metrics(
  sink : P,
  kind : String,
  run_id : String,
  seq : Array[Int32],
  stats : SensitiveScanStats,
) -> Unit {
  emit_progress(
    sink,
    metric_event(
      kind,
      run_id,
      seq[0],
      "sensitive_findings_total",
      stats.total.to_int64().to_double(),
    ),
  )
  seq[0] = seq[0] + 1
  for pair in stats.by_kind {
    emit_progress(
      sink,
      metric_event(
        kind,
        run_id,
        seq[0],
        "sensitive_findings_" + pair.0,
        pair.1.to_int64().to_double(),
      ),
    )
    seq[0] = seq[0] + 1
  }
}

// ---------------------------------------------------------------------------
// Progress event constructors (§6.2 event vocabulary)
// ---------------------------------------------------------------------------

///|
/// Construct a stage-boundary progress event (`Stage` payload). `Ok` on
/// success; callers wrap it with `emit_progress` so a construction failure
/// degrades to a silent no-op like every other progress event.
fn stage_event(
  kind : String,
  run_id : String,
  seq : Int32,
  phase : String,
) -> Result[@spi.RunEvent, UseCaseError] {
  match
    @spi.RunEvent::make(
      kind,
      run_id,
      seq,
      @spi.RunEventPayload::Stage(phase),
      None,
    ) {
    Ok(e) => Ok(e)
    Err(e) => Err(from_spi(e))
  }
}

///|
/// Construct a numeric metric progress event (`Metric` payload). Metrics
/// carry counts only (files/chunks/pages/findings) — never finding detail or
/// model output.
fn metric_event(
  kind : String,
  run_id : String,
  seq : Int32,
  name : String,
  value : Double,
) -> Result[@spi.RunEvent, UseCaseError] {
  match
    @spi.RunEvent::make(
      kind,
      run_id,
      seq,
      @spi.RunEventPayload::Metric(name, value),
      None,
    ) {
    Ok(e) => Ok(e)
    Err(e) => Err(from_spi(e))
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
pub fn build_canonical_snapshot(
  handle : @spi.SnapshotHandle,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  raw : Array[@inventory.RawFileEntry],
) -> Result[@model.Snapshot, UseCaseError] {
  build_canonical_snapshot_with_commit(handle, source, policy, raw, None)
}

///|
/// Build the canonical snapshot with an optional resolved commit from the
/// concrete git adapter (ADR-031).
///
/// The frozen `api:spi@v2` `GitAccess` trait only exposes an opaque
/// `SnapshotHandle`; without this resolved commit a local Git repository path
/// is indistinguishable from a non-Git local directory and is recorded as
/// `local-directory-no-commit`. When `resolved_commit` is present the snapshot
/// is `SourceKind::Git` with that commit; otherwise the source-based fallback
/// keeps the existing behavior (non-git local paths stay `LocalDirectory`,
/// remote/fake sources use `Source.commit()`).
pub fn build_canonical_snapshot_with_commit(
  handle : @spi.SnapshotHandle,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  raw : Array[@inventory.RawFileEntry],
  resolved_commit : String?,
) -> Result[@model.Snapshot, UseCaseError] {
  let resolved = match resolved_commit {
    Some(commit) => if commit.length() > 0 { Some(commit) } else { None }
    None => None
  }
  let (source_kind, commit) = match resolved {
    Some(value) => (@model.SourceKind::Git, Some(value))
    None =>
      if source.is_local() {
        (@model.SourceKind::LocalDirectory, None)
      } else {
        (@model.SourceKind::Git, source.commit())
      }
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
    commit,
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

///|
/// Canonical snapshot helper for use cases that hold a `Services` bundle:
/// consult the optional resolved-commit hook (ADR-031) before falling back.
fn[G, M, E, P] canonical_snapshot_for_services(
  services : Services[G, M, E, P],
  handle : @spi.SnapshotHandle,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  raw : Array[@inventory.RawFileEntry],
) -> Result[@model.Snapshot, UseCaseError] {
  let resolved = (services.snapshot_commit_resolver)(handle)
  build_canonical_snapshot_with_commit(handle, source, policy, raw, resolved)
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
    let kind = @graph.ManifestKind::from_path(path_str)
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
// Retrieval: chunk eligible files; the in-memory BM25 index is built on demand
// ---------------------------------------------------------------------------

///|
/// Chunk every eligible source file in the snapshot. Files that fail to read
/// or chunk are counted as skipped and do not abort the run (retrieval must
/// not abort generation).
///
/// The in-memory BM25 index is deliberately *not* built here: it is a search
/// side product with no consumer on the generate / update / index-rebuild
/// paths (the persisted artifacts are `chunks.jsonl` + `manifest.json`, and
/// `search` rebuilds BM25 from chunks in memory). Those callers used to build
/// the index and drop it. `search` calls [`build_bm25_index`] explicitly.
fn[G : @spi.GitAccess, C : @spi.CancellationToken] read_chunks_tracked(
  git : G,
  handle : @spi.SnapshotHandle,
  snapshot : @model.Snapshot,
  cancel : C,
) -> Result[
  (Array[@retrieval.Chunk], Array[@reporting.CoverageSkip]),
  UseCaseError,
] {
  let chunks : Array[@retrieval.Chunk] = []
  let skipped : Array[@reporting.CoverageSkip] = []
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
      Err(_) =>
        match record_chunk_skip(skipped, entry.path(), "read-failed") {
          Err(e) => return Err(e)
          Ok(_) => continue
        }
      Ok(view) => {
        let text = decode_text(view.content())
        // ADR-019 C0: an eligible empty file cannot be chunked; record the
        // stable `empty-text` category explicitly instead of counting it as an
        // unbounded/unknown skip.
        if text.length() == 0 {
          match record_chunk_skip(skipped, entry.path(), "empty-text") {
            Err(e) => return Err(e)
            Ok(_) => continue
          }
        }
        // ADR-019 C0: normalise an empty/unknown language deterministically to
        // `text` (the index export uses the same helper, so index/generate/
        // search produce identical chunks for the same file).
        let language = @retrieval.normalize_chunk_language(entry.language())
        // ChunkInput::make takes a RepoPath (first arg) and returns Result
        // because it validates the line range / text invariants; chunk_file is
        // total on a valid input.
        match
          @retrieval.ChunkInput::make(
            entry.path(),
            language,
            entry.kind(),
            entry.content_hash(),
            text,
          ) {
          Err(_) =>
            match record_chunk_skip(skipped, entry.path(), "chunk-failed") {
              Err(e) => return Err(e)
              Ok(_) => continue
            }
          Ok(input) =>
            match @retrieval.chunk_file(input, policy) {
              Ok(more) =>
                for c in more {
                  chunks.push(c)
                }
              Err(_) =>
                match record_chunk_skip(skipped, entry.path(), "chunk-failed") {
                  Err(e) => return Err(e)
                  Ok(_) => continue
                }
            }
        }
      }
    }
  }
  Ok((chunks, skipped))
}

///|
/// Record one skipped eligible path with a stable reason.
fn record_chunk_skip(
  out : Array[@reporting.CoverageSkip],
  path : @model.RepoPath,
  reason : String,
) -> Result[Unit, UseCaseError] {
  match @reporting.CoverageSkip::make(path, reason) {
    Ok(record) => {
      out.push(record)
      Ok(())
    }
    Err(e) => Err(from_reporting(e))
  }
}

///|
/// Aggregate skipped eligible paths into deterministic `(reason, count)` pairs
/// sorted by reason (ADR-019 C0). Every skipped file is represented so no skip
/// category is hidden.
fn skipped_reason_counts(
  skipped : Array[@reporting.CoverageSkip],
) -> Array[(String, Int32)] {
  let reasons : Array[String] = []
  let counts : Array[Int32] = []
  for skip in skipped {
    let reason = skip.reason()
    let mut found = false
    let mut i = 0
    while i < reasons.length() {
      if reasons[i] == reason {
        counts[i] = counts[i] + 1
        found = true
        break
      }
      i = i + 1
    }
    if !found {
      reasons.push(reason)
      counts.push(1)
    }
  }
  let out : Array[(String, Int32)] = []
  for i in 0..<reasons.length() {
    out.push((reasons[i], counts[i]))
  }
  out.sort_by(fn(a, b) { a.0.lexical_compare(b.0) })
  out
}

///|
/// Build the in-memory BM25 index over already-materialized chunks.
///
/// Only `search` needs it; the index is deterministic (chunks are de-duplicated
/// by id and sorted) and never persisted.
fn build_bm25_index(chunks : Array[@retrieval.Chunk]) -> @retrieval.Bm25Index {
  @retrieval.build_index(chunks, @retrieval.Bm25Params::default())
}

///|
/// Extract symbols and reference edges from the already-materialized chunks
/// and from eligible empty source files whose language has a supported
/// extractor (ADR-057: empty text is a valid, trivially analyzed graph input),
/// then map the deterministic graph counts into the report summary (ADR-014).
fn symbol_summary_of(
  chunks : Array[@retrieval.Chunk],
  snapshot : @model.Snapshot,
  skipped : Array[@reporting.CoverageSkip],
) -> Result[(@reporting.SymbolSummary, Array[@model.RepoPath]), UseCaseError] {
  let empty_paths : Array[String] = []
  for skip in skipped {
    if skip.reason() == "empty-text" {
      empty_paths.push(skip.path().to_string())
    }
  }
  let extra_files : Array[@retrieval.SymbolFile] = []
  for entry in snapshot.entries() {
    if entry.eligible() &&
      empty_paths.contains(entry.path().to_string()) &&
      @retrieval.symbol_graph_language_supported(entry.language()) {
      extra_files.push(
        @retrieval.SymbolFile::make(
          entry.path().to_string(),
          entry.language(),
          "",
        ),
      )
    }
  }
  let graph = @retrieval.build_symbol_graph_from_chunks_with_extra_files(
    chunks, extra_files,
  )
  let graph_paths : Array[@model.RepoPath] = []
  for raw in graph.parsed_paths() {
    match @model.RepoPath::parse(raw) {
      Ok(path) => graph_paths.push(path)
      Err(e) => return Err(from_model(e))
    }
  }
  match
    @reporting.SymbolSummary::make(
      graph.files_parsed(),
      graph.symbol_count(),
      graph.reference_edge_count(),
      graph.unresolved_import_count(),
      graph.warnings(),
    ) {
    Ok(value) => Ok((value, graph_paths))
    Err(e) => Err(from_reporting(e))
  }
}

// ---------------------------------------------------------------------------
// Model attempt with budget discipline (the critical §8.1 boundary)
// ---------------------------------------------------------------------------

///|
/// Character count of all message contents in one constructed model request.
fn model_request_prompt_chars(request : @spi.ModelRequest) -> Int64 {
  let mut chars : Int64 = 0L
  for message in request.messages() {
    chars = chars + message.content().length().to_int64()
  }
  chars
}

///|
/// Request-level attempt token reserve: actual prompt estimate (chars/4 +
/// safety) + requested output-token ceiling. Separated from the planner's
/// package-byte proxy estimate so a large package no longer inflates every
/// attempt reservation (ADR-037).
fn model_request_reserve_tokens(request : @spi.ModelRequest) -> Int64 {
  let output_tokens = match request.max_output_tokens() {
    Some(value) => value.to_int64()
    None => 0L
  }
  @plan.estimate_attempt_reserve_tokens(
    model_request_prompt_chars(request),
    output_tokens,
  )
}

///|
/// Request-level attempt cost reserve derived from the same bounded token
/// estimate and the configured price per 1k tokens.
fn model_request_reserve_cost(tokens : Int64, price_per_1k : Double) -> Int64 {
  @plan.estimate_cost_cents(tokens, price_per_1k)
}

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
  reasoning_tracker? : ReasoningTracker,
) -> (Result[@spi.ModelResponse, UseCaseError], Int32?) {
  match check_cancel(cancel) {
    Err(e) => return (Err(e), None)
    Ok(_) => ()
  }
  match ledger.reserve(reserve_id, worst_tokens, worst_cost) {
    Err(e) => return (Err(from_runner(e)), None)
    Ok(_) => ()
  }
  match reasoning_tracker {
    Some(t) => t.clear_pending()
    None => ()
  }
  let outcome = model.complete(request, cancel)
  // Read the adapter callback slot immediately after synchronous complete
  // returns, before any other provider work or suspension.
  let reasoning = match reasoning_tracker {
    Some(t) => t.take_callback()
    None => None
  }
  match outcome {
    Err(e) => {
      // Release the reservation before surfacing the error. ADR-019: a failed
      // or cancelled attempt has no observable usage, so record it as unknown
      // (attempt count + reserved tokens/cost) instead of silently treating the
      // attempt as zero-cost. The pending reserve is still released, keeping
      // `is_idle` and the budget cap semantics unchanged.
      let _ = ledger.release_unknown(reserve_id)
      (Err(from_spi(e)), None)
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
      (Ok(resp), reasoning)
    }
  }
}

///|
/// Build the additive ADR-019 cost/usage accounting breakdown from the per-run
/// ledger. Never converts unknown-usage attempts into a silent zero: the
/// unknown counters are propagated verbatim and flip `complete` to false /
/// `cost_status` to `"unknown"`.
fn usage_accounting_of(
  options : GenerateOptions,
  ledger : @runner.BudgetLedger,
) -> Result[@reporting.UsageAccounting, UseCaseError] {
  let committed_tokens = ledger.committed_tokens()
  let committed_cost_cents = ledger.committed_cost_cents()
  let estimated_cost_micros = committed_cost_cents * 10000L
  let price_table_applied = options.pricing_source != None ||
    options.price_per_1k > 0.0
  match
    @reporting.UsageAccounting::make(
      committed_tokens,
      committed_cost_cents,
      estimated_cost_micros,
      ledger.unknown_attempts(),
      ledger.unknown_reserved_tokens(),
      ledger.unknown_reserved_cost_cents(),
      price_table_applied,
    ) {
    Ok(value) => Ok(value)
    Err(e) => Err(from_reporting(e))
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

///|
/// Whether a repository-relative path is inside the page's evidence scope
/// (ADR-013):
///   * regular pages keep the historical package-root containment;
///   * a thick-package split parent keeps files under the package root except
///     the split-out subdirectories (direct files, manifests, README/AGENTS and
///     every non-split subdirectory remain);
///   * a split child keeps only its own subdirectory (recursive) plus the
///     package-root direct (shared) files.
///
/// `path_under_root` covers signal pages and normal package pages unchanged.
fn path_in_page_scope(
  plan : @plan.PlanResult,
  page : @plan.PagePlan,
  path : String,
) -> Bool {
  let root = page.package_root().to_string()
  if page.is_split_child() {
    match page.split_segment() {
      Some(seg) => {
        let child_root = root + "/" + seg
        if path == child_root || path.has_prefix(child_root + "/") {
          return true
        }
        if root.length() > 0 && path.has_prefix(root + "/") {
          // Direct file under the package root: shared context.
          let rest = path[root.length() + 1:].to_owned()
          match rest.find("/") {
            None => return true
            Some(_) => return false
          }
        }
        return false
      }
      None => return path_under_root(path, root)
    }
  }
  if page.has_split_children(plan) {
    for child in plan.pages() {
      if child.included() &&
        child.is_split_child() &&
        child.package_root() == page.package_root() {
        match child.split_segment() {
          Some(seg) => {
            let child_root = root + "/" + seg
            if path == child_root || path.has_prefix(child_root + "/") {
              return false
            }
          }
          None => ()
        }
      }
    }
  }
  path_under_root(path, root)
}

///|
/// The eligible snapshot files a page depends on (ADR-013 scoped variant of
/// `page_dependency_files`), in the same canonical string order. Split
/// children only depend on their subdirectory plus shared package-root files;
/// split parents exclude the split-out subdirectories.
pub fn page_scoped_dependency_files(
  snapshot : @model.Snapshot,
  plan : @plan.PlanResult,
  page : @plan.PagePlan,
) -> Array[(@model.RepoPath, String)] {
  // ADR-015: the synthetic other-modules index depends on the manifest/README
  // files of the listed packages (its evidence and summary sources), not on a
  // real package-root containment (its synthetic root owns no files).
  if page.is_other_modules_index() {
    return other_modules_dependency_files(snapshot, plan)
  }
  let out : Array[(@model.RepoPath, String)] = []
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    if path_in_page_scope(plan, page, entry.path().to_string()) {
      out.push((entry.path(), entry.content_hash()))
    }
  }
  out.sort_by(fn(a, b) { a.0.to_string().compare(b.0.to_string()) })
  out
}
