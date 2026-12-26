///|
fn[T] must_change(r : Result[T, @change.ChangeError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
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
fn prev_via_dry_run(
  services : @usecases.Services[
    @spi.FakeGitAccess,
    CompatModel,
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
  assert_true(
    model.recorded_count() == 1,
    msg="compare hint does not change the authority result",
  )
  assert_true(
    report.regenerated.length() == 1,
    msg="one page regenerated with compare hint",
  )
}

///|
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
    let fingerprint = @usecases.page_generation_fingerprint_for(
      report.output_format,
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
fn inc_git(a_content : String) -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.mbt",
      content: @encoding/utf8.encode(a_content).to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.mbt",
      content: @encoding/utf8.encode("export const b = 2;\n").to_array(),
    },
  ]
  match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("fixture git: " + e.message())
  }
}

///|
fn inc_services(
  git : @spi.FakeGitAccess,
  script : Array[@spi.ModelResponse],
) -> @usecases.Services[
  @spi.FakeGitAccess,
  CompatModel,
  @spi.RecordingEmbeddingProvider,
  @spi.RecordingProgressSink,
] {
  @usecases.Services::make(
    git,
    CompatModel::make(model_caps(), script),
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
    services.model.recorded_count() == 0,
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
    services.model.recorded_count() == 1,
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
    services.model.recorded_count() == 0,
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
    forced_services.model.recorded_count() == 2,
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
    services.model.recorded_count() == 2,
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
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.mbt",
      content: @encoding/utf8.encode("export const a = 1;\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.mbt",
      content: @encoding/utf8.encode("export const b = 2;\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/c/package.json",
      content: @encoding/utf8.encode("{\"name\":\"c\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/c/src/c.mbt",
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
    services.model.recorded_count() == 1,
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
test "incremental update withholds a page whose rendered citation audit fails (task-1 gate)" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "prev dry-run",
  )
  let provenance = provenance_from_plan(prev, "h-generated", "h-generated")
  let leak_blocks : Array[String] = [
    legacy_block_paragraph(
      "本页正文包含裸锚点 #L1，增量门禁必须扣留。",
    ),
  ]
  let services = @usecases.Services::make(
    inc_git("export const a = 2;\n"),
    LegacyBlocksModel::make_first_only(model_caps(), leak_blocks),
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "audit-failed update output",
  )
  assert_true(report.partial, msg="a withheld page makes the run partial")
  assert_true(
    has_warning(report, "output withheld (validation-failed)"),
    msg="the incremental gate reports validation-failed: " +
      report.warnings.join(" | "),
  )
  let mut withheld = false
  for page in report.regenerated {
    if !page.success {
      withheld = true
      assert_true(
        page.markdown ==
        "<!-- generation failed: output withheld: validation-failed -->",
        msg="the incremental path applies the same pre-publish gate: " +
          page.markdown,
      )
      assert_true(
        !page.markdown.contains("裸锚点"),
        msg="raw unsafe body is never published",
      )
      assert_true(!page.validation_ok, msg="withheld page is not validation_ok")
      assert_true(
        page.references_checked,
        msg="references (incl. audit) ran before withholding",
      )
      assert_true(page.contract_checked, msg="contract ran before withholding")
      assert_true(page.ir_json is None, msg="withheld page keeps no IR sidecar")
      let mut saw_audit = false
      for item in page.validation_items {
        if item.category() == @reporting.ValidationCategory::References &&
          item.code() == "citation_id_leaked" &&
          item.severity() == @reporting.ValidationSeverity::Error {
          saw_audit = true
        }
      }
      assert_true(
        saw_audit,
        msg="citation_id_leaked is preserved in validation_items",
      )
    }
  }
  assert_true(withheld, msg="the unsafe page is withheld, not published")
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
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.mbt",
      content: @encoding/utf8.encode("export const a = 1;\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/added.mbt",
      content: @encoding/utf8.encode("export const added = 4;\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.mbt",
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
    services.model.recorded_count() == 1,
    msg="the owning page is regenerated",
  )
  assert_true(
    report.regenerated[0].page_id == "packages/a",
    msg="the page owning the new file is the affected one",
  )
}

///|
test "incremental update aggregates sensitive-scan findings in its report" {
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
    assert_true(
      !warning.contains("sensitive kind="),
      msg="warnings stay free of per-finding sensitive lines: " + warning,
    )
    assert_true(
      !warning.contains("abcd1234efgh5678"),
      msg="the warning never echoes the secret: " + warning,
    )
  }
  match report.report {
    None => abort("expected a rendered report")
    Some(rendered) =>
      match rendered.sensitive_scan() {
        None => abort("expected the sensitive_scan aggregate")
        Some(summary) => {
          assert_true(summary.total() == 1, msg="aggregate counts the finding")
          for kv in summary.by_kind() {
            if kv.0 == "dotenv_field" {
              found = true
            }
          }
          assert_true(found, msg="the aggregate records the finding category")
        }
      }
  }
  for request in services.model.recorded_requests() {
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
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.mbt",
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
    services.model.recorded_count() == 0,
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

///|
fn matrix_packages() -> Array[String] {
  ["packages/a", "packages/b", "packages/c", "packages/d", "packages/e"]
}

///|
fn matrix_source(index : Int32, variant : Int32) -> String {
  "pub fn f" + index.to_string() + "() -> Int { " + variant.to_string() + " }\n"
}

///|
fn matrix_git(
  changed : Array[(String, Int32)],
  compare~ : @spi.ChangeCandidates? = None,
) -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = []
  for package_root in matrix_packages() {
    files.push(@spi.FakeFile::{
      path: package_root + "/package.json",
      content: @encoding/utf8.encode("{\"name\":\"" + package_root + "\"}").to_array(),
    })
    let mut index = 0
    while index < 19 {
      let mut variant = 1
      for (changed_root, changed_index) in changed {
        if changed_root == package_root && changed_index == index {
          variant = 2
        }
      }
      files.push(@spi.FakeFile::{
        path: package_root + "/src/f" + index.to_string() + ".mbt",
        content: @encoding/utf8.encode(matrix_source(index, variant)).to_array(),
      })
      index = index + 1
    }
  }
  match @spi.FakeGitAccess::make(files, compare, None) {
    Ok(git) => git
    Err(e) => abort("matrix fixture git: " + e.message())
  }
}

///|
fn matrix_spread_changes(per_package : Int32) -> Array[(String, Int32)] {
  let out : Array[(String, Int32)] = []
  for package_root in matrix_packages() {
    let mut index = 0
    while index < per_package {
      out.push((package_root, index))
      index = index + 1
    }
  }
  out
}

///|
fn matrix_baseline(git : @spi.FakeGitAccess) -> @usecases.GenerateReport {
  let services = inc_services(git, [])
  let cancel = @spi.FakeCancellationToken::make()
  must(
    @usecases.generate(services, with_dry_run(base_options()), cancel),
    "matrix baseline dry run",
  )
}

///|
fn matrix_run_with(
  git : @spi.FakeGitAccess,
  provenance : Array[@usecases.IncrementalPageProvenance],
  previous_plan_hash : String?,
  force~ : Bool = false,
) -> (CompatModel, @usecases.IncrementalUpdateReport) {
  let services = inc_services(git, [
    model_resp("# Page a\n\nbody a"),
    model_resp("# Page b\n\nbody b"),
    model_resp("# Page c\n\nbody c"),
    model_resp("# Page d\n\nbody d"),
    model_resp("# Page e\n\nbody e"),
  ])
  let cancel = @spi.FakeCancellationToken::make()
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    previous_plan_hash,
    true,
    force,
  )
  let report = must(
    @usecases.update_incremental(services, options, cancel),
    "matrix incremental update",
  )
  (services.model, report)
}

///|
fn matrix_run(
  baseline : @usecases.GenerateReport,
  changed : Array[(String, Int32)],
  compare~ : @spi.ChangeCandidates? = None,
  force~ : Bool = false,
) -> (CompatModel, @usecases.IncrementalUpdateReport) {
  matrix_run_with(
    matrix_git(changed, compare~),
    provenance_from_plan(baseline, "h-generated", "h-generated"),
    Some(@usecases.plan_structural_hash(baseline.plan)),
    force~,
  )
}

///|
fn regenerated_ids(report : @usecases.IncrementalUpdateReport) -> Array[String] {
  let out : Array[String] = []
  for page in report.regenerated {
    if page.success {
      out.push(page.page_id)
    }
  }
  out
}

///|
fn assert_page_set(
  actual : Array[String],
  expected : Array[String],
  what : String,
) -> Unit raise {
  assert_true(
    actual.length() == expected.length(),
    msg=what +
      " count mismatch: " +
      actual.length().to_string() +
      " vs " +
      expected.length().to_string(),
  )
  for wanted in expected {
    let mut found = false
    for value in actual {
      if value == wanted {
        found = true
      }
    }
    assert_true(found, msg=what + " is missing " + wanted)
  }
}

///|
fn matrix_outcome(
  report : @usecases.IncrementalUpdateReport,
  page_id : String,
) -> @usecases.UpdatePageOutcome? {
  for outcome in report.page_outcomes {
    if outcome.page_id == page_id {
      return Some(outcome)
    }
  }
  None
}

///|
fn assert_outcomes_match_plan(
  report : @usecases.IncrementalUpdateReport,
  expected_pages : Int32,
) -> Unit raise {
  assert_true(
    report.included.length() == expected_pages,
    msg="plan page count: " + report.included.length().to_string(),
  )
  assert_true(
    report.page_outcomes.length() == expected_pages,
    msg="one outcome per included page: " +
      report.page_outcomes.length().to_string(),
  )
  for page in report.plan.pages() {
    if !page.included() {
      continue
    }
    let root = page.package_root().to_string()
    let page_id = @usecases.canonical_page_id(root)
    let outcome = match matrix_outcome(report, page_id) {
      Some(value) => value
      None => abort("missing outcome for page " + page_id)
    }
    let deps = @usecases.page_dependency_files(report.snapshot, root)
    let prim : Array[(String, String)] = []
    for (path, hash) in deps {
      prim.push((path.to_string(), hash))
    }
    let fingerprint = @usecases.page_generation_fingerprint_for(
      report.output_format,
      "model-x",
      "provider-x",
      "en",
      page_id,
      @usecases.page_kind_token(page.page_kind()),
      page.include_reason(),
      prim,
    )
    match outcome.generation_fingerprint {
      Some(recorded) =>
        assert_true(
          recorded == fingerprint,
          msg="state fingerprint for " + page_id + " matches the current plan",
        )
      None => abort("outcome without a generation fingerprint: " + page_id)
    }
    assert_true(
      outcome.status_token == "generated",
      msg="a clean matrix run records every page as generated: " +
        page_id +
        " -> " +
        outcome.status_token,
    )
    assert_true(
      outcome.deps.length() == prim.length(),
      msg="state dependency count for " + page_id,
    )
  }
}

///|
test "change matrix 0%: an unchanged tree is a zero-model no-op that preserves every page" {
  let baseline = matrix_baseline(matrix_git([]))
  assert_true(
    baseline.plan.included_count() == 5,
    msg="fixture plans five package pages, got " +
      baseline.plan.included_count().to_string(),
  )
  let (model, report) = matrix_run(baseline, [])
  assert_true(
    model.recorded_count() == 0,
    msg="0% change: zero generation model calls",
  )
  assert_true(report.no_change, msg="0% change: strict no-change run")
  assert_true(report.regenerated.length() == 0, msg="nothing regenerated")
  assert_true(
    report.preserved.length() == 5,
    msg="all five pages carried forward",
  )
  assert_true(
    report.orphans.length() == 0,
    msg="no orphan on an unchanged tree",
  )
  assert_true(
    report.publish_phase == @runner.PublishPhase::Idle,
    msg="no-change never advances the publish transaction",
  )
  assert_outcomes_match_plan(report, 5)
}

///|
test "change matrix 1%: one changed file of 100 regenerates only its page" {
  let baseline = matrix_baseline(matrix_git([]))
  let (model, report) = matrix_run(baseline, [("packages/a", 0)])
  assert_true(
    model.recorded_count() == 1,
    msg="1% change: exactly one model call",
  )
  assert_page_set(regenerated_ids(report), ["packages/a"], "1% regenerated")
  assert_page_set(
    report.preserved,
    ["packages/b", "packages/c", "packages/d", "packages/e"],
    "1% preserved",
  )
  let changes = report.change_report.change_set()
  assert_true(changes.modified_count() == 1, msg="1%: one modified file")
  assert_true(changes.added_count() == 0, msg="1%: no added file")
  assert_true(changes.removed_count() == 0, msg="1%: no removed file")
  assert_true(!report.no_change, msg="a real change is not a no-change run")
  assert_true(!report.partial, msg="a complete incremental run is not partial")
  assert_true(
    report.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="a complete incremental run commits state",
  )
  assert_outcomes_match_plan(report, 5)
}

///|
test "change matrix 5%: five changed files of 100 regenerate only the two owning pages" {
  let baseline = matrix_baseline(matrix_git([]))
  let (model, report) = matrix_run(baseline, [
    ("packages/a", 0),
    ("packages/a", 1),
    ("packages/a", 2),
    ("packages/b", 0),
    ("packages/b", 1),
  ])
  assert_true(
    model.recorded_count() == 2,
    msg="5% change: two affected pages call the model",
  )
  assert_page_set(
    regenerated_ids(report),
    ["packages/a", "packages/b"],
    "5% regenerated",
  )
  assert_page_set(
    report.preserved,
    ["packages/c", "packages/d", "packages/e"],
    "5% preserved",
  )
  assert_true(
    report.change_report.change_set().modified_count() == 5,
    msg="5%: five modified files",
  )
  assert_outcomes_match_plan(report, 5)
}

///|
test "change matrix 20%: twenty changed files of 100 regenerate every page" {
  let baseline = matrix_baseline(matrix_git([]))
  let changed = matrix_spread_changes(4)
  assert_true(changed.length() == 20, msg="20%: twenty changed files")
  let (model, report) = matrix_run(baseline, changed)
  assert_true(
    model.recorded_count() == 5,
    msg="20% change: every page is recomputed",
  )
  assert_true(report.regenerated.length() == 5, msg="five pages regenerated")
  assert_true(report.preserved.length() == 0, msg="nothing is preserved")
  assert_true(
    report.change_report.change_set().modified_count() == 20,
    msg="20%: twenty modified files",
  )
  assert_outcomes_match_plan(report, 5)
}

///|
test "rename: a moved file invalidates exactly the owning page (add + remove)" {
  let baseline_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let baseline = must(
    @usecases.generate(baseline_services, with_dry_run(base_options()), cancel),
    "rename baseline",
  )
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/renamed.mbt",
      content: @encoding/utf8.encode("export const a = 1;\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.mbt",
      content: @encoding/utf8.encode("export const b = 2;\n").to_array(),
    },
  ]
  let git = match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("rename fixture git: " + e.message())
  }
  let (model, report) = matrix_run_with(
    git,
    provenance_from_plan(baseline, "h-generated", "h-generated"),
    Some(@usecases.plan_structural_hash(baseline.plan)),
  )
  assert_true(
    model.recorded_count() == 1,
    msg="rename: only the owning page calls the model",
  )
  assert_page_set(regenerated_ids(report), ["packages/a"], "rename regenerated")
  assert_page_set(report.preserved, ["packages/b"], "rename preserved")
  let changes = report.change_report.change_set()
  assert_true(changes.added_count() == 1, msg="rename: one added path")
  assert_true(changes.removed_count() == 1, msg="rename: one removed path")
  assert_true(changes.modified_count() == 0, msg="rename: no modified path")
  assert_outcomes_match_plan(report, 2)
}

///|
test "delete: removing a recorded file invalidates the owning page only" {
  let baseline_files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.mbt",
      content: @encoding/utf8.encode("export const a = 1;\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/README.md",
      content: @encoding/utf8.encode("# Package A\n\nDocs for A.\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.mbt",
      content: @encoding/utf8.encode("export const b = 2;\n").to_array(),
    },
  ]
  let baseline_git = match
    @spi.FakeGitAccess::make(baseline_files, None, None) {
    Ok(git) => git
    Err(e) => abort("delete baseline git: " + e.message())
  }
  let baseline_services = inc_services(baseline_git, [])
  let cancel = @spi.FakeCancellationToken::make()
  let baseline = must(
    @usecases.generate(baseline_services, with_dry_run(base_options()), cancel),
    "delete baseline",
  )
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/README.md",
      content: @encoding/utf8.encode("# Package A\n\nDocs for A.\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.mbt",
      content: @encoding/utf8.encode("export const b = 2;\n").to_array(),
    },
  ]
  let git = match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("delete fixture git: " + e.message())
  }
  let (model, report) = matrix_run_with(
    git,
    provenance_from_plan(baseline, "h-generated", "h-generated"),
    Some(@usecases.plan_structural_hash(baseline.plan)),
  )
  assert_true(
    model.recorded_count() == 1,
    msg="delete: the owning page is re-evaluated",
  )
  assert_page_set(regenerated_ids(report), ["packages/a"], "delete regenerated")
  assert_page_set(report.preserved, ["packages/b"], "delete preserved")
  let changes = report.change_report.change_set()
  assert_true(changes.removed_count() == 1, msg="delete: one removed path")
  assert_true(changes.added_count() == 0, msg="delete: no added path")
  assert_outcomes_match_plan(report, 2)
}

