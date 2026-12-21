// ADR-008 C2 / ADR-014 system-diagram regression tests for app:usecases.
//
// The system dependency/file diagram is constructed deterministically from the
// package graph and repository chunks, its real evidence anchors enter the page
// evidence pool, and the template injects it into the anchored required
// section. Model diagrams remain supplementary; every rendered citation is
// audited by ADR-010 like any other evidence-bearing block.

///|
fn sd_has_id(ids : Array[String], prefix : String) -> Bool {
  for id in ids {
    if id.has_prefix(prefix) {
      return true
    }
  }
  false
}

///|
fn sd_find_page(
  pages : Array[@usecases.GeneratedPage],
  root : String,
) -> @usecases.GeneratedPage? {
  for page in pages {
    if page.package_root == root {
      return Some(page)
    }
  }
  None
}

///|
/// Two-package fixture with a real manifest dependency `packages/a -> packages/b`
/// (ADR-014 C2 edge anchoring).
fn sd_dep_git() -> @spi.FakeGitAccess {
  gen_git([
    gen_file(
      "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
    ),
    // The source chunk references package b. ADR-019 C0: empty-language
    // FakeGit entries are now chunked (as `text`) instead of being dropped, so
    // the manifest `package.json` is also a real evidence anchor; the
    // architecture edge anchors on the manifest chunk when available.
    gen_file(
      "packages/a/src/a.mbt", "import { \"b\" @b }\nexport const a = 1;\n",
    ),
    gen_file("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
    gen_file("packages/b/src/b.mbt", "export const b = 2;\n"),
  ])
}

///|
test "generate injects evidence-backed architecture and module system diagrams" {
  // ADR-014 C2: Architecture renders only the dependency edge anchored by a
  // real manifest/source-file chunk (`packages/a/src/a.mbt`); Module renders
  // its file diagram grounded in first-line chunks. Both diagrams land in their
  // anchored required section and their evidence ids enter the page pool.
  let model = CompatModel::make(model_caps(), [
    model_resp("# Module B\n\nProvides beta.\n"),
    model_resp("# Architecture A\n\nDepends on beta.\n"),
  ])
  let services = @usecases.Services::make(
    sd_dep_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "system diagram generate",
  )
  assert_true(report.pages.length() == 2, msg="two package pages")
  let arch = match sd_find_page(report.pages, "packages/a") {
    Some(page) => page
    None => abort("architecture page missing")
  }
  let module_page = match sd_find_page(report.pages, "packages/b") {
    Some(page) => page
    None => abort("module page missing")
  }
  assert_true(
    arch.success,
    msg="architecture page succeeds through the audit: " + arch.markdown,
  )
  assert_true(
    module_page.success,
    msg="module page succeeds through the audit: " + module_page.markdown,
  )
  let arch_anchor = "## 架构概览\n\n```mermaid\nflowchart TD\n" +
    "N0[\"packages/a\"]\n" +
    "N1[\"packages/b\"]\n" +
    "N0 --> N1\n```"
  assert_true(
    arch.markdown.contains(arch_anchor),
    msg="architecture system diagram is the first block of 架构概览: " +
      arch.markdown,
  )
  // ADR-019 C0 fixture migration: `package.json` chunks are no longer
  // dropped, and ADR-014 anchors the dependency edge on the manifest chunk's
  // import line range (a real snapshot coordinate).
  assert_true(
    arch.markdown.contains("**图表来源**：[packages/a/package.json:L1-"),
    msg="architecture edge cites the real manifest chunk: " + arch.markdown,
  )
  assert_true(
    sd_has_id(arch.evidence_ids, "packages/a/package.json#L"),
    msg="architecture page evidence pool contains the edge anchor",
  )
  assert_true(
    module_page.markdown.contains(
      "## 定位与职责\n\n```mermaid\nflowchart LR\n",
    ),
    msg="module system diagram is the first block of 定位与职责: " +
      module_page.markdown,
  )
  assert_true(
    module_page.markdown.contains("**图表来源**：[packages/b/"),
    msg="module file diagram cites real package chunks: " + module_page.markdown,
  )
  assert_true(
    sd_has_id(module_page.evidence_ids, "packages/b/"),
    msg="module page evidence pool contains system diagram anchors",
  )
  let rendered = match report.report {
    Some(r) => r
    None => abort("report missing")
  }
  assert_true(
    rendered.to_json().contains("packages/a/package.json#L"),
    msg="report records the real anchored evidence id (ADR-019 C0 manifest chunk)",
  )
  assert_true(
    rendered.to_json().contains("\"not_run\":[]"),
    msg="all validation families ran on the rendered pages",
  )
  // Prompt declaration (ADR-014).
  let mut arch_prompt = ""
  for request in model.recorded_requests() {
    let user = request.messages()[1].content()
    if user.contains("Page kind: Architecture") {
      arch_prompt = user
    }
  }
  assert_true(
    arch_prompt.contains("The system injects the main system diagram"),
    msg="prompt declares the system-injected main diagram",
  )
  // ADR-024: the prompt now localizes section names for the page language;
  // this fixture uses `lang="en"`, so the anchored-section list is English
  // (validation still accepts both languages' canonical titles).
  let arch_title = @document.DocKind::Architecture.required_sections_for_language(
      "en",
    )[0]
  let module_title = @document.DocKind::Module.required_sections_for_language(
      "en",
    )[0]
  let flow_title = @document.DocKind::Flow.required_sections_for_language("en")[0]
  let api_title = @document.DocKind::Api.required_sections_for_language("en")[0]
  assert_true(
    arch_prompt.contains(
      "Architecture -> " +
      arch_title +
      ", Module/Layer -> " +
      module_title +
      ", Flow -> " +
      flow_title +
      ", Api -> " +
      api_title,
    ),
    msg="prompt names every anchored section",
  )
  assert_true(
    arch_prompt.contains("Do not redraw the main system diagram"),
    msg="prompt forbids duplicating the main diagram",
  )
  assert_true(
    arch_prompt.contains(
      "Every supplementary mermaid block must carry at least one evidence_id",
    ),
    msg="prompt requires supplementary diagram evidence",
  )
  assert_true(
    arch_prompt.contains(
      "The anchored section \"" +
      arch_title +
      "\" must contain at least one Mermaid diagram with at least one evidence_id",
    ),
    msg="prompt declares the Architecture anchor diagram rule",
  )
}

///|
test "update and incremental update inject the system diagram the same way" {
  let cancel = @spi.FakeCancellationToken::make()
  // Full update: invalidate only the architecture page.
  let model = CompatModel::make(model_caps(), [
    model_resp("# Architecture A\n\nUpdated.\n"),
  ])
  let services = @usecases.Services::make(
    sd_dep_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let (prev_snapshot, _roots) = prev_via_dry_run(services)
  let update_opts = @usecases.UpdateOptions::make(
    base_options(),
    prev_snapshot,
    [fingerprint_changed_page("packages/a")],
  )
  let report = must(
    @usecases.update(services, update_opts, cancel),
    "system diagram update",
  )
  let arch = match sd_find_page(report.regenerated, "packages/a") {
    Some(page) => page
    None => abort("architecture page not regenerated")
  }
  assert_true(
    arch.success &&
    arch.markdown.contains("## 架构概览\n\n```mermaid\nflowchart TD\n"),
    msg="full update injects the system diagram: " + arch.markdown,
  )
  // Incremental update: stale provenance regenerates both pages.
  let baseline_model = CompatModel::make(model_caps(), [
    model_resp("# Module B\n\nProvides beta.\n"),
    model_resp("# Architecture A\n\nDepends on beta.\n"),
  ])
  let baseline_services = @usecases.Services::make(
    sd_dep_git(),
    baseline_model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let baseline = must(
    @usecases.generate(baseline_services, base_options(), cancel),
    "system diagram baseline",
  )
  let provenance = ca_provenance(
    baseline, "h-same", "h-same", "page-json@1+citation-render@1:legacy",
  )
  let inc_model = CompatModel::make(model_caps(), [
    model_resp("# Module B\n\nProvides beta.\n"),
    model_resp("# Architecture A\n\nDepends on beta.\n"),
  ])
  let inc_services = @usecases.Services::make(
    sd_dep_git(),
    inc_model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let inc_opts = @usecases.IncrementalUpdateOptions::make(
    base_options(),
    provenance,
    Some(@usecases.plan_structural_hash(baseline.plan)),
    true,
    false,
  )
  let inc_report = must(
    @usecases.update_incremental(inc_services, inc_opts, cancel),
    "system diagram incremental update",
  )
  let inc_arch = match sd_find_page(inc_report.regenerated, "packages/a") {
    Some(page) => page
    None => abort("architecture page not regenerated incrementally")
  }
  assert_true(
    inc_arch.success &&
    inc_arch.markdown.contains("## 架构概览\n\n```mermaid\nflowchart TD\n"),
    msg="incremental update injects the system diagram: " + inc_arch.markdown,
  )
}

///|
test "architecture without an injectable system diagram is withheld with the contract diagnostic" {
  // ADR-014 C2: when the anchored system diagram cannot be injected (its
  // first-line anchor chunk is a skipped private-key block), the template adds
  // no system diagram; the Architecture page is withheld as validation-failed
  // with the stable `contract_missing_system_diagram` diagnostic.
  let git = gen_git([
    gen_file(
      "packages/a/aaa_secret.mbt", "// -----BEGIN PRIVATE KEY-----\n// MIIB\n// -----END PRIVATE KEY-----\npub fn secret_placeholder() -> Int { 0 }\n",
    ),
    gen_file("packages/a/package.json", "{\n  \"name\": \"a\"\n}\n"),
    gen_file("packages/a/src/a1.mbt", "export const a1 = 1;\n"),
    gen_file("packages/a/src/a2.mbt", "export const a2 = 2;\n"),
    gen_file("packages/a/src/a3.mbt", "export const a3 = 3;\n"),
    gen_file("packages/a/src/a4.mbt", "export const a4 = 4;\n"),
    gen_file("packages/a/src/a5.mbt", "export const a5 = 5;\n"),
    // A clean sibling package keeps the run from being an all-failed batch, so
    // the per-page validation-failed warning/report stays observable.
    gen_file("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
    gen_file("packages/b/src/b1.mbt", "export const b1 = 1;\n"),
    gen_file("packages/b/src/b2.mbt", "export const b2 = 2;\n"),
    gen_file("packages/b/src/b3.mbt", "export const b3 = 3;\n"),
    gen_file("packages/b/src/b4.mbt", "export const b4 = 4;\n"),
    gen_file("packages/b/src/b5.mbt", "export const b5 = 5;\n"),
  ])
  let model = CompatModel::make(model_caps(), [
    model_resp("# Module B\n\nClean sibling.\n"),
    model_resp("# Architecture A\n\nNo diagram.\n"),
  ])
  let services = @usecases.Services::make(
    git,
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "system diagram withheld",
  )
  assert_true(report.pages.length() == 2, msg="two package pages")
  let page = match sd_find_page(report.pages, "packages/a") {
    Some(p) => p
    None => abort("architecture page missing")
  }
  assert_true(
    !page.success && page.markdown.contains("validation-failed"),
    msg="page withheld by validation: " + page.markdown,
  )
  let mut found = false
  let mut warnings_text = ""
  for warning in report.warnings {
    warnings_text = warnings_text + warning + "\n"
    if warning.contains(
        "model output withheld (validation-failed) [contract:contract_missing_system_diagram x1]",
      ) {
      found = true
    }
  }
  assert_true(
    found,
    msg="warning carries the stable contract diagnostic:\n" + warnings_text,
  )
}
