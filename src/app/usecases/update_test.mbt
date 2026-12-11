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

// ---------------------------------------------------------------------------
// Task-5: incremental update driven by persisted workspace-state provenance
// ---------------------------------------------------------------------------

///|
/// Build a provenance record for every included page of one planned report.
///
/// `generated_hash` is the recorded generated-content hash; `disk_hash` is the
/// hash observed on the published artifact (equal unless the test simulates a
/// manual edit). The dependencies and the generation fingerprint are computed by
/// the exact public functions the state builder and the update driver share, so
/// the fixture uses the real contract instead of a hand-written hash.
fn provenance_from_plan(
  report : @usecases.GenerateReport,
  generated_hash : String,
  disk_hash : String,
) -> Array[@usecases.IncrementalPageProvenance] {
  let out : Array[@usecases.IncrementalPageProvenance] = []
  for page in report.plan.pages() {
    if !page.included() {
      continue
    }
    let root = page.package_root().to_string()
    let page_id = @usecases.canonical_page_id(root)
    let deps = @usecases.page_dependency_files(report.snapshot, root)
    let prim : Array[(String, String)] = []
    for (path, hash) in deps {
      prim.push((path.to_string(), hash))
    }
    let fingerprint = @usecases.page_generation_fingerprint(
      "model-x",
      "provider-x",
      "en",
      page_id,
      @usecases.page_kind_token(page.page_kind()),
      page.include_reason(),
      prim,
    )
    out.push(
      @usecases.IncrementalPageProvenance::make(
        page_id,
        prim,
        Some(generated_hash),
        Some(disk_hash),
        Some(fingerprint),
        "generated",
        None,
      ),
    )
  }
  out
}

///|
/// An offline two-package repository: exactly two planned pages.
fn inc_git(a_content : String) -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.ts",
      content: @encoding/utf8.encode(a_content).to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.ts",
      content: @encoding/utf8.encode("export const b = 2;\n").to_array(),
    },
  ]
  match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("fixture git: " + e.message())
  }
}

///|
/// One offline service bundle with a scripted model.
fn inc_services(
  git : @spi.FakeGitAccess,
  script : Array[@spi.ModelResponse],
) -> @usecases.Services[
  @spi.FakeGitAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
  @spi.RecordingProgressSink,
] {
  @usecases.Services::make(
    git,
    @spi.RecordingModelProvider::make(model_caps(), script),
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
}

///|
test "incremental update with unchanged provenance makes zero model calls" {
  let services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "incremental no-change",
  )
  assert_true(report.no_change, msg="nothing changed -> no_change")
  assert_true(
    @spi.RecordingModelProvider::recorded_count(services.model) == 0,
    msg="no model call on a no-change incremental update",
  )
  assert_true(report.regenerated.length() == 0, msg="nothing regenerated")
  assert_true(
    report.publish_phase == @runner.PublishPhase::Idle,
    msg="publish stays Idle when nothing changed",
  )
}

///|
test "incremental update regenerates only the affected page after one file change" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  // Same file set, one byte changed in package a (same size: the plan estimate
  // does not move, so this isolates the manifest/fingerprint authority).
  let script : Array[@spi.ModelResponse] = [model_resp("# A\n\nnew body")]
  let services = inc_services(inc_git("export const a = 2;\n"), script)
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "incremental update",
  )
  assert_true(!report.no_change, msg="a changed file is not a no-change run")
  assert_true(
    @spi.RecordingModelProvider::recorded_count(services.model) == 1,
    msg="only the affected page calls the model",
  )
  assert_true(
    report.regenerated.length() == 1,
    msg="exactly one page regenerated",
  )
  assert_true(
    report.regenerated[0].page_id == "packages/a",
    msg="the changed package page is regenerated",
  )
  let mut preserved_dump = ""
  for id in report.preserved {
    preserved_dump = preserved_dump + id + "|"
  }
  assert_true(
    report.preserved.length() == 1 && report.preserved[0] == "packages/b",
    msg="the unchanged page is carried forward; preserved=" + preserved_dump,
  )
  assert_true(report.committed_tokens == 150L, msg="one page settled")
  match report.publish_phase {
    @runner.PublishPhase::StateCommitted => ()
    other => abort("expected StateCommitted, got " + other.label())
  }
}

