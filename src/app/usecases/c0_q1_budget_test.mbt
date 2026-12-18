// Blackbox L0 tests for P1-6 non-G-BULK items (ADR-019):
//   * C0: unknown-extension / empty-language files are chunked as `text` and
//     skipped eligible files are reported explicitly;
//   * budget/cost accuracy: unknown-usage attempts are accounted for in the
//     additive report `usage_accounting` (never shown as a 0-cost success);
//   * update / incremental update report paths carry the same accounting.

// ---------------------------------------------------------------------------
// C0: language normalisation + explicit skip accounting
// ---------------------------------------------------------------------------

///|
fn c0_git(files : Array[@spi.FakeFile]) -> @spi.FakeGitAccess {
  match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("fixture: fake git rejected: " + e.message())
  }
}

///|
fn c0_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: @encoding/utf8.encode(content).to_array(), }
}

///|
fn c0_index_options(run_id : String) -> @usecases.IndexOptions {
  let base = base_options()
  @usecases.IndexOptions::{
    run_id,
    source: base.source,
    inventory_policy: base.inventory_policy,
  }
}

///|
test "C0 rebuild_index normalizes FakeGit empty language and reports skips" {
  let files : Array[@spi.FakeFile] = [
    c0_file("README.md", "# readme\n"),
    c0_file("notes/alpha.txt", "zebra alpha body\nsecond line\n"),
    c0_file("notes/empty.txt", ""),
    c0_file("src/a.mbt", "fn a() {}\n"),
  ]
  let git = c0_git(files)
  let model = @spi.RecordingModelProvider::make(model_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let report = must(
    @usecases.rebuild_index(
      services,
      c0_index_options("run-c0-index"),
      @spi.FakeCancellationToken::make(),
    ),
    "rebuild index with txt + empty file",
  )
  assert_true(report.partial, msg="empty eligible file makes the index partial")
  assert_true(report.files_eligible == 4, msg=report.files_eligible.to_string())
  assert_true(report.files_indexed == 3, msg=report.files_indexed.to_string())
  assert_true(report.skipped_files == 1, msg="one skipped file")
  assert_eq(report.skipped_reasons.length(), 1)
  assert_eq(report.skipped_reasons[0].0, "empty-text")
  assert_eq(report.skipped_reasons[0].1, 1)
  // The `.txt` file's chunk is present in the evidence pool with a chunk id.
  let mut txt_found = false
  for ev in report.evidence {
    if ev.path().to_string() == "notes/alpha.txt" {
      txt_found = true
      assert_true(ev.start_line() == 1, msg="txt chunk starts at line 1")
    }
  }
  assert_true(txt_found, msg="unknown-extension file produced evidence")
}

///|
test "C0 rebuild_index over only .txt files is complete (partial=false)" {
  let files : Array[@spi.FakeFile] = []
  let mut i = 0
  while i < 24 {
    files.push(
      c0_file(
        "notes/note_" + i.to_string() + ".txt",
        "note body " + i.to_string(),
      ),
    )
    i = i + 1
  }
  let git = c0_git(files)
  let model = @spi.RecordingModelProvider::make(model_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let report = must(
    @usecases.rebuild_index(
      services,
      c0_index_options("run-c0-txt-only"),
      @spi.FakeCancellationToken::make(),
    ),
    "rebuild index over txt files",
  )
  assert_true(!report.partial, msg="no eligible file was skipped")
  assert_true(
    report.files_eligible == 24,
    msg=report.files_eligible.to_string(),
  )
  assert_true(report.files_indexed == 24, msg=report.files_indexed.to_string())
  assert_true(report.chunk_count >= 24, msg=report.chunk_count.to_string())
  assert_true(report.skipped_files == 0, msg="no skipped files")
  assert_eq(report.skipped_reasons.length(), 0)
}

///|
/// Generation must see the same `.txt` chunks in its page context/evidence as
/// the index path (no silent drop for unknown extensions).
test "C0 generate page context includes .txt chunks and evidence is usable" {
  let files : Array[@spi.FakeFile] = [
    c0_file("README.md", "# readme\n\nzebraalpha project notes"),
    c0_file("notes/a.txt", "zebraalpha details for the page\nmore text"),
    c0_file("src/a.mbt", "fn main() {}\n"),
  ]
  let git = c0_git(files)
  let model = CompatModel::make(model_caps(), [
    model_resp("# Page A\n\nbody a"),
    model_resp("# Page B\n\nbody b"),
  ])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "generate with txt context",
  )
  assert_true(report.accepted_count() >= 1, msg="at least one page generated")
  let mut saw_txt_request = false
  for request in model.recorded_requests() {
    let user = if request.messages().length() >= 2 {
      request.messages()[1].content()
    } else {
      ""
    }
    if user.contains("path=notes/a.txt") {
      saw_txt_request = true
    }
  }
  assert_true(saw_txt_request, msg="page prompt carried the .txt evidence")
  let mut saw_txt_evidence = false
  for page in report.pages {
    if page.success {
      for id in page.evidence_ids {
        if id.has_prefix("notes/a.txt#L") {
          saw_txt_evidence = true
        }
      }
    }
  }
  assert_true(saw_txt_evidence, msg=".txt chunk id selected as page evidence")
}

// ---------------------------------------------------------------------------
// Budget/cost accuracy (ADR-019)
// ---------------------------------------------------------------------------

///|
fn accounting_of(report : @reporting.Report?) -> @reporting.UsageAccounting {
  match report {
    Some(rendered) =>
      match rendered.usage_accounting() {
        Some(value) => value
        None => abort("fixture: usage_accounting missing from report")
      }
    None => abort("fixture: expected a rendered report")
  }
}

///|
test "usage accounting: successful run is committed and complete" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "successful generate",
  )
  let accounting = accounting_of(report.report)
  assert_true(accounting.complete(), msg="no unknown attempts")
  assert_true(accounting.unknown_attempts() == 0L, msg="no unknown attempts")
  assert_true(
    accounting.committed_tokens() == report.committed_tokens,
    msg="committed tokens mirror the ledger",
  )
  assert_true(
    accounting.committed_cost_cents() == report.committed_cost_cents,
    msg="committed cost mirrors the ledger",
  )
  assert_eq(accounting.cost_status(), "committed")
  let json = match report.report {
    Some(rendered) => rendered.to_json()
    None => abort("missing report")
  }
  assert_true(
    json.contains(
      "\"usage_accounting\":{\"committed_tokens\":" +
      report.committed_tokens.to_string(),
    ),
    msg="report.json carries the accounting breakdown: " + json,
  )
  assert_true(json.contains("\"complete\":true"), msg="complete flag")
}

