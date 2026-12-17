// End-to-end fixture for ADR-012 §E: a repository with every deterministic
// signal is planned into all thirteen DocKinds, generated offline, and passes
// `mw validate --strict`.

///|
fn dk_bytes(text : String) -> Array[Byte] {
  @encoding/utf8.encode(text).to_array()
}

///|
fn dk_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: dk_bytes(content), }
}

///|
fn[T] dk_must_spi(result : Result[T, @spi.SpiError], ctx : String) -> T {
  match result {
    Ok(value) => value
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn dk_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 100000,
    max_output_tokens: 16384,
    context_window: 100000,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
fn dk_emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
/// Repository that carries every deterministic planner signal: a workspace
/// architecture seed, an aggregate layer, an entry package, an `sdk` package, a
/// plain module, and one path per documentation-signal kind.
fn dk_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    dk_file("moon.mod", "name = \"demo\"\n"),
    dk_file("README.md", "# Demo\n\nOffline DocKind fixture.\n"),
    dk_file("root.mbt", "pub fn root() -> Int { 0 }\n"),
    dk_file("arch/go.work", "go 1.22\n"),
    dk_file("arch/moon.pkg", ""),
    dk_file("arch/arch.mbt", "pub fn arch() -> Int { 1 }\n"),
    dk_file("layer/moon.pkg", ""),
    dk_file("layer/layer.mbt", "pub fn layer() -> Int { 2 }\n"),
    dk_file("layer/a/moon.pkg", ""),
    dk_file("layer/a/a1.mbt", "pub fn a1() -> Int { 3 }\n"),
    dk_file("layer/a/a2.mbt", "pub fn a2() -> Int { 4 }\n"),
    dk_file("layer/b/moon.pkg", ""),
    dk_file("layer/b/b1.mbt", "pub fn b1() -> Int { 5 }\n"),
    dk_file("layer/b/b2.mbt", "pub fn b2() -> Int { 6 }\n"),
    dk_file("flowpkg/moon.pkg", ""),
    dk_file("flowpkg/main.mbt", "fn main { println(\"hi\") }\n"),
    dk_file("flowpkg/f1.mbt", "pub fn f1() -> Int { 7 }\n"),
    dk_file("sdk/moon.pkg", ""),
    dk_file("sdk/sdk.mbt", "pub fn sdk() -> Int { 8 }\n"),
    dk_file("sdk/s1.mbt", "pub fn s1() -> Int { 9 }\n"),
    dk_file("modulepkg/moon.pkg", ""),
    dk_file("modulepkg/m1.mbt", "pub fn m1() -> Int { 10 }\n"),
    dk_file("modulepkg/m2.mbt", "pub fn m2() -> Int { 11 }\n"),
    dk_file("config/app.toml", "key = \"value\"\n"),
    dk_file("deploy/app.yml", "services: {}\n"),
    dk_file("tests/a_test.mbt", "test \"a\" { assert_true(true) }\n"),
    dk_file("docs/glossary.md", "# Glossary\n\nTerms.\n"),
    dk_file("docs/faq.md", "# FAQ\n\nQuestions.\n"),
    dk_file("docs/coverage.md", "# Coverage\n\nData.\n"),
    dk_file("docs/index.md", "# Docs Index\n\nLinks.\n"),
  ]
  dk_must_spi(@spi.FakeGitAccess::make(files, None, None), "dk git")
}

///|
fn dk_script(count : Int32) -> Array[@spi.ModelResponse] {
  let out : Array[@spi.ModelResponse] = []
  let mut i = 0
  while i < count {
    let usage = match @spi.Usage::make(100, 50, 150) {
      Ok(u) => u
      Err(e) => abort("usage: " + e.message())
    }
    out.push(
      @spi.ModelResponse::make(
        "# Page\n\nOffline DocKind body.\n",
        @spi.FinishReason::Stop,
        usage,
        false,
      ),
    )
    i = i + 1
  }
  out
}

///|
fn dk_has_artifact(files : Array[(String, String)], prefix : String) -> Bool {
  for file in files {
    if file.0.has_prefix(prefix) && file.0.has_suffix(".md") {
      return true
    }
  }
  false
}

///|
test "thirteen DocKinds generate and pass strict validation" {
  let inner = @spi.RecordingModelProvider::make(dk_caps(), dk_script(24))
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    dk_git(),
    LjCompatModel::make(inner),
    @spi.RecordingEmbeddingProvider::make(dk_emb_caps(), []),
  )
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let gen = @cli.run_generate_persist_fake(
    ac_generate_flags([
      "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider",
      "openai-compatible", "--max-pages", "30",
    ]),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(gen) == 0,
    msg="all thirteen pages generate offline, got " +
      @cli.exit_code_of(gen).to_string() +
      " err=" +
      ac_dump(err),
  )
  let prefixes : Array[String] = [
    "wiki/overview/", "wiki/architecture/", "wiki/layers/", "wiki/flows/", "wiki/api/",
    "wiki/modules/", "wiki/config/", "wiki/ops/", "wiki/testing/", "wiki/glossary/",
    "wiki/faq/", "wiki/coverage/", "wiki/index/",
  ]
  for prefix in prefixes {
    assert_true(
      dk_has_artifact(files, prefix),
      msg="missing generated kind under " + prefix + " err=" + ac_dump(err),
    )
  }
  let (io2, out2, err2) = @cli.capturing_stdio()
  let strict = @cli.run_validate_fake(
    ac_validate_flags(["mw", "validate", ".", "--out", "wiki", "--strict"]),
    fs,
    session,
    io2,
  )
  assert_true(
    @cli.exit_code_of(strict) == 0,
    msg="strict validation accepts all thirteen kinds, got " +
      @cli.exit_code_of(strict).to_string() +
      " out=" +
      ac_dump(out2) +
      " err=" +
      ac_dump(err2),
  )
  assert_true(ac_lines_contain(out2, "is_ok: true"), msg=ac_dump(out2))
  session.close()
}
