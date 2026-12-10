// Blackbox L0 tests for the M2 facades: validate / search / rebuild_index /
// validate_config / doctor (app:usecases@v1). All zero-model, zero-network,
// using the spi Recording/Replay fakes. Shared helpers (must, must_spi,
// make_services, base_options, must_change, fingerprint_changed_page,
// prev_via_dry_run) live in generate_test.mbt / update_test.mbt in the same
// blackbox test package.

// ---------------------------------------------------------------------------
// validate
// ---------------------------------------------------------------------------

///|
test "validate flags unsafe markdown and degrades without a snapshot" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let token = @spi.FakeCancellationToken::make()
  let clean = @usecases.ValidatePageInput::{
    page_id: "p1",
    markdown: "# Clean page\n\nBody text here.",
    ir_json: None,
  }
  let dirty = @usecases.ValidatePageInput::{
    page_id: "p2",
    markdown: "# Bad page\n\n<script>alert(1)</script>",
    ir_json: None,
  }
  let opts = @usecases.ValidateOptions::{
    run_id: "run-val",
    pages: [clean, dirty],
    snapshot: None,
    evidence: [],
    allowed_paths: ["README.md"],
  }
  let report = must(@usecases.validate(services, opts, token), "validate ok")
  assert_true(report.unverified, msg="no snapshot => every result unverified")
  assert_true(!report.is_ok, msg="unsafe markdown => merged not ok")
  assert_true(report.page_results.length() == 2, msg="both pages validated")
  assert_true(report.page_results[0].is_ok, msg="clean page is ok")
  assert_true(
    report.page_results[0].unverified,
    msg="clean page marked unverified without snapshot",
  )
  assert_true(!report.page_results[1].is_ok, msg="dirty page flagged")
  assert_true(
    report.page_results[1].error_count >= 1,
    msg="dirty page has at least one error",
  )
}

///|
test "validate propagates cancellation" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  let opts = @usecases.ValidateOptions::{
    run_id: "run-val-cancel",
    pages: [],
    snapshot: None,
    evidence: [],
    allowed_paths: [],
  }
  match @usecases.validate(services, opts, token) {
    Err(@usecases.UseCaseError::Cancelled) => ()
    Ok(_) => abort("expected Err(Cancelled)")
    Err(other) => abort("expected Cancelled, got " + other.kind())
  }
}

// ---------------------------------------------------------------------------
// search
// ---------------------------------------------------------------------------

///|
test "search builds an index and returns matching hits" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.SearchOptions::{
    run_id: "run-search",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "world",
    limit: 5,
  }
  let report = must(@usecases.search(services, opts, token), "search ok")
  assert_true(report.index_chunk_count > 0, msg="index built over the snapshot")
  assert_true(!report.partial, msg="default fixture indexes fully")
  assert_true(
    report.hits.length() >= 1,
    msg="query 'world' matches the README chunk",
  )
  assert_true(model.recorded_count() == 0, msg="search never calls the model")
}

///|
test "search rejects an empty query and propagates cancellation" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let base = base_options()
  // Empty query -> InvalidInput (before any snapshot work).
  let empty = @usecases.SearchOptions::{
    run_id: "run-search-e",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "",
    limit: 5,
  }
  match @usecases.search(services, empty, @spi.FakeCancellationToken::make()) {
    Err(@usecases.UseCaseError::InvalidInput(_)) => ()
    Ok(_) => abort("expected InvalidInput for empty query")
    Err(other) => abort("expected InvalidInput, got " + other.kind())
  }
  // Pre-cancelled token -> Cancelled (fake prepare honors the token).
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  let ok = @usecases.SearchOptions::{
    run_id: "run-search-c",
    source: base.source,
    inventory_policy: base.inventory_policy,
    query: "world",
    limit: 5,
  }
  match @usecases.search(services, ok, token) {
    Err(@usecases.UseCaseError::Cancelled) => ()
    Ok(_) => abort("expected Cancelled")
    Err(other) => abort("expected Cancelled, got " + other.kind())
  }
  assert_true(model.recorded_count() == 0, msg="no model call on error/cancel")
}

// ---------------------------------------------------------------------------
// rebuild_index
// ---------------------------------------------------------------------------