///|
test "usage accounting: retried provider failures record unknown attempts" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = scripted_model([
    provider_fail("retryable_timeout", 408, 0, "timed out"),
    provider_fail("retryable_timeout", 408, 0, "timed out"),
    provider_fail("retryable_timeout", 408, 0, "timed out"),
    provider_ok("# Page B\n\nbody b"),
  ])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress).with_sleeper(fn(
      _ms,
    ) {
      ()
    },
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "retrying failure generate",
  )
  let accounting = accounting_of(report.report)
  assert_true(
    accounting.unknown_attempts() == 3L,
    msg="three failed attempts recorded as unknown: " +
      accounting.unknown_attempts().to_string(),
  )
  assert_true(
    accounting.unknown_reserved_tokens() > 0L,
    msg="reserved tokens of the unknown attempts are recorded",
  )
  assert_true(!accounting.complete(), msg="run accounting is not complete")
  assert_eq(accounting.cost_status(), "unknown")
  assert_true(
    accounting.committed_tokens() == 150L,
    msg="the successful page still settles actual usage",
  )
  // The unknown attempts do not leak pending reserves: the successful page
  // still commits state.
  assert_true(
    report.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="no pending reserve leaked",
  )
  let json = match report.report {
    Some(rendered) => rendered.to_json()
    None => abort("missing report")
  }
  assert_true(
    json.contains("\"unknown_attempts\":3"),
    msg="report never hides unknown attempts",
  )
  assert_true(json.contains("\"complete\":false"), msg="complete=false")
  assert_true(
    json.contains("\"cost_status\":\"unknown\""),
    msg="unknown status",
  )
}