///|
test "non-ancestor history: an empty compare hint cannot skip a real change" {
  let baseline = matrix_baseline(matrix_git([]))
  let empty = @spi.ChangeCandidates::{ added: [], removed: [], modified: [], }
  let (model, report) = matrix_run(
    baseline,
    [("packages/a", 0)],
    compare=Some(empty),
  )
  assert_true(
    model.recorded_count() == 1,
    msg="the manifest authority is not overridden by an unusable diff hint",
  )
  assert_page_set(
    regenerated_ids(report),
    ["packages/a"],
    "hint-skipped change",
  )
  assert_outcomes_match_plan(report, 5)
}

///|
test "non-ancestor history: a stale compare hint cannot cause spurious regeneration" {
  let baseline = matrix_baseline(matrix_git([]))
  let stale = @spi.ChangeCandidates::{
    added: [],
    removed: [],
    modified: ["packages/a/src/f0.mbt"],
  }
  let (model, report) = matrix_run(baseline, [], compare=Some(stale))
  assert_true(
    model.recorded_count() == 0,
    msg="an unchanged tree stays a zero-model run even with a stale diff hint",
  )
  assert_true(report.no_change, msg="stale hint does not fake a change")
  assert_outcomes_match_plan(report, 5)
}

///|
test "replaced history: when every recorded dependency changed all pages are re-analysed" {
  let baseline = matrix_baseline(matrix_git([]))
  let changed = matrix_spread_changes(19)
  assert_true(changed.length() == 95, msg="95 changed files")
  let (model, report) = matrix_run(baseline, changed)
  assert_true(
    model.recorded_count() == 5,
    msg="a wholly replaced tree regenerates every page",
  )
  assert_true(
    report.regenerated.length() == 5,
    msg="all five pages regenerated",
  )
  assert_true(report.preserved.length() == 0, msg="no page is skipped")
  assert_true(report.orphans.length() == 0, msg="the page set is unchanged")
  assert_outcomes_match_plan(report, 5)
}

