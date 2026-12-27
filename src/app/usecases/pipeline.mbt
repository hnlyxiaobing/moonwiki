///|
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
fn[G, M, E, P] profile_mark(
  services : Services[G, M, E, P],
  name : String,
) -> Unit {
  match services.profile_hook {
    Some(hook) => hook(name)
    None => ()
  }
}

///|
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
  warnings : Array[String]
  files : Array[SensitiveFileStat]
}

///|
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

///|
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

///|
fn decode_text(view : ArrayView[Byte]) -> String {
  @encoding/utf8.decode_lossy(Bytes::from_array(view))
}

///|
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
pub fn build_canonical_snapshot(
  handle : @spi.SnapshotHandle,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  raw : Array[@inventory.RawFileEntry],
) -> Result[@model.Snapshot, UseCaseError] {
  build_canonical_snapshot_with_commit(handle, source, policy, raw, None)
}

///|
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

///|
fn is_gradle_settings_path(path : String) -> Bool {
  path == "settings.gradle" ||
  path == "settings.gradle.kts" ||
  path.has_suffix("/settings.gradle") ||
  path.has_suffix("/settings.gradle.kts")
}

///|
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
      None => if is_gradle_settings_path(path_str) { () } else { continue }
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
fn build_graph(
  snapshot : @model.Snapshot,
  manifests : Array[@graph.ManifestText],
) -> Result[@graph.PackageGraph, UseCaseError] {
  match @graph.GraphInput::make(snapshot, manifests) {
    Err(e) => Err(from_graph(e))
    Ok(input) => Ok(@graph.analyze(input))
  }
}

///|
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
        if text.length() == 0 {
          match record_chunk_skip(skipped, entry.path(), "empty-text") {
            Err(e) => return Err(e)
            Ok(_) => continue
          }
        }
        let language = @retrieval.normalize_chunk_language(entry.language())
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
fn build_bm25_index(chunks : Array[@retrieval.Chunk]) -> @retrieval.Bm25Index {
  @retrieval.build_index(chunks, @retrieval.Bm25Params::default())
}

///|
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

///|
fn model_request_prompt_chars(request : @spi.ModelRequest) -> Int64 {
  let mut chars : Int64 = 0L
  for message in request.messages() {
    chars = chars + message.content().length().to_int64()
  }
  chars
}

///|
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
fn model_request_reserve_cost(tokens : Int64, price_per_1k : Double) -> Int64 {
  @plan.estimate_cost_cents(tokens, price_per_1k)
}

///|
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
  let reasoning = match reasoning_tracker {
    Some(t) => t.take_callback()
    None => None
  }
  match outcome {
    Err(e) => {
      let _ = ledger.release_unknown(reserve_id)
      (Err(from_spi(e)), None)
    }
    Ok(resp) => {
      let usage = resp.usage()
      let tokens = usage.total_tokens().to_int64()
      let cost = @plan.estimate_cost_cents(tokens, price_per_1k)
      let _ = ledger.settle(reserve_id, tokens, cost)
      (Ok(resp), reasoning)
    }
  }
}

///|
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

///|
fn path_under_root(path : String, root : String) -> Bool {
  root.length() == 0 || path == root || path.has_prefix(root + "/")
}

///|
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
pub fn page_scoped_dependency_files(
  snapshot : @model.Snapshot,
  plan : @plan.PlanResult,
  page : @plan.PagePlan,
) -> Array[(@model.RepoPath, String)] {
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