///|
/// A provider that cancels the run token during its completion call and then
/// returns the cancellation error (usage is unobservable).
struct CancelDuringModel {
  caps : @spi.ModelCapabilities
  calls : Array[Int32]
}

///|
impl @spi.ModelProvider for CancelDuringModel with fn capabilities(
  self : CancelDuringModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CancelDuringModel with fn[
  T : @spi.CancellationToken,
] complete(self : CancelDuringModel, _req : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  self.calls[0] = self.calls[0] + 1
  cancel.cancel()
  Err(@spi.SpiError::Cancelled)
}

///|
test "usage accounting: cancellation during the model call records unknown usage" {
  let git = must_spi(@spi.FakeGitAccess::default(), "git")
  let model = CancelDuringModel::{ caps: model_caps(), calls: [0], }
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let token = @spi.FakeCancellationToken::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let report = must(
    @usecases.generate(services, base_options(), token),
    "cancelled generate",
  )
  assert_true(model.calls[0] == 1, msg="one attempt started")
  assert_true(report.partial, msg="cancelled run is partial")
  let accounting = accounting_of(report.report)
  assert_true(
    accounting.unknown_attempts() == 1L,
    msg="cancelled attempt counted as unknown",
  )
  assert_true(
    accounting.unknown_reserved_tokens() > 0L,
    msg="reserved tokens recorded for the cancelled attempt",
  )
  assert_true(!accounting.complete(), msg="complete=false after cancellation")
  assert_true(accounting.committed_tokens() == 0L, msg="nothing committed")
  assert_eq(accounting.cost_status(), "unknown")
  let json = match report.report {
    Some(rendered) => rendered.to_json()
    None => abort("missing report")
  }
  assert_true(
    json.contains("\"complete\":false"),
    msg="JSON not a 0-cost success",
  )
}

///|
test "usage accounting: incremental update report carries the same fields" {
  let base = base_options()
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let options = @usecases.IncrementalUpdateOptions::make(
    base,
    [],
    None,
    false,
    false,
  )
  let report = must(
    @usecases.update_incremental(
      services,
      options,
      @spi.FakeCancellationToken::make(),
    ),
    "incremental update",
  )
  let accounting = accounting_of(report.report)
  assert_true(accounting.complete(), msg="incremental accounting complete")
  assert_true(accounting.unknown_attempts() == 0L, msg="no unknown attempts")
  assert_true(
    accounting.committed_tokens() == report.committed_tokens,
    msg="incremental committed tokens mirror ledger",
  )
  let json = match report.report {
    Some(rendered) => rendered.to_json()
    None => abort("missing incremental report")
  }
  assert_true(
    json.contains("\"usage_accounting\":"),
    msg="incremental report.json carries usage_accounting",
  )
}

///|
test "usage accounting: legacy update report carries the same fields" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let dry = must(
    @usecases.generate(
      services,
      with_dry_run(base_options()),
      @spi.FakeCancellationToken::make(),
    ),
    "previous dry-run",
  )
  let roots : Array[String] = []
  for page in dry.plan.pages() {
    roots.push(page.package_root().to_string())
  }
  if roots.length() == 0 {
    abort("fixture: expected at least one planned page")
  }
  let options = @usecases.UpdateOptions::make(base_options(), dry.snapshot, [
    fingerprint_changed_page(roots[0]),
  ])
  let report = must(
    @usecases.update(services, options, @spi.FakeCancellationToken::make()),
    "legacy update",
  )
  let accounting = accounting_of(report.report)
  assert_true(accounting.complete(), msg="update accounting complete")
  assert_true(
    accounting.unknown_attempts() == 0L,
    msg="no unknown attempts on clean update",
  )
  let json = match report.report {
    Some(rendered) => rendered.to_json()
    None => abort("missing update report")
  }
  assert_true(
    json.contains("\"usage_accounting\":"),
    msg="legacy update report.json carries usage_accounting",
  )
}