///|
test "recorded source commit is provenance, not an ancestry gate" {
  let baseline = matrix_baseline(matrix_git([]))
  let provenance : Array[@usecases.IncrementalPageProvenance] = []
  for prov in provenance_from_plan(baseline, "h-generated", "h-generated") {
    provenance.push(
      @usecases.IncrementalPageProvenance::make(
        prov.page_id,
        prov.deps,
        prov.last_generated_hash,
        prov.current_content_hash,
        prov.generation_fingerprint,
        prov.status_token,
        Some("deadbeef-not-an-ancestor"),
      ),
    )
  }
  let (model, report) = matrix_run_with(
    matrix_git([("packages/a", 0)]),
    provenance,
    Some(@usecases.plan_structural_hash(baseline.plan)),
  )
  assert_true(
    model.recorded_count() == 1,
    msg="an unresolvable recorded commit does not change the manifest verdict",
  )
  assert_page_set(regenerated_ids(report), ["packages/a"], "commit-agnostic")
  assert_outcomes_match_plan(report, 5)
}

///|
fn provenance_with_manual_edit(
  report : @usecases.GenerateReport,
  page_id : String,
) -> Array[@usecases.IncrementalPageProvenance] {
  let out : Array[@usecases.IncrementalPageProvenance] = []
  for prov in provenance_from_plan(report, "h-generated", "h-generated") {
    if prov.page_id == page_id {
      out.push(
        @usecases.IncrementalPageProvenance::make(
          prov.page_id,
          prov.deps,
          prov.last_generated_hash,
          Some("h-edited"),
          prov.generation_fingerprint,
          prov.status_token,
          prov.source_commit,
        ),
      )
    } else {
      out.push(prov)
    }
  }
  out
}