///|
test "incremental update preserves a manual edit and --force overwrites it" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-edited")
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let services = inc_services(inc_git("export const a = 1;\n"), [
    model_resp("# A\n\nforced"),
  ])
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "manual-edit update",
  )
  assert_true(
    @spi.RecordingModelProvider::recorded_count(services.model) == 0,
    msg="a preserved manual edit does not call the model",
  )
  assert_true(
    report.manual_preserved.length() >= 1,
    msg="the manually edited pages are reported as preserved",
  )
  assert_true(!report.no_change, msg="a manual edit is a change to review")
  let mut pending_seen = false
  for outcome in report.page_outcomes {
    if outcome.status_token == "pending" {
      pending_seen = true
    }
  }
  assert_true(
    pending_seen,
    msg="a preserved manual edit is pending regeneration",
  )
  // --force overwrites the manual edit.
  let forced_services = inc_services(inc_git("export const a = 1;\n"), [
    model_resp("# A\n\nforced"),
    model_resp("# B\n\nforced"),
  ])
  let forced_options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    true,
  )
  let forced = must(
    @usecases.update_incremental(forced_services, forced_options, cancel),
    "forced update",
  )
  assert_true(
    @spi.RecordingModelProvider::recorded_count(forced_services.model) == 2,
    msg="--force regenerates the manually edited pages",
  )
  assert_true(
    forced.regenerated.length() == 2,
    msg="both manually edited pages are regenerated with --force",
  )
  assert_true(
    forced.manual_preserved.length() == 0,
    msg="--force overwrites instead of preserving",
  )
}

///|
test "incremental update regenerates a missing page artifact and a pending page" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  // Mark package a's artifact as missing (None) and package b as pending from a
  // previous cancelled run: both must be regenerated even though nothing in the
  // manifest changed.
  let adjusted : Array[@usecases.IncrementalPageProvenance] = []
  for prov in provenance {
    if prov.page_id == "packages/a" {
      adjusted.push(
        @usecases.IncrementalPageProvenance::make(
          prov.page_id,
          prov.deps,
          prov.last_generated_hash,
          None,
          prov.generation_fingerprint,
          prov.status_token,
          prov.source_commit,
        ),
      )
    } else {
      adjusted.push(
        @usecases.IncrementalPageProvenance::make(
          prov.page_id,
          prov.deps,
          prov.last_generated_hash,
          prov.current_content_hash,
          prov.generation_fingerprint,
          "pending",
          prov.source_commit,
        ),
      )
    }
  }
  let services = inc_services(inc_git("export const a = 1;\n"), [
    model_resp("# A\n\nbody"),
    model_resp("# B\n\nbody"),
  ])
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    adjusted,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "recovery update",
  )
  assert_true(
    @spi.RecordingModelProvider::recorded_count(services.model) == 2,
    msg="the missing artifact and the pending page are both regenerated",
  )
  assert_true(report.regenerated.length() == 2, msg="two pages regenerated")
}

///|
test "incremental update regenerates a newly planned page and carries the rest" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  // A new package appears: a new file plus a new manifest, so the plan grows.
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.ts",
      content: @encoding/utf8.encode("export const a = 1;\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.ts",
      content: @encoding/utf8.encode("export const b = 2;\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/c/package.json",
      content: @encoding/utf8.encode("{\"name\":\"c\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/c/src/c.ts",
      content: @encoding/utf8.encode("export const c = 3;\n").to_array(),
    },
  ]
  let git = match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("fixture git: " + e.message())
  }
  let services = inc_services(git, [model_resp("# C\n\nnew page")])
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "new page update",
  )
  assert_true(
    @spi.RecordingModelProvider::recorded_count(services.model) == 1,
    msg="only the new page is generated",
  )
  assert_true(
    report.regenerated[0].page_id == "packages/c",
    msg="the newly planned page is the regenerated one",
  )
  let mut preserved_dump = ""
  for id in report.preserved {
    preserved_dump = preserved_dump + id + "|"
  }
  let mut invalidated_dump = ""
  for inv in report.change_report.invalidations() {
    invalidated_dump = invalidated_dump + inv.page_id() + "|"
  }
  assert_true(
    report.preserved.length() == 2,
    msg="the two unchanged pages are carried forward; preserved=" +
      preserved_dump +
      " invalidations=" +
      invalidated_dump,
  )
}

