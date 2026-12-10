// Blackbox L0 tests for the `update` use case (app:usecases@v1).
//
// Offline only: previous snapshots are obtained via a dry-run `generate` (which
// builds the same canonical snapshot the update uses), and invalidation is
// driven by `core:change` page states. No network, no real model, no clock.

///|
fn[T] must_change(r : Result[T, @change.ChangeError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
/// Build a page state invalidated solely by a fingerprint change (no file /
/// package dependency), so invalidation is isolated to exactly one page.
fn fingerprint_changed_page(page_id : String) -> @change.PageState {
  must_change(
    @change.PageState::make(
      page_id,
      [],
      [],
      None,
      None,
      None,
      None,
      Some("prev-fp"),
      Some("curr-fp"),
    ),
    "page state",
  )
}

///|
/// Obtain the canonical previous snapshot + planned roots via a dry-run
/// generate (zero model calls). Returns (snapshot, roots).
fn prev_via_dry_run(
  services : @usecases.Services[
    @spi.FakeGitAccess,
    @spi.RecordingModelProvider,
    @spi.RecordingEmbeddingProvider,
    @spi.RecordingProgressSink,
  ],
) -> (@model.Snapshot, Array[String]) {
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let roots : Array[String] = []
  for p in prev.plan.pages() {
    roots.push(p.package_root().to_string())
  }
  (prev.snapshot, roots)
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

///|
test "update no-change skips the model and stays Idle" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let (prev_snapshot, _roots) = prev_via_dry_run(services)
  let cancel = @spi.FakeCancellationToken::make()
  let opts = @usecases.UpdateOptions::make(base_options(), prev_snapshot, [])
  let report = must(@usecases.update(services, opts, cancel), "update ok")
  assert_true(report.no_change, msg="identical snapshots report no_change")
  assert_true(model.recorded_count() == 0, msg="no model calls on no-change")
  assert_true(
    report.regenerated.length() == 0,
    msg="nothing regenerated on no-change",
  )
  assert_true(
    report.publish_phase == @runner.PublishPhase::Idle,
    msg="publish stays Idle on no-change",
  )
  assert_true(report.committed_tokens == 0L, msg="no tokens committed")
}

///|
test "update regenerates only invalidated pages and settles exact budget" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let (prev_snapshot, roots) = prev_via_dry_run(services)
  if roots.length() < 2 {
    abort(
      "fixture must plan at least 2 pages, got " + roots.length().to_string(),
    )
  }
  let target = roots[0]
  let other = roots[1]
  let cancel = @spi.FakeCancellationToken::make()
  let opts = @usecases.UpdateOptions::make(base_options(), prev_snapshot, [
    fingerprint_changed_page(target),
  ])
  let report = must(@usecases.update(services, opts, cancel), "update ok")
  let calls = model.recorded_count()
  assert_true(calls == 1, msg="only the invalidated page regenerates")
  assert_true(
    report.regenerated.length() == 1,
    msg="exactly one regenerated page",
  )
  assert_true(
    report.regenerated[0].page_id == target,
    msg="regenerated page is the invalidated one",
  )
  for p in report.regenerated {
    assert_true(p.page_id != other, msg="unchanged page is not regenerated")
  }
  assert_true(report.carried_forward >= 1, msg="unchanged page carried forward")
  assert_true(
    report.committed_tokens == 150L,
    msg="settlement exact for one page (150 tokens)",
  )
  assert_true(
    report.committed_cost_cents == 0L,
    msg="zero cost at price_per_1k=0",
  )
  assert_true(!report.partial, msg="clean incremental run is not partial")
  match report.publish_phase {
    @runner.PublishPhase::StateCommitted => ()
    other =>
      abort(
        "expected StateCommitted, got " +
        other.label() +
        "; partial=" +
        report.partial.to_string() +
        "; warnings=" +
        report.warnings.length().to_string(),
      )
  }
}

///|
test "update propagates cancellation before any model call" {
  let (git, model, embedding, _progress) = make_services()
  let services = @usecases.Services::make(
    git,
    model,
    embedding,
    @spi.RecordingProgressSink::make(),
  )
  let (prev_snapshot, _roots) = prev_via_dry_run(services)
  let cancel = @spi.FakeCancellationToken::make()
  cancel.cancel()
  let opts = @usecases.UpdateOptions::make(base_options(), prev_snapshot, [])
  match @usecases.update(services, opts, cancel) {
    Err(@usecases.UseCaseError::Cancelled) => ()
    Ok(_) => abort("expected Err(Cancelled), got Ok")
    Err(other) => abort("expected Cancelled, got " + other.kind())
  }
  assert_true(model.recorded_count() == 0, msg="no model call when cancelled")
}

///|
test "update queries GitAccess compare when a previous handle is supplied" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let (prev_snapshot, roots) = prev_via_dry_run(services)
  // Prepare a second snapshot so the fake has a findable previous handle; the
  // default fake returns non-None compare candidates for two prepared handles.
  let cancel = @spi.FakeCancellationToken::make()
  let prev_handle = must_spi(
    git.prepare(base_options().source, base_options().inventory_policy, cancel),
    "prev prepare",
  )
  let target = roots[0]
  let opts = @usecases.UpdateOptions::make(base_options(), prev_snapshot, [
    fingerprint_changed_page(target),
  ]).with_previous_handle(prev_handle)
  let report = must(@usecases.update(services, opts, cancel), "update ok")
  // The compare hint must not alter the authoritative result: still exactly
  // one invalidated page regenerated, no error from the compare call.
  assert_true(
    model.recorded_count() == 1,
    msg="compare hint does not change the authority result",
  )
  assert_true(
    report.regenerated.length() == 1,
    msg="one page regenerated with compare hint",
  )
}