///|
fn provenance_from_outcomes(
  report : @usecases.IncrementalUpdateReport,
) -> Array[@usecases.IncrementalPageProvenance] {
  let out : Array[@usecases.IncrementalPageProvenance] = []
  for outcome in report.page_outcomes {
    out.push(
      @usecases.IncrementalPageProvenance::make(
        outcome.page_id,
        outcome.deps,
        outcome.last_generated_hash,
        outcome.observed_hash,
        outcome.generation_fingerprint,
        outcome.status_token,
        outcome.source_commit,
      ),
    )
  }
  out
}

///|
fn inc_git_ab(a_content : String, b_content : String) -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.mbt",
      content: @encoding/utf8.encode(a_content).to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.mbt",
      content: @encoding/utf8.encode(b_content).to_array(),
    },
  ]
  match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("fixture git: " + e.message())
  }
}

///|
fn has_warning(
  report : @usecases.IncrementalUpdateReport,
  needle : String,
) -> Bool {
  for warning in report.warnings {
    if warning.contains(needle) {
      return true
    }
  }
  false
}

///|
test "manual-edit matrix: preserve wins over a same-page code change and --force overwrites it" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "manual-edit baseline",
  )
  let provenance = provenance_with_manual_edit(prev, "packages/a")
  let edited_services = inc_services(inc_git("export const a = 9;\n"), [])
  let options = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(edited_services, options, cancel),
    "manual-edit update",
  )
  assert_true(
    edited_services.model.recorded_count() == 0,
    msg="a preserved manual edit never calls the model",
  )
  assert_page_set(report.manual_preserved, ["packages/a"], "manual preserved")
  match report.report {
    None => abort("manual-edit update must render a report")
    Some(rendered) =>
      assert_true(
        rendered
        .to_json()
        .contains("\"manual_edit_preserved\":[\"packages/a\"]"),
        msg="report.json records manual_edit_preserved: " + rendered.to_json(),
      )
  }
  assert_true(
    has_warning(report, "review required"),
    msg="the report requires review: " + report.warnings.length().to_string(),
  )
  let manual = match matrix_outcome(report, "packages/a") {
    Some(value) => value
    None => abort("missing manual-edit outcome")
  }
  assert_true(
    manual.status_token == "pending",
    msg="a preserved manual edit is recorded as pending_regeneration",
  )
  assert_page_set(report.preserved, ["packages/b"], "unrelated page preserved")
  let forced_services = inc_services(inc_git("export const a = 9;\n"), [
    model_resp("# A\n\nforced body"),
  ])
  let forced = must(
    @usecases.update_incremental(
      forced_services,
      @usecases.IncrementalUpdateOptions::make(
        base_options(),
        provenance,
        Some(@usecases.plan_structural_hash(prev.plan)),
        true,
        true,
      ),
      cancel,
    ),
    "forced update",
  )
  assert_true(
    forced_services.model.recorded_count() == 1,
    msg="--force regenerates the manually edited page",
  )
  assert_page_set(regenerated_ids(forced), ["packages/a"], "forced regenerated")
  assert_true(
    forced.manual_preserved.length() == 0,
    msg="--force overwrites instead of preserving",
  )
}

