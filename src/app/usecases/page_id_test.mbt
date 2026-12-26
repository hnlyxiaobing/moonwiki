///|
fn page_id_utf8(text : String) -> Array[Byte] {
  @encoding/utf8.encode(text).to_array()
}

///|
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

///|
test "generate root-manifest repository uses canonical overview page id" {
  let (git, model, embedding, progress) = page_id_root_manifest_services()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let cancel = @spi.FakeCancellationToken::make()
  let report = must(
    @usecases.generate(services, base_options(), cancel),
    "root-manifest generate must succeed",
  )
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
