// Offline L0 tests for two-phase synthesis prompts (L1-6).

///|
test "overview prompt receives deterministic module summaries and graph edges" {
  let git = gen_git([
    gen_file("README.md", "# Demo\n\nRoot repository.\n"),
    gen_file("docs/guide.md", "# Guide\n\nHow to use the packages.\n"),
    gen_file("docs/design.md", "# Design\n\nArchitecture notes.\n"),
    gen_file(
      "package.json", "{\n  \"name\": \"root-demo\",\n  \"workspaces\": [\"packages/*\"]\n}\n",
    ),
    gen_file("packages/a/src/a.mbt", "export const a = 1;\n"),
    gen_file(
      "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
    ),
    gen_file("packages/b/src/b.mbt", "export const b = 2;\n"),
    gen_file("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
  ])
  let model = CompatModel::make(model_caps(), [
    model_resp("# Package A\n\nProvides alpha capability.\n"),
    model_resp("# Package B\n\nProvides beta capability.\n"),
    model_resp("# Overview\n\nProject synthesis.\n"),
  ])
  let services = @usecases.Services::make(
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "two-phase generate",
  )
  assert_true(report.pages.length() == 3, msg="two modules plus overview")
  let reqs = model.recorded_requests()
  assert_true(reqs.length() == 3, msg="three model calls")
  let last_user = reqs[2].messages()[1].content()
  assert_true(
    last_user.contains("Two-phase synthesis context"),
    msg="overview prompt carries synthesis context",
  )
  assert_true(
    last_user.contains("Provides alpha capability\\.") &&
    last_user.contains("Provides beta capability\\."),
    msg="overview prompt carries generated module summaries (rendered Markdown escapes the period): " +
      last_user,
  )
  assert_true(
    last_user.contains("Dependency graph edges:") &&
    last_user.contains("packages/a -> packages/b"),
    msg="overview prompt carries deterministic graph edges: " + last_user,
  )
}

///|
test "architecture page runs after module pages and sees their summaries" {
  let git = gen_git([
    gen_file(
      "packages/a/package.json", "{\n  \"name\": \"a\",\n  \"dependencies\": {\n    \"b\": \"workspace:*\"\n  }\n}\n",
    ),
    gen_file("packages/a/src/a.mbt", "export const a = 1;\n"),
    gen_file("packages/b/src/b.mbt", "export const b = 2;\n"),
    gen_file("packages/b/package.json", "{\n  \"name\": \"b\"\n}\n"),
  ])
  let model = CompatModel::make(model_caps(), [
    model_resp("# Module B\n\nProvides beta module.\n"),
    model_resp("# Architecture A\n\nArchitecture synthesis.\n"),
  ])
  let services = @usecases.Services::make(
    git,
    model,
    @spi.RecordingEmbeddingProvider::make(emb_caps(), []),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "architecture synthesis generate",
  )
  assert_true(report.pages.length() == 2, msg="module plus architecture page")
  let reqs = model.recorded_requests()
  assert_true(reqs.length() == 2, msg="two model calls")
  let first_user = reqs[0].messages()[1].content()
  assert_true(
    first_user.contains("package: packages/b"),
    msg="module page is generated before architecture: " + first_user,
  )
  let second_user = reqs[1].messages()[1].content()
  assert_true(
    second_user.contains("package: packages/a") &&
    second_user.contains("Two-phase synthesis context") &&
    second_user.contains("Provides beta module\\."),
    msg="architecture prompt sees module summary (rendered Markdown escapes the period): " +
      second_user,
  )
}
