// Persisting command runners for `mw generate` / `mw index rebuild` (task-10).
//
// `run_generate` in commands.mbt drives the Session facade only (kept unchanged
// for the existing L0 tests). These `*_persist` runners add the entry-layer
// obligations on top:
//   * materialize the wiki pages, navigation, single-file output and
//     `report.json` through the injectable `FileSystem` seam;
//   * export the BM25 index (`chunks.jsonl` + `manifest.json`) after a
//     successful generate (AC-6);
//   * keep the run outcome (exit code) classification exactly as before.
//
// The e2e tests inject a `Session` over a scripted `GitAccess` / recording model
// plus the in-memory `FakeFileSystem`, so everything here is offline and
// deterministic (fixed run id, fixed generated_at, no clock, no network).

///|
/// Emit the generate/update-terminal output for a persisted run: the NDJSON
/// `run_finished` summary in `--json` mode, the human summary otherwise, then
/// the warnings on stderr (unchanged contract from `run_generate`).
fn emit_generate_output(
  f : GenerateFlags,
  report : @session.GenerateReport,
  outcome : CliOutcome,
  io : Stdio,
) -> Unit {
  if f.json {
    let mut accepted : Int32 = 0
    let mut failed : Int32 = 0
    for page in report.pages {
      if page.success {
        accepted = accepted + 1
      } else {
        failed = failed + 1
      }
    }
    io.out(
      generate_finished_json(
        report.run_id,
        "generate",
        exit_code_of(outcome),
        accepted,
        failed,
        report.chunks_built,
        report.partial,
        report.committed_tokens,
        report.committed_cost_cents,
        report.plan.pages.length(),
        report.plan.included_count,
        report.warnings,
      ),
    )
  } else {
    print_generate_summary(report, io)
  }
  print_warnings(report.warnings, io)
}

///|
/// Drive `generate` and materialize its artifacts (wiki pages, `SUMMARY.md`,
/// optional `wiki.md`, `report.json`, BM25 index files).
///
/// A dry run keeps the previous behavior: plan/summary only, no writes, no
/// model call, no index export.
pub fn[
  G : @spi.GitAccess,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_generate_persist(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  fs : FS,
  io : Stdio,
  rc : @session.RunControl[P, C],
) -> CliOutcome {
  // SPEC-6 ruling: M2 ships BM25 only. `--embed` is rejected deterministically
  // (exit 2) instead of silently producing a bm25 index under a vector flag.
  if f.embed {
    let c = ArgError(
      "--embed is a v0.2 feature (unverified); M2 ships the BM25 index only",
    )
    report_outcome(c, io)
    return c
  }
  let opts = match
    build_generate_options(f, "moonwiki-cli", "1970-01-01T00:00:00Z") {
    Ok(o) => o
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let run_id = opts.run_id
  let source = opts.source
  let inventory_policy = opts.inventory_policy
  match session.generate(opts, rc) {
    Ok(report) => {
      let mut accepted : Int32 = 0
      for page in report.pages {
        if page.success {
          accepted = accepted + 1
        }
      }
      let mut outcome = classify_generate_outcome(
        report.partial,
        report.warnings,
        report.plan.pages.length(),
        report.plan.included_count,
        f.allow_partial,
      )
      // A real (non-dry) run where every planned page failed on the model is an
      // unretryable model failure (product-spec §6.4 exit 7), not a "successful
      // partial" run: the frozen use case keeps failed pages as placeholders to
      // preserve finished work, so the entry layer maps the all-failed case.
      // Only an otherwise-Ok outcome is upgraded; scope/budget outcomes keep
      // their own exit codes (4/5).
      match outcome {
        Ok =>
          if !f.dry_run && accepted == 0 && report.plan.included_count > 0 {
            let detail = if report.warnings.length() > 0 {
              report.warnings[0]
            } else {
              "all model attempts failed"
            }
            outcome = SessionFailed(
              @session.SessionError::UseCase(
                @session.UseCaseError::Spi(@spi.SpiError::Provider(detail)),
              ),
            )
          }
        _ => ()
      }
      let mut artifact_failure : CliOutcome? = None
      if !f.dry_run {
        match write_generate_artifacts(fs, f.out, f.single_file, report) {
          Ok(_) => ()
          Err(c) => {
            report_outcome(c, io)
            artifact_failure = Some(c)
          }
        }
        // BM25 index side product (AC-6). A failure to export is surfaced as a
        // warning; the generate outcome is not silently upgraded to success.
        let index_options = @session.IndexOptions::{
          run_id,
          source,
          inventory_policy,
        }
        match session.export_index(index_options, rc) {
          Ok(exported) =>
            match write_index_artifacts(fs, f.index_dir, exported) {
              Ok(_) => ()
              Err(c) => {
                report_outcome(c, io)
                match artifact_failure {
                  None => artifact_failure = Some(c)
                  Some(_) => ()
                }
              }
            }
          Err(e) => io.err("warning: BM25 index export failed: " + e.message())
        }
      }
      emit_generate_output(f, report, outcome, io)
      match artifact_failure {
        Some(c) => c
        None => outcome
      }
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}

///|
/// Drive `index rebuild` and materialize `.moonwiki/index/{chunks.jsonl,
/// manifest.json}` through the BM25 export facade (AC-6). Zero model calls.
pub fn[
  G : @spi.GitAccess,
  M,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
  FS : FileSystem,
] run_rebuild_index_persist(
  f : IndexFlags,
  session : @session.Session[G, M, E],
  fs : FS,
  io : Stdio,
  rc : @session.RunControl[P, C],
) -> CliOutcome {
  if f.embed {
    let c = ArgError(
      "--embed is a v0.2 feature (unverified); M2 ships the BM25 index only",
    )
    report_outcome(c, io)
    return c
  }
  let source = match source_of(f.source, f.subdir) {
    Ok(s) => s
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let policy = match build_inventory_policy() {
    Ok(p) => p
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let options = @session.IndexOptions::{
    run_id: "moonwiki-index",
    source,
    inventory_policy: policy,
  }
  match session.export_index(options, rc) {
    Ok(exported) => {
      match write_index_artifacts(fs, f.index_dir, exported) {
        Ok(_) => ()
        Err(c) => {
          report_outcome(c, io)
          return c
        }
      }
      if f.json {
        io.out(
          index_finished_json(
            exported.run_id,
            exported.chunk_count,
            exported.files_indexed,
            exported.files_eligible,
            exported.partial,
          ),
        )
      } else {
        io.out("run_id: " + exported.run_id)
        io.out("chunk_count: " + exported.chunk_count.to_string())
        io.out(
          "files_indexed: " +
          exported.files_indexed.to_string() +
          " / " +
          exported.files_eligible.to_string(),
        )
        io.out("index_mode: bm25")
        if exported.partial {
          io.err("warning: index rebuild was partial (some files skipped)")
        }
      }
      Ok
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}
