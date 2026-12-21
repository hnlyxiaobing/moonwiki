// Regression tests for root-package page-id canonicalization (task-15).
//
// A repository whose manifest sits at the repository root is one graph package
// with the empty package path (`@graph.PackagePath` root). The use-case layer
// used to emit that empty string as the outward page id, so
// `core:reporting PageReport::make` rejected the run (`field must not be
// empty: pages.planned`) before any artifact was written — `mw generate`
// exited 8 for the common root-manifest layout.
//
// Offline only: the same spi Recording/Replay fakes as the other usecases L0
// tests, no network, no real model, no clock.

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
/// UTF-8 bytes for a `FakeFile` payload. The usecases package imports
/// `moonbitlang/core/encoding/utf8`, so the blackbox test target can encode
/// fixture text without pulling in another dependency.
fn page_id_utf8(text : String) -> Array[Byte] {
  @encoding/utf8.encode(text).to_array()
}

///|
/// A repository whose only manifest (`moon.mod.json`) sits at the repository
/// root, plus a README and one source file. `core:graph` recognizes exactly one
/// package with the empty root path, which is the layout almost every real
/// repository has.
fn page_id_root_manifest_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "moon.mod.json",
      content: page_id_utf8("{\"name\": \"rootpkg\", \"version\": \"0.1.0\"}\n"),
    },
    @spi.FakeFile::{
      path: "README.md",
      content: page_id_utf8("# Root package\n\nBody."),
    },
    @spi.FakeFile::{
      path: "src/main.mbt",
      content: page_id_utf8("fn main {\n  ()\n}\n"),
    },
  ]
  must_spi(@spi.FakeGitAccess::make(files, None, None), "root manifest git")
}

///|
/// Services for the root-manifest fixture, with a one-response model script
/// (the fixture plans exactly one root page).
fn page_id_root_manifest_services() -> (
  @spi.FakeGitAccess,
  CompatModel,
  @spi.RecordingEmbeddingProvider,
  @spi.RecordingProgressSink,
) {
  let git = page_id_root_manifest_git()
  let model = CompatModel::make(model_caps(), [
    model_resp("# Root package\n\nbody"),
  ])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  (git, model, embedding, progress)
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

///|
test "generate root-manifest repository uses canonical overview page id" {
  let (git, model, embedding, progress) = page_id_root_manifest_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let cancel = @spi.FakeCancellationToken::make()
  let report = must(
    @usecases.generate(services, base_options(), cancel),
    "root-manifest generate must succeed",
  )
  // The graph must yield exactly the single root package (""), otherwise this
  // fixture would no longer exercise the defect.
  assert_true(report.plan.pages().length() == 1, msg="one root plan page")
  assert_true(
    report.plan.pages()[0].package_root().to_string() == "",
    msg="fixture plans the empty root package",
  )

  let rendered = match report.report {
    Some(r) => r
    None => abort("root-manifest generate must produce a report")
  }
  let planned = rendered.pages().planned()
  assert_true(planned.length() == 1, msg="planned list has one canonical id")
  assert_true(planned[0] == "overview", msg="planned root id is overview")

  let written = rendered.pages().written()
  assert_true(written.length() == 1, msg="written list has one canonical id")
  assert_true(written[0] == "overview", msg="written root id is overview")

  assert_true(report.pages.length() == 1, msg="one root page generated")
  let page = report.pages[0]
  assert_true(page.success, msg="root page generated successfully")
  assert_true(page.page_id == "overview", msg="outward page id is canonical")
  assert_true(
    page.package_root == "",
    msg="package_root keeps the raw empty root for request/node/context use",
  )
  assert_true(
    report.publish_phase == @runner.PublishPhase::StateCommitted,
    msg="clean root-manifest run commits state",
  )
  let evidence = rendered.pages().evidence()
  assert_true(evidence.length() == 1, msg="one evidence record")
  let entry = evidence[0]
  assert_true(entry.page_id() == "overview", msg="evidence page id")
  assert_true(entry.top_k() == 32, msg="architecture page top_k budget")
  assert_true(
    entry.budget_chars() == 48000,
    msg="architecture page char budget",
  )
  assert_true(
    entry.evidence_ids().length() >= 2,
    msg="root evidence cites README and the src file",
  )
  assert_true(
    rendered.tool_version() == "moonwiki 0.1.7",
    msg="report records the CLI tool version",
  )
  assert_true(page.references_checked, msg="references were machine-checked")
  assert_true(page.frontmatter_checked, msg="frontmatter was checked")
  assert_true(page.contract_checked, msg="page contract was checked")
  assert_true(page.links_checked, msg="links were checked")
  assert_true(page.mermaid_checked, msg="mermaid was checked")
  assert_true(rendered.commit() == None, msg="local directory has no commit")
  assert_true(
    rendered.commit_reason() == Some("local-directory-no-commit"),
    msg="missing commit reason is explicit",
  )
  let validation = rendered.validation()
  assert_true(
    !validation.is_not_run(@reporting.ValidationCategory::References),
    msg="PageJson page verified references",
  )
  assert_true(
    !validation.is_not_run(@reporting.ValidationCategory::Mermaid),
    msg="mermaid checked",
  )
  assert_true(
    !validation.is_not_run(@reporting.ValidationCategory::Frontmatter),
    msg="frontmatter validation ran",
  )
  assert_true(
    !validation.is_not_run(@reporting.ValidationCategory::Links),
    msg="links were checked",
  )
  assert_true(
    !validation.is_not_run(@reporting.ValidationCategory::Contract),
    msg="page contract validation ran",
  )
  assert_true(
    validation.not_run().length() == 0,
    msg="successful PageJson page reports no not_run families",
  )
  assert_true(
    rendered.to_json().contains("\"not_run\":[]"),
    msg="report JSON carries an empty not_run list",
  )
}

///|
test "generate non-root pages keep their raw package path as page id" {
  let (git, model, embedding, progress) = make_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let cancel = @spi.FakeCancellationToken::make()
  let report = must(@usecases.generate(services, base_options(), cancel), "ok")
  assert_true(
    report.pages.length() >= 1,
    msg="non-root fixture generated pages",
  )
  for page in report.pages {
    // Canonicalization is the identity for every non-root package: the fix
    // must not rewrite existing page ids.
    assert_true(
      page.page_id == page.package_root,
      msg="non-root page id equals its package path",
    )
    assert_true(page.page_id.length() > 0, msg="non-root page id is non-blank")
  }
  let rendered = match report.report {
    Some(r) => r
    None => abort("non-root generate must produce a report")
  }
  for id in rendered.pages().planned() {
    assert_true(id.length() > 0, msg="non-root planned ids are non-blank")
  }
}
