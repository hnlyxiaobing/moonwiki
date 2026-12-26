///|
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] rebuild_index(
  services : Services[G, M, E, P],
  options : IndexOptions,
  cancel : C,
) -> Result[IndexReport, UseCaseError] {
  if options.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  match check_cancel(cancel) {
    Err(e) => return Err(e)
    _ => ()
  }
  emit_progress(
    services.progress,
    run_event("index.start", options.run_id, 0, "snapshot"),
  )
  let handle = match
    services.git.prepare(options.source, options.inventory_policy, cancel) {
    Ok(h) => h
    Err(e) => return Err(from_spi(e))
  }
  let raw = match collect_raw_files(services.git, handle, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let snapshot = match
    canonical_snapshot_for_services(
      services,
      handle,
      options.source,
      options.inventory_policy,
      raw,
    ) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let (chunks, skipped_records) = match
    read_chunks_tracked(services.git, handle, snapshot, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let skipped = skipped_records.length()
  let skipped_reasons = skipped_reason_counts(skipped_records)
  let eligible = eligible_paths(snapshot).length()
  let files_indexed = eligible - skipped
  let partial = skipped > 0
  emit_progress(
    services.progress,
    run_event(
      "index.done",
      options.run_id,
      1,
      "chunks=" + chunks.length().to_string(),
    ),
  )
  let evidence = match build_evidence(chunks) {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  Ok(IndexReport::{
    run_id: options.run_id,
    snapshot,
    chunk_count: chunks.length(),
    files_indexed,
    files_eligible: eligible,
    partial,
    evidence,
    skipped_files: skipped,
    skipped_reasons,
  })
}