///|
test "manual-edit matrix: a pending preserved page is re-evaluated on the next run" {
  let prev_services = inc_services(inc_git("export const a = 1;\n"), [])
  let cancel = @spi.FakeCancellationToken::make()
  let prev = must(
    @usecases.generate(prev_services, with_dry_run(base_options()), cancel),
    "pending baseline",
  )
  let provenance = provenance_with_manual_edit(prev, "packages/a")
  let services1 = inc_services(
    inc_git_ab("export const a = 1;\n", "export const b = 3;\n"),
    [model_resp("# B\n\nnew body")],
  )
  let options1 = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(prev.plan)),
    true,
    false,
  )
  let first = must(
    @usecases.update_incremental(services1, options1, cancel),
    "first pending update",
  )
  assert_true(
    services1.model.recorded_count() == 1,
    msg="the changing page regenerates while the manual edit is preserved",
  )
  assert_page_set(
    first.manual_preserved,
    ["packages/a"],
    "first manual preserved",
  )
  let services2 = inc_services(
    inc_git_ab("export const a = 1;\n", "export const b = 3;\n"),
    [],
  )
  let options2 = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance_from_outcomes(first),
    Some(@usecases.plan_structural_hash(first.plan)),
    false,
    false,
  )
  let second = must(
    @usecases.update_incremental(services2, options2, cancel),
    "second pending update",
  )
  assert_true(
    services2.model.recorded_count() == 0,
    msg="a still-preserved manual edit still calls no model",
  )
  assert_page_set(
    second.manual_preserved,
    ["packages/a"],
    "second manual preserved",
  )
  assert_true(
    has_warning(second, "review required"),
    msg="the review requirement is repeated on the next run",
  )
  assert_true(
    !second.no_change,
    msg="an unresolved pending page is not no_change",
  )
  let services3 = inc_services(
    inc_git_ab("export const a = 1;\n", "export const b = 3;\n"),
    [model_resp("# A\n\nresolved")],
  )
  let third = must(
    @usecases.update_incremental(
      services3,
      @usecases.IncrementalUpdateOptions::make(
        base_options(),
        provenance_from_outcomes(first),
        Some(@usecases.plan_structural_hash(first.plan)),
        false,
        true,
      ),
      cancel,
    ),
    "resolving update",
  )
  assert_true(
    services3.model.recorded_count() == 1,
    msg="--force resolves the pending manual edit",
  )
  assert_page_set(
    regenerated_ids(third),
    ["packages/a"],
    "resolved regenerated",
  )
  assert_true(
    third.manual_preserved.length() == 0,
    msg="nothing remains preserved after the forced overwrite",
  )
}

