// `doctor` use case: consistency diagnostics (architecture §6.3).
//
// Builds the current canonical snapshot + graph and runs
// `core:change.compute_changes` against the previously generated snapshot +
// page states to surface drift (invalidated pages) and missing pages (previous
// page whose package no longer exists in the current graph). The manifest /
// fingerprint comparison is the authority — git diff is never used as a
// substitute (§6.2 rule 1). Zero model, zero network.

///|
/// Run a consistency diagnostic comparing the previous generation against the
/// current snapshot.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] doctor(
  services : Services[G, M, E, P],
  options : DoctorOptions,
  cancel : C,
) -> Result[DoctorReport, UseCaseError] {
  if options.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  match check_cancel(cancel) {
    Err(e) => return Err(e)
    _ => ()
  }
  emit_progress(
    services.progress,
    run_event("doctor.start", options.run_id, 0, "snapshot"),
  )
  // 1. Current snapshot.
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
    build_canonical_snapshot(
      handle,
      options.source,
      options.inventory_policy.policy_hash(),
      raw,
    ) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  // 2. Graph from the current snapshot.
  let manifests = match
    collect_manifest_texts(services.git, handle, snapshot, cancel) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let graph = match build_graph(snapshot, manifests) {
    Ok(g) => g
    Err(e) => return Err(e)
  }
  // 3. compute_changes is the incremental authority.
  let change_report = match
    @change.compute_changes(
      options.previous_snapshot,
      snapshot,
      graph,
      options.previous_pages,
    ) {
    Ok(r) => r
    Err(e) => return Err(from_change(e))
  }
  // 4. Drifted = invalidated page ids.
  let drifted : Array[String] = []
  for inv in change_report.invalidations() {
    drifted.push(inv.page_id())
  }
  // 5. Missing = a previously generated page whose package root is no longer in
  //    the current graph (removed), or whose page id is not a parseable package
  //    path (unknown).
  let missing : Array[String] = []
  for ps in options.previous_pages {
    let page_id = ps.page_id()
    match @graph.PackagePath::parse(page_id) {
      Err(_) => missing.push(page_id)
      Ok(pp) =>
        match graph.find_node(pp) {
          None => missing.push(page_id)
          Some(_) => ()
        }
    }
  }
  let is_consistent = change_report.no_change() && missing.length() == 0
  let warnings : Array[String] = []
  for inv in change_report.invalidations() {
    warnings.push("drift: " + inv.page_id())
  }
  for m in missing {
    warnings.push("missing: " + m)
  }
  emit_progress(
    services.progress,
    run_event(
      "doctor.done",
      options.run_id,
      1,
      "consistent=" + is_consistent.to_string(),
    ),
  )
  Ok(DoctorReport::{
    run_id: options.run_id,
    snapshot,
    change_report,
    drifted_pages: drifted,
    missing_pages: missing,
    is_consistent,
    warnings,
  })
}