///|
test "incremental update withholds unsafe model output (task-1 gate)" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  let unsafe_body = "<html><body><script>alert(1)</script></body></html>"
  let services = inc_services(inc_git("export const a = 2;\n"), [
    model_resp(unsafe_body),
    model_resp("# B\n\nbody"),
  ])
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "unsafe update output",
  )
  let mut withheld = false
  for page in report.regenerated {
    if !page.success {
      withheld = true
      assert_true(
        page.markdown.contains("output withheld: unsafe-markup"),
        msg="the incremental path applies the same pre-publish gate",
      )
      assert_true(
        !page.markdown.contains(unsafe_body),
        msg="raw unsafe body is never published",
      )
    }
  }
  assert_true(withheld, msg="the unsafe page is withheld, not published")
  assert_true(report.partial, msg="a withheld page makes the run partial")
}

///|
test "incremental update detects an added file as added and invalidates its page" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  // A file appears in package a without changing any recorded dependency.
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.ts",
      content: @encoding/utf8.encode("export const a = 1;\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/added.ts",
      content: @encoding/utf8.encode("export const added = 4;\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.ts",
      content: @encoding/utf8.encode("export const b = 2;\n").to_array(),
    },
  ]
  let git = match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("fixture git: " + e.message())
  }
  let services = inc_services(git, [model_resp("# A\n\nbody")])
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "added-file update",
  )
  assert_true(
    report.change_report.change_set().added_count() == 1,
    msg="the added file is detected through the manifest comparison",
  )
  assert_true(
    @spi.RecordingModelProvider::recorded_count(services.model) == 1,
    msg="the owning page is regenerated",
  )
  assert_true(
    report.regenerated[0].page_id == "packages/a",
    msg="the page owning the new file is the affected one",
  )
}

///|
test "incremental update surfaces sensitive-scan findings in its warnings" {
  // A .mbt evidence file is used because the offline fake populates a language
  // only for .mbt/.md files; the scan itself is content based.
  let files_v1 : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.mbt",
      content: @encoding/utf8.encode("pub fn a() -> Int { 1 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.mbt",
      content: @encoding/utf8.encode("pub fn b() -> Int { 2 }\n").to_array(),
    },
  ]
  let git_v1 = match @spi.FakeGitAccess::make(files_v1, None, None) {
    Ok(git) => git
    Err(e) => abort("fixture git: " + e.message())
  }
  let prev_services = inc_services(git_v1, [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  // The packages/a page gains a secret-bearing evidence file, so it is
  // invalidated and its page-scoped pre-send scan must report the finding.
  let files_v2 : Array[@spi.FakeFile] = []
  for file in files_v1 {
    files_v2.push(file)
  }
  files_v2.push(@spi.FakeFile::{
    path: "packages/a/src/config.mbt",
    content: @encoding/utf8.encode(
      "// deployment\nDB_PASSWORD=abcd1234efgh5678\n",
    ).to_array(),
  })
  let git_v2 = match @spi.FakeGitAccess::make(files_v2, None, None) {
    Ok(git) => git
    Err(e) => abort("fixture git: " + e.message())
  }
  let services = inc_services(git_v2, [model_resp("# A\n\nbody")])
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "sensitive update",
  )
  let mut found = false
  for warning in report.warnings {
    if warning.contains("dotenv_field") {
      found = true
    }
    assert_true(
      !warning.contains("abcd1234efgh5678"),
      msg="the warning never echoes the secret: " + warning,
    )
  }
  assert_true(
    found,
    msg="the page-scoped pre-send scan findings reach the update warnings",
  )
  // The secret must also never reach the model request.
  for request in @spi.RecordingModelProvider::recorded_requests(services.model) {
    for message in request.messages() {
      assert_true(
        !message.content().contains("abcd1234efgh5678"),
        msg="the request must not carry the secret",
      )
    }
  }
}

///|
test "incremental update reports an orphan and drops it from the new state" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  // packages/b disappears: its page is no longer planned.
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.ts",
      content: @encoding/utf8.encode("export const a = 1;\n").to_array(),
    },
  ]
  let git = match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("fixture git: " + e.message())
  }
  let services = inc_services(git, [])
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "orphan update",
  )
  assert_true(
    @spi.RecordingModelProvider::recorded_count(services.model) == 0,
    msg="dropping a page is not a generation task",
  )
  assert_true(
    report.orphans.length() == 1 && report.orphans[0] == "packages/b",
    msg="the disappeared page is reported as an orphan",
  )
  assert_true(!report.no_change, msg="a page-set change is not no_change")
  let mut still_recorded = false
  for outcome in report.page_outcomes {
    if outcome.page_id == "packages/b" {
      still_recorded = true
    }
  }
  assert_true(
    !still_recorded,
    msg="an orphan is not recorded in the next state's page map",
  )
}