///|
struct CompareFailingGit {
  inner : @spi.FakeGitAccess
}

///|
impl @spi.GitAccess for CompareFailingGit with fn[T : @spi.CancellationToken] prepare(
  self : CompareFailingGit,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  cancel : T,
) -> Result[@spi.SnapshotHandle, @spi.SpiError] {
  @spi.FakeGitAccess::prepare(self.inner, source, policy, cancel)
}

///|
impl @spi.GitAccess for CompareFailingGit with fn manifest(
  self : CompareFailingGit,
  snapshot : @spi.SnapshotHandle,
) -> Result[@spi.ManifestStream, @spi.SpiError] {
  @spi.FakeGitAccess::manifest(self.inner, snapshot)
}

///|
impl @spi.GitAccess for CompareFailingGit with fn read(
  self : CompareFailingGit,
  snapshot : @spi.SnapshotHandle,
  path : String,
  byte_limit : Int32,
) -> Result[@spi.ReadOutput, @spi.SpiError] {
  @spi.FakeGitAccess::read(self.inner, snapshot, path, byte_limit)
}

///|
impl @spi.GitAccess for CompareFailingGit with fn compare(
  self : CompareFailingGit,
  previous : @spi.SnapshotHandle,
  current : @spi.SnapshotHandle,
) -> Result[@spi.ChangeCandidates?, @spi.SpiError] {
  ignore(self)
  ignore(previous)
  ignore(current)
  Err(@spi.SpiError::Provider("compare unavailable in this test"))
}