///|
test "rebuild_index chunks the snapshot and surfaces completeness" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.IndexOptions::{
    run_id: "run-index",
    source: base.source,
    inventory_policy: base.inventory_policy,
  }
  let report = must(@usecases.rebuild_index(services, opts, token), "index ok")
  assert_true(report.chunk_count > 0, msg="index rebuild produces chunks")
  assert_true(
    report.files_eligible == 3,
    msg="default fixture has 3 eligible files",
  )
  assert_true(
    report.files_indexed == report.files_eligible,
    msg="all eligible files indexed (no skips)",
  )
  assert_true(!report.partial, msg="complete index is not partial")
  assert_true(
    model.recorded_count() == 0,
    msg="index rebuild never calls model",
  )
}

// ---------------------------------------------------------------------------
// validate_config
// ---------------------------------------------------------------------------

///|
test "validate_config rejects forbidden keys in repo config and allows user" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let token = @spi.FakeCancellationToken::make()

  // Clean repo -> ok.
  let clean_repo = @usecases.RepoConfigView::{
    source: "repo",
    present_keys: ["model", "language"],
  }
  let clean_opts = @usecases.ConfigOptions::{
    run_id: "run-cfg-ok",
    repo_config: clean_repo,
    user_config: None,
  }
  let clean_report = must(
    @usecases.validate_config(services, clean_opts, token),
    "clean config ok",
  )
  assert_true(clean_report.is_ok, msg="clean repo config is ok")
  assert_true(
    clean_report.violations.length() == 0,
    msg="no violations for clean repo",
  )

  // Repo with base_url -> violation; user may carry it.
  let bad_repo = @usecases.RepoConfigView::{
    source: "repo",
    present_keys: ["model", "base_url"],
  }
  let user = @usecases.RepoConfigView::{
    source: "user",
    present_keys: ["base_url", "api_key_env"],
  }
  let bad_opts = @usecases.ConfigOptions::{
    run_id: "run-cfg-bad",
    repo_config: bad_repo,
    user_config: Some(user),
  }
  let bad_report = must(
    @usecases.validate_config(services, bad_opts, token),
    "bad config evaluated",
  )
  assert_true(!bad_report.is_ok, msg="repo base_url is a violation")
  assert_true(
    bad_report.violations.length() == 1,
    msg="exactly one violation (only repo base_url)",
  )
  assert_true(
    bad_report.violations[0].key == "base_url",
    msg="violation names base_url",
  )
}

// ---------------------------------------------------------------------------
// doctor
// ---------------------------------------------------------------------------

///|
test "doctor reports consistent when previous matches current" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let (prev_snapshot, _roots) = prev_via_dry_run(services)
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  let opts = @usecases.DoctorOptions::{
    run_id: "run-doc-ok",
    source: base.source,
    inventory_policy: base.inventory_policy,
    previous_snapshot: prev_snapshot,
    previous_pages: [],
  }
  let report = must(@usecases.doctor(services, opts, token), "doctor ok")
  assert_true(report.is_consistent, msg="matching previous => consistent")
  assert_true(
    report.drifted_pages.length() == 0,
    msg="no drift when nothing changed",
  )
  assert_true(
    report.missing_pages.length() == 0,
    msg="no missing pages with empty previous_pages",
  )
  assert_true(model.recorded_count() == 0, msg="doctor never calls the model")
}

///|
test "doctor surfaces drift and missing pages" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let (prev_snapshot, roots) = prev_via_dry_run(services)
  if roots.length() < 1 {
    abort("fixture must plan at least 1 page")
  }
  let target = roots[0]
  let base = base_options()
  let token = @spi.FakeCancellationToken::make()
  // One drifted page (fingerprint changed) + one missing page (package not in
  // the current graph).
  let previous_pages = [
    fingerprint_changed_page(target),
    fingerprint_changed_page("definitely-missing-package"),
  ]
  let opts = @usecases.DoctorOptions::{
    run_id: "run-doc-drift",
    source: base.source,
    inventory_policy: base.inventory_policy,
    previous_snapshot: prev_snapshot,
    previous_pages,
  }
  let report = must(@usecases.doctor(services, opts, token), "doctor ok")
  assert_true(!report.is_consistent, msg="drift => not consistent")
  assert_true(
    report.drifted_pages.length() >= 1,
    msg="fingerprint change surfaces drift",
  )
  let mut found_target = false
  for d in report.drifted_pages {
    if d == target {
      found_target = true
    }
  }
  assert_true(found_target, msg="drifted list contains the changed page")
  assert_true(
    report.missing_pages.length() >= 1,
    msg="unknown package surfaces as missing",
  )
  let mut found_missing = false
  for m in report.missing_pages {
    if m == "definitely-missing-package" {
      found_missing = true
    }
  }
  assert_true(found_missing, msg="missing list contains the unknown package")
}