///|
impl @spi.GitAccess for CompareFailingGit with fn churn(
  self : CompareFailingGit,
  snapshot : @spi.SnapshotHandle,
  window : String,
) -> Result[@spi.ChurnData?, @spi.SpiError] {
  @spi.FakeGitAccess::churn(self.inner, snapshot, window)
}

///|
test "update degrades a failing compare hint to a warning" {
  let (git, model, embedding, progress) = make_services()
  let fake_services = @usecases.Services::make(git, model, embedding, progress)
  let (prev_snapshot, roots) = prev_via_dry_run(fake_services)
  if roots.length() == 0 {
    abort("fixture must plan at least one page")
  }
  let cancel = @spi.FakeCancellationToken::make()
  let prev_handle = must_spi(
    @spi.FakeGitAccess::prepare(
      git,
      base_options().source,
      base_options().inventory_policy,
      cancel,
    ),
    "prev prepare",
  )
  let wrapped = CompareFailingGit::{ inner: git, }
  let services = @usecases.Services::make(wrapped, model, embedding, progress)
  let target = roots[0]
  let opts = @usecases.UpdateOptions::make(base_options(), prev_snapshot, [
    fingerprint_changed_page(target),
  ]).with_previous_handle(prev_handle)
  let report = must(@usecases.update(services, opts, cancel), "update degrades")
  let mut warned = false
  for warning in report.warnings {
    if warning.contains("git compare hint unavailable") {
      warned = true
    }
  }
  assert_true(warned, msg="the degraded hint is reported as a warning")
  assert_true(
    report.regenerated.length() == 1,
    msg="the manifest authority still regenerates the invalidated page",
  )
  assert_true(
    model.recorded_count() == 1,
    msg="exactly one model call for the invalidated page",
  )
}
