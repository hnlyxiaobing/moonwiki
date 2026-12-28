///|
fn ac_bytes(text : String) -> Array[Byte] {
  @encoding/utf8.encode(text).to_array()
}

///|
fn ac_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: ac_bytes(content), }
}

///|
fn[T] ac_must_spi(result : Result[T, @spi.SpiError], ctx : String) -> T {
  match result {
    Ok(value) => value
    Err(e) => abort(ctx + " => " + e.message())
  }
}

///|
fn ac_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
fn ac_emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
fn ac_resp(
  text : String,
  input_tokens : Int32,
  output_tokens : Int32,
) -> @spi.ModelResponse {
  let usage = ac_must_spi(
    @spi.Usage::make(input_tokens, output_tokens, input_tokens + output_tokens),
    "usage",
  )
  @spi.ModelResponse::make(text, @spi.FinishReason::Stop, usage, false)
}

///|
fn ac_fixture_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    ac_file("README.md", "# Demo\n\nA demo repository used offline.\n"),
    ac_file("packages/a/package.json", "{\"name\":\"a\"}"),
    ac_file("packages/a/index.mbt", "pub fn a_index() -> Int { 0 }\n"),
    ac_file("packages/a/src/a.mbt", "pub fn a() -> Int { 1 }\n"),
    ac_file("packages/a/src/a_extra.mbt", "pub fn a_extra() -> Int { 11 }\n"),
    ac_file("packages/b/package.json", "{\"name\":\"b\"}"),
    ac_file("packages/b/src/b.mbt", "pub fn b() -> Int { 2 }\n"),
    ac_file("packages/b/src/b_extra.mbt", "pub fn b_extra() -> Int { 22 }\n"),
    ac_file("packages/c/package.json", "{\"name\":\"c\"}"),
    ac_file("packages/c/src/c.mbt", "pub fn c() -> Int { 3 }\n"),
    ac_file("packages/c/src/c_extra.mbt", "pub fn c_extra() -> Int { 33 }\n"),
  ]
  ac_must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
}

///|
fn ac_page(index : Int32) -> String {
  "# Page " +
  index.to_string() +
  "\n\nSee [README.md](README.md) for the project overview.\n\n" +
  "```mermaid\nflowchart TD\n  A --> B\n```\n"
}

///|
fn ac_script(count : Int32) -> Array[@spi.ModelResponse] {
  let script : Array[@spi.ModelResponse] = []
  let mut i : Int32 = 0
  while i < count {
    script.push(ac_resp(ac_page(i), 100, 50))
    i = i + 1
  }
  script
}

///|
fn ac_budget_script(count : Int32) -> Array[@spi.ModelResponse] {
  let script : Array[@spi.ModelResponse] = []
  let mut i : Int32 = 0
  while i < count {
    script.push(ac_resp(ac_page(i), 60000, 40000))
    i = i + 1
  }
  script
}

///|
fn ac_session() -> @session.Session[
  @spi.FakeGitAccess,
  LjCompatModel,
  @spi.RecordingEmbeddingProvider,
] {
  let git = ac_fixture_git()
  let model = @spi.RecordingModelProvider::make(ac_caps(), ac_script(6))
  let embedding = @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), [])
  @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    LjCompatModel::make(model),
    embedding,
  )
}

///|
fn ac_session_with(
  model : @spi.RecordingModelProvider,
) -> @session.Session[
  @spi.FakeGitAccess,
  LjCompatModel,
  @spi.RecordingEmbeddingProvider,
] {
  let git = ac_fixture_git()
  let embedding = @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), [])
  @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    git,
    LjCompatModel::make(model),
    embedding,
  )
}

///|
fn ac_generate_flags(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(f)) => f
    Ok(_) => abort("expected Generate command")
    Err(e) => abort("parse generate: " + e)
  }
}

///|
fn ac_validate_flags(args : Array[String]) -> @cli.ValidateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Validate(f)) => f
    Ok(_) => abort("expected Validate command")
    Err(e) => abort("parse validate: " + e)
  }
}

///|
fn ac_search_flags(args : Array[String]) -> @cli.SearchFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Search(f)) => f
    Ok(_) => abort("expected Search command")
    Err(e) => abort("parse search: " + e)
  }
}

///|
fn ac_index_flags(args : Array[String]) -> @cli.IndexFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Index(f)) => f
    Ok(_) => abort("expected Index command")
    Err(e) => abort("parse index: " + e)
  }
}

///|
fn ac_dump(lines : Array[String]) -> String {
  let mut out = ""
  for line in lines {
    out = out + line + " | "
  }
  out
}

///|
fn ac_str_contains(haystack : String, needle : String) -> Bool {
  let n = needle.length()
  if n == 0 {
    return true
  }
  let h = haystack.length()
  let mut i = 0
  while i + n <= h {
    let mut j = 0
    let mut matched = true
    while j < n {
      if haystack.at(i + j) != needle.at(j) {
        matched = false
        break
      }
      j = j + 1
    }
    if matched {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn ac_lines_contain(lines : Array[String], needle : String) -> Bool {
  for line in lines {
    if ac_str_contains(line, needle) {
      return true
    }
  }
  false
}

///|
fn ac_has_sourced_citation(page : String) -> Bool {
  for raw in page.split("\n") {
    let line = raw.to_owned()
    let n = line.length()
    let mut i = 0
    while i + 1 < n {
      if line.at(i) == '#' && line.at(i + 1) == 'L' {
        let mut open = -1
        let mut j = i - 1
        while j >= 1 {
          if line.at(j) == ')' {
            break
          }
          if line.at(j) == '(' &&
            line.at(j - 1) == ']' &&
            (j < 2 || line.at(j - 2) != '\\') {
            open = j
            break
          }
          j = j - 1
        }
        let mut close = -1
        let mut k = i + 2
        while k < n {
          if line.at(k) == ')' {
            close = k
            break
          }
          k = k + 1
        }
        if open > 1 && close > i + 2 {
          let mut lb = open - 2
          while lb >= 0 && line.at(lb) != '[' {
            lb = lb - 1
          }
          if lb >= 0 && (lb == 0 || line.at(lb - 1) != '\\') {
            let label = line[lb + 1:open - 1].to_owned()
            let target = line[open + 1:close].to_owned()
            if label.contains(":L") &&
              target.contains("#L") &&
              label.contains("-L") {
              return true
            }
          }
        }
        if close < 0 {
          i = i + 2
        } else {
          i = close + 1
        }
      } else {
        i = i + 1
      }
    }
  }
  false
}

///|
fn ac_has_bare_line_ref(page : String) -> Bool {
  for raw in page.split("\n") {
    let line = raw.to_owned()
    let n = line.length()
    let mut i = 0
    while i + 1 < n {
      if line.at(i) == '#' && line.at(i + 1) == 'L' {
        let mut open = -1
        let mut j = i - 1
        while j >= 1 {
          if line.at(j) == ')' {
            break
          }
          if line.at(j) == '(' &&
            line.at(j - 1) == ']' &&
            (j < 2 || line.at(j - 2) != '\\') {
            open = j
            break
          }
          j = j - 1
        }
        let mut close = -1
        let mut k = i + 2
        while k < n {
          if line.at(k) == ')' {
            close = k
            break
          }
          k = k + 1
        }
        if open < 0 || close < 0 {
          return true
        }
        i = close + 1
      } else {
        i = i + 1
      }
    }
  }
  false
}

///|
fn ac_find(files : Array[(String, String)], path : String) -> String? {
  for (candidate, content) in files {
    if candidate == path {
      return Some(content)
    }
  }
  None
}

///|
fn ac_has_file(files : Array[(String, String)], path : String) -> Bool {
  match ac_find(files, path) {
    Some(_) => true
    None => false
  }
}

///|
fn ac_page_file_count(
  files : Array[(String, String)],
  out_dir : String,
) -> Int32 {
  let prefix = out_dir + "/"
  let mut count : Int32 = 0
  for (path, content) in files {
    if path.has_prefix(prefix) &&
      path.has_suffix(".md") &&
      !path.has_suffix("/SUMMARY.md") &&
      !path.has_suffix("/wiki.md") &&
      !path.has_suffix("/coverage.md") &&
      !@cli.is_directory_index_content(content) {
      count = count + 1
    }
  }
  count
}

///|
fn ac_page_files(
  files : Array[(String, String)],
  out_dir : String,
) -> Array[String] {
  let prefix = out_dir + "/"
  let out : Array[String] = []
  for (path, content) in files {
    if path.has_prefix(prefix) &&
      path.has_suffix(".md") &&
      !path.has_suffix("/SUMMARY.md") &&
      !path.has_suffix("/wiki.md") &&
      !path.has_suffix("/coverage.md") &&
      !@cli.is_directory_index_content(content) {
      out.push(content)
    }
  }
  out
}

///|
test "AC-1: offline generate writes multi-page wiki, nav and report.json" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--provider", "openai-compatible",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="generate exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  let mut unexpected = 0
  let mut saw_insufficient = false
  for line in err {
    if ac_str_contains(line, "content may be insufficient") {
      saw_insufficient = true
    } else if !ac_str_contains(line, "below configured threshold") &&
      !ac_str_contains(line, "missing required doc kind") {
      unexpected = unexpected + 1
    }
  }
  assert_true(unexpected == 0, msg="only the <6-page warning: " + ac_dump(err))
  assert_true(
    saw_insufficient,
    msg="the spec-mandated <6-page warning is emitted",
  )
  assert_false(
    ac_lines_contain(err, "markdown fallback"),
    msg="default PageJson generate emits no Markdown fallback warning: " +
      ac_dump(err),
  )
  assert_true(
    ac_page_file_count(files, "wiki") >= 3,
    msg="at least three page files (multi-page wiki)",
  )
  let summary = match ac_find(files, "wiki/SUMMARY.md") {
    Some(content) => content
    None => abort("SUMMARY.md is missing (navigation)")
  }
  let mut links = 0
  for line in summary.split("\n") {
    if line.trim().has_prefix("- [") {
      links = links + 1
    }
  }
  assert_true(
    links == ac_page_file_count(files, "wiki"),
    msg="navigation lists every written page",
  )
  let report = match ac_find(files, "wiki/report.json") {
    Some(content) => content
    None => abort("report.json is missing")
  }
  assert_true(
    ac_str_contains(report, "\"schema_version\""),
    msg="report has schema_version",
  )
  assert_true(ac_str_contains(report, "\"partial\":false"), msg="full run")
  let mut cited = false
  let mut mermaid = false
  let mut header_sources = false
  let mut section_sources = false
  let mut bare = false
  for content in ac_page_files(files, "wiki") {
    if ac_has_sourced_citation(content) {
      cited = true
    }
    if ac_str_contains(content, "> **本文引用的文件**：") {
      header_sources = true
    }
    if ac_str_contains(content, "**本节来源**：") {
      section_sources = true
    }
    if ac_has_bare_line_ref(content) {
      bare = true
    }
    if ac_str_contains(content, "```mermaid") {
      mermaid = true
    }
  }
  assert_true(cited, msg="resolver-generated line-range citations present")
  assert_true(header_sources, msg="page-header cited-files block present")
  assert_true(section_sources, msg="per-section source lines present")
  assert_false(
    bare,
    msg="no bare evidence id or bare #Lx-Ly anchor in rendered pages",
  )
  assert_true(mermaid, msg="Mermaid fence present")
  let validate_flags = ac_validate_flags([
    "mw", "validate", ".", "--out", "wiki",
  ])
  let validate_outcome = @cli.run_validate_fake(validate_flags, fs, session, io)
  assert_true(
    @cli.exit_code_of(validate_outcome) == 0,
    msg="generated wiki passes validate",
  )
  session.close()
}

///|
test "AC-3: --single-file emits wiki.md with TOC, all pages, citations, Mermaid" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--single-file",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="single-file run exits 0")
  let merged = match ac_find(files, "wiki/wiki.md") {
    Some(content) => content
    None => abort("wiki.md is missing")
  }
  assert_true(ac_str_contains(merged, "# MoonWiki"), msg="single file title")
  assert_true(ac_str_contains(merged, "## Contents"), msg="TOC present")
  let page_files = ac_page_files(files, "wiki")
  assert_true(page_files.length() >= 3, msg="multi-page source")
  for content in page_files {
    assert_true(
      ac_str_contains(merged, content),
      msg="single file contains every page body verbatim",
    )
  }
  assert_true(
    ac_has_sourced_citation(merged),
    msg="single file preserves line-range source citations",
  )
  assert_true(
    ac_str_contains(merged, "**本节来源**："),
    msg="single file preserves the per-section source lines",
  )
  assert_true(
    ac_str_contains(merged, "> **本文引用的文件**："),
    msg="single file preserves the cited-files header block",
  )
  assert_false(
    ac_has_bare_line_ref(merged),
    msg="single file contains no bare evidence id / bare #Lx-Ly anchor",
  )
  assert_true(ac_str_contains(merged, "```mermaid"), msg="Mermaid preserved")
  session.close()
}

///|
test "AC-2: fake token is injected at assembly and never leaks to logs/report" {
  let token_env = "MOONWIKI_TEST_AC2_TOKEN"
  let secret = "sk-ac2-secret-9f8e7d"
  @env.set_env_var(token_env, secret)
  let settings = @session.ProviderSettings::make(
    @session.ProviderKind::OpenAiCompatible,
    "model-x",
    @session.NetworkSettings::make("http://127.0.0.1:9/v1"),
  ).with_token_env(token_env)
  let dispatcher = match @session.ModelDispatcher::make(settings) {
    Ok(m) => m
    Err(e) => {
      @env.unset_env_var(token_env)
      abort("token assembly: " + e.message())
    }
  }
  assert_true(dispatcher.has_api_key(), msg="credential injected in memory")
  assert_true(
    !ac_str_contains(dispatcher.describe(), secret),
    msg="credential absent from the assembly description",
  )
  assert_true(
    !ac_str_contains(dispatcher.describe(), "sk-ac2"),
    msg="credential prefix absent from the assembly description",
  )
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--token-env",
    token_env,
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="run succeeds")
  assert_true(!ac_lines_contain(out, secret), msg="stdout has no token")
  assert_true(!ac_lines_contain(err, secret), msg="stderr has no token")
  for (path, content) in files {
    assert_true(
      !ac_str_contains(content, secret),
      msg="artifact " + path + " has no token",
    )
  }
  assert_true(
    @cli.redact_secret(secret) == "***8e7d",
    msg="cli redaction keeps the tail",
  )
  @env.unset_env_var(token_env)
  session.close()
}

///|
test "AC-5: budget cap stops via exit 5, keeps finished pages, writes report" {
  let session = ac_session_with(
    @spi.RecordingModelProvider::make(ac_caps(), ac_budget_script(6)),
  )
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--max-tokens",
    "150000",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(@cli.exit_code_of(outcome) == 5, msg="budget cap maps to exit 5")
  assert_true(ac_lines_contain(err, "budget exhausted"), msg="budget reported")
  let written = ac_page_file_count(files, "wiki")
  assert_true(written >= 1, msg="finished pages are preserved")
  assert_true(written < 3, msg="not every planned page was generated")
  assert_true(ac_has_file(files, "wiki/SUMMARY.md"), msg="nav written")
  let report = match ac_find(files, "wiki/report.json") {
    Some(content) => content
    None => abort("partial run must still write report.json")
  }
  assert_true(
    ac_str_contains(report, "\"partial\":true"),
    msg="report records the partial run",
  )
  session.close()
}

///|
test "AC-6: BM25 chunks.jsonl fields complete, manifest bm25, search hits" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="generate exits 0")
  let chunks = match ac_find(files, ".moonwiki/index/chunks.jsonl") {
    Some(content) => content
    None => abort("chunks.jsonl is missing")
  }
  let mut chunk_lines = 0
  for raw in chunks.split("\n") {
    let line = raw.trim().to_owned()
    if line.length() == 0 {
      continue
    }
    chunk_lines = chunk_lines + 1
    let required : Array[String] = [
      "\"schema_version\":1", "\"id\":", "\"path\":", "\"start_line\":", "\"end_line\":",
      "\"language\":", "\"kind\":", "\"heading_path\":", "\"content_hash\":", "\"text\":",
    ]
    for field in required {
      assert_true(
        ac_str_contains(line, field),
        msg="chunk line missing field " + field,
      )
    }
  }
  assert_true(chunk_lines > 0, msg="chunk records written")
  let manifest = match ac_find(files, ".moonwiki/index/manifest.json") {
    Some(content) => content
    None => abort("manifest.json is missing")
  }
  assert_true(
    ac_str_contains(manifest, "\"index_mode\":\"bm25\""),
    msg="manifest records bm25 mode",
  )
  assert_true(
    ac_str_contains(manifest, "\"chunk_count\":"),
    msg="manifest records chunk count",
  )
  let (search_outcome, _lines) = @cli.run_search_json_capture(
    ac_search_flags(["mw", "search", "demo", ".", "--json"]),
    fs,
    session,
    io,
  )
  assert_true(@cli.exit_code_of(search_outcome) == 0, msg="search exits 0")
  let embed_flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki2", "--model", "model-x", "--embed",
  ])
  let (io2, _out2, err2) = @cli.capturing_stdio()
  let embed_outcome = @cli.run_generate_persist_fake(
    embed_flags, session, fs, io2,
  )
  assert_true(
    @cli.exit_code_of(embed_outcome) == 2,
    msg="--embed rejected with exit 2",
  )
  assert_true(ac_lines_contain(err2, "v0.2"), msg="rejection names v0.2")
  session.close()
}

///|
test "AC-6: index rebuild writes chunks.jsonl + manifest without a model call" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let flags = ac_index_flags(["mw", "index", "rebuild", "."])
  let outcome = @cli.run_rebuild_index_persist_fake(flags, session, fs, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="index rebuild exits 0")
  let chunks = match ac_find(files, ".moonwiki/index/chunks.jsonl") {
    Some(content) => content
    None => abort("chunks.jsonl missing")
  }
  assert_true(
    ac_str_contains(chunks, "\"path\":\"README.md\""),
    msg="records the README chunk",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/index/manifest.json"),
    msg="manifest written",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/index/bm25/manifest.json"),
    msg="bm25 manifest written",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/index/bm25/docs.jsonl"),
    msg="bm25 docs written",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/index/bm25/postings.jsonl"),
    msg="bm25 postings written",
  )
  session.close()
}

///|
test "ADR-020: search --index reads the prebuilt store and --json reports hits" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let rebuild = @cli.run_rebuild_index_persist_fake(
    ac_index_flags(["mw", "index", "rebuild", ".", "--index", "custom-index"]),
    session,
    fs,
    io,
  )
  assert_true(
    @cli.exit_code_of(rebuild) == 0,
    msg="custom index rebuild exits 0: " + ac_dump(err),
  )
  assert_true(
    ac_has_file(files, "custom-index/bm25/manifest.json"),
    msg="custom index bm25 manifest written",
  )
  let (io_default, out_default, _err_default) = @cli.capturing_stdio()
  let (default_outcome, _lines) = @cli.run_search_json_capture(
    ac_search_flags(["mw", "search", "demo", ".", "--json"]),
    fs,
    session,
    io_default,
  )
  assert_true(
    @cli.exit_code_of(default_outcome) == 0,
    msg="fallback search exits 0",
  )
  assert_true(
    ac_str_contains(out_default[0], "\"index_source\":\"memory\""),
    msg="default index missing -> memory fallback: " + out_default[0],
  )
  assert_true(
    ac_str_contains(
      out_default[0],
      "\"warnings\":[\"prebuilt index unavailable",
    ),
    msg="fallback warning reported in JSON: " + out_default[0],
  )
  let (io_custom, out_custom, _err_custom) = @cli.capturing_stdio()
  let (custom_outcome, _lines2) = @cli.run_search_json_capture(
    ac_search_flags([
      "mw", "search", "demo", ".", "--index", "custom-index", "--json",
    ]),
    fs,
    session,
    io_custom,
  )
  assert_true(
    @cli.exit_code_of(custom_outcome) == 0,
    msg="prebuilt search exits 0",
  )
  assert_true(out_custom.length() == 1, msg="one summary line")
  let summary = out_custom[0]
  assert_true(
    ac_str_contains(summary, "\"index_source\":\"prebuilt\""),
    msg="prebuilt index used: " + summary,
  )
  assert_true(
    ac_str_contains(summary, "\"warnings\":[]"),
    msg="no warnings on prebuilt hit: " + summary,
  )
  assert_true(
    ac_str_contains(summary, "\"hit_details\":[{\"id\":"),
    msg="hit_details array emitted (hits count stays numeric): " + summary,
  )
  assert_true(
    ac_str_contains(summary, "\"hits\":1"),
    msg="legacy numeric hits field preserved: " + summary,
  )
  let hit_fields : Array[String] = [
    "\"path\":", "\"start_line\":", "\"end_line\":", "\"score\":", "\"heading_path\":",
    "\"snippet\":", "\"text\":", "\"content_hash\":", "\"symbol\":",
  ]
  for field in hit_fields {
    assert_true(
      ac_str_contains(summary, field),
      msg="hit detail missing " + field + ": " + summary,
    )
  }
  let (io_again, out_again, _err_again) = @cli.capturing_stdio()
  let (again_outcome, _lines3) = @cli.run_search_json_capture(
    ac_search_flags([
      "mw", "search", "demo", ".", "--index", "custom-index", "--json",
    ]),
    fs,
    session,
    io_again,
  )
  assert_true(
    @cli.exit_code_of(again_outcome) == 0,
    msg="repeat search exits 0",
  )
  assert_eq(out_custom[0], out_again[0])
  session.close()
}

///|
test "ADR-020: corrupt prebuilt store falls back to memory with warning and exit 0" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let rebuild = @cli.run_rebuild_index_persist_fake(
    ac_index_flags(["mw", "index", "rebuild", "."]),
    session,
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(rebuild) == 0, msg="rebuild exits 0")
  let mut i = 0
  while i < files.length() {
    if files[i].0 == ".moonwiki/index/bm25/manifest.json" {
      files[i] = (".moonwiki/index/bm25/manifest.json", "{ not json")
    }
    i = i + 1
  }
  let (io_json, out_json, _err_json) = @cli.capturing_stdio()
  let (json_outcome, _lines) = @cli.run_search_json_capture(
    ac_search_flags(["mw", "search", "demo", ".", "--json"]),
    fs,
    session,
    io_json,
  )
  assert_true(
    @cli.exit_code_of(json_outcome) == 0,
    msg="corrupt prebuilt search still exits 0",
  )
  assert_true(out_json.length() == 1, msg="one summary line")
  assert_true(
    ac_str_contains(out_json[0], "\"index_source\":\"memory\""),
    msg="fallback index_source memory: " + out_json[0],
  )
  assert_true(
    ac_str_contains(
      out_json[0],
      "\"warnings\":[\"prebuilt index unavailable or incompatible; rebuilt from source\"]",
    ),
    msg="fixed fallback warning in JSON: " + out_json[0],
  )
  assert_true(
    ac_str_contains(out_json[0], "\"symbol\":"),
    msg="memory fallback hit_details carries symbol: " + out_json[0],
  )
  let (io_human, out_human, err_human) = @cli.capturing_stdio()
  let (human_outcome, _lines2) = @cli.run_search_json_capture(
    ac_search_flags(["mw", "search", "demo", "."]),
    fs,
    session,
    io_human,
  )
  assert_true(@cli.exit_code_of(human_outcome) == 0, msg="human search exits 0")
  assert_true(out_human.length() >= 1, msg="human summary written")
  assert_true(
    ac_lines_contain(
      err_human, "warning: prebuilt index unavailable or incompatible; rebuilt from source",
    ),
    msg="warning printed to stderr: " + ac_dump(err_human),
  )
  session.close()
}

///|
test "ADR-020: generate and update publish bm25 store files in the same group" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="generate exits 0")
  assert_true(
    ac_has_file(files, ".moonwiki/index/bm25/manifest.json"),
    msg="generate publishes bm25 manifest",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/index/bm25/docs.jsonl"),
    msg="generate publishes bm25 docs",
  )
  assert_true(
    ac_has_file(files, ".moonwiki/index/bm25/postings.jsonl"),
    msg="generate publishes bm25 postings",
  )
  let (fs2, files2, _dirs2) = @cli.fake_file_system()
  let (io2, _out2, _err2) = @cli.capturing_stdio()
  let update_flags = match
    @cli.parse_args([
      "mw", "update", ".", "--model", "model-x", "--provider", "openai-compatible",
    ]) {
    Ok(@cli.Command::Update(f)) => f
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update: " + e)
  }
  let session2 = ac_session()
  let update_outcome = @cli.run_update_persist_fake(
    update_flags, session2, fs2, io2,
  )
  session2.close()
  assert_true(@cli.exit_code_of(update_outcome) == 0, msg="update exits 0")
  assert_true(
    ac_has_file(files2, ".moonwiki/index/bm25/manifest.json"),
    msg="update publishes bm25 manifest",
  )
  assert_true(
    ac_has_file(files2, ".moonwiki/index/bm25/docs.jsonl"),
    msg="update publishes bm25 docs",
  )
  session.close()
}

///|
test "AC-7: forged citation and bad Mermaid are rejected by validate (exit 6)" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(("wiki/forged.md", "# Forged\n\nSee [secret](does-not-exist.md)."))
  files.push(
    ("wiki/bad-chart.md", "# Bad chart\n\n```mermaid\npie\n  \"a\": 1\n```\n"),
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_validate_flags(["mw", "validate", ".", "--out", "wiki"])
  let outcome = @cli.run_validate_fake(flags, fs, session, io)
  assert_true(
    @cli.exit_code_of(outcome) == 6,
    msg="forged citation / bad Mermaid map to exit 6",
  )
  assert_true(
    ac_lines_contain(err, "mermaid"),
    msg="Mermaid failure is reported on stderr",
  )
  session.close()
}

///|
test "AC-7 contrast: a valid citation + valid Mermaid passes validate (exit 0)" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(
    (
      "wiki/clean.md", "# Clean\n\nSee [README.md](README.md).\n\n```mermaid\nflowchart TD\n  A --> B\n```\n",
    ),
  )
  let (io, _out, _err) = @cli.capturing_stdio()
  let flags = ac_validate_flags(["mw", "validate", ".", "--out", "wiki"])
  let outcome = @cli.run_validate_fake(flags, fs, session, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="clean wiki exits 0")
  session.close()
}

///|
test "validate runs reference checks when a PageIr sidecar is present" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(("wiki/00-page.md", ac_page(0)))
  files.push(
    (
      ".moonwiki/ir/00-page.json", "{\"schema_version\":1,\"page_id\":\"page\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"body\"}]}",
    ),
  )
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_validate_flags(["mw", "validate", ".", "--out", "wiki"])
  let _outcome = @cli.run_validate_fake(flags, fs, session, io)
  assert_true(
    !ac_lines_contain(err, "validation is unverified"),
    msg="sidecar present => reference checks ran => not unverified",
  )
  session.close()
}

///|
test "validate reports unverified when no PageIr sidecar exists" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push(("wiki/00-page.md", ac_page(0)))
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_validate_flags(["mw", "validate", ".", "--out", "wiki"])
  let outcome = @cli.run_validate_fake(flags, fs, session, io)
  assert_true(@cli.exit_code_of(outcome) == 0, msg="no IR => only link checks")
  assert_true(
    ac_lines_contain(err, "validation is unverified"),
    msg="no sidecar => references cannot run => unverified warning",
  )
  session.close()
}

///|
test "AC-10: provider transport flags parse and credentials never leak" {
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--provider", "openai-compatible", "--base-url", "http://llm-gateway.corp/v1",
    "--model", "internal-doc-model", "--token-env", "MOONWIKI_TEST_AC10_TOKEN", "--proxy",
    "http://user:s3cret@proxy.corp:3128", "--ca-bundle", "./corp-root-ca.pem", "--json",
    "--single-file", "--allow-insecure-http", "--verbose",
  ])
  assert_true(flags.provider == "openai-compatible", msg="provider parsed")
  assert_true(
    flags.base_url == "http://llm-gateway.corp/v1",
    msg="base url parsed",
  )
  assert_true(flags.model == "internal-doc-model", msg="model parsed")
  assert_true(
    flags.token_env == "MOONWIKI_TEST_AC10_TOKEN",
    msg="token env name parsed (not the secret)",
  )
  assert_true(
    flags.proxy == "http://user:s3cret@proxy.corp:3128",
    msg="proxy parsed",
  )
  assert_true(flags.ca_bundle == "./corp-root-ca.pem", msg="CA bundle parsed")
  assert_true(flags.json, msg="json parsed")
  assert_true(flags.single_file, msg="single-file parsed")
  assert_true(flags.allow_insecure_http, msg="insecure HTTP opt-in parsed")
  assert_true(flags.verbose, msg="verbose parsed")
  let token_env = "MOONWIKI_TEST_AC10_TOKEN"
  @env.set_env_var(token_env, "sk-ac10-secret-1234")
  match @cli.model_of_generate_flags(flags) {
    Ok(dispatcher) => {
      let description = dispatcher.describe()
      assert_true(
        ac_str_contains(description, "proxy=on"),
        msg="proxy configured",
      )
      assert_true(
        ac_str_contains(description, "proxy_auth=memory"),
        msg="proxy credentials kept in memory",
      )
      assert_true(
        ac_str_contains(description, "ca_bundle=set"),
        msg="CA bundle configured",
      )
      assert_true(
        !ac_str_contains(description, "s3cret"),
        msg="proxy password never rendered",
      )
      assert_true(
        !ac_str_contains(description, "sk-ac10"),
        msg="api token never rendered",
      )
    }
    Err(c) =>
      abort("AC-10 assembly error, exit " + @cli.exit_code_of(c).to_string())
  }
  @env.unset_env_var(token_env)
  let no_proxy_flags = ac_generate_flags([
    "mw", "generate", ".", "--provider", "openai-compatible", "--base-url", "http://llm-gateway.corp/v1",
    "--model", "internal-doc-model", "--proxy", "http://proxy.corp:3128", "--no-proxy",
  ])
  match @cli.model_of_generate_flags(no_proxy_flags) {
    Ok(dispatcher) =>
      assert_true(
        ac_str_contains(dispatcher.describe(), "proxy=off"),
        msg="--no-proxy disables the proxy",
      )
    Err(c) =>
      abort("no-proxy assembly error: " + @cli.exit_code_of(c).to_string())
  }
  let bad_flags = ac_generate_flags([
    "mw", "generate", ".", "--provider", "openai-compatible", "--base-url", "http://llm-gateway.corp/v1",
    "--model", "m", "--proxy", "not-a-url",
  ])
  match @cli.model_of_generate_flags(bad_flags) {
    Ok(_) => abort("invalid proxy must be rejected")
    Err(c) =>
      assert_true(@cli.exit_code_of(c) == 2, msg="invalid proxy -> exit 2")
  }
}

///|
fn ac_outcome_text(outcome : @cli.CliOutcome) -> String {
  match outcome {
    @cli.ArgError(message) => message
    @cli.SessionFailed(error) => error.message()
    @cli.Internal(message) => message
    _ => "exit=" + @cli.exit_code_of(outcome).to_string()
  }
}

///|
test "AC-10b: plaintext HTTP bearer is refused off-loopback unless explicitly opted in" {
  let token_env = "MOONWIKI_TEST_AC10B_TOKEN"
  @env.set_env_var(token_env, "sk-ac10b-secret")
  defer @env.unset_env_var(token_env)
  let rejected = ac_generate_flags([
    "mw", "generate", ".", "--provider", "openai-compatible", "--base-url", "http://llm-gateway.corp/v1",
    "--model", "m", "--token-env", token_env,
  ])
  match @cli.model_of_generate_flags(rejected) {
    Ok(_) =>
      abort("non-loopback plaintext HTTP bearer must be rejected by default")
    Err(c) => {
      assert_eq(@cli.exit_code_of(c), 2)
      assert_true(
        ac_str_contains(ac_outcome_text(c), "allow-insecure-http"),
        msg="actionable opt-in hint: " + ac_outcome_text(c),
      )
    }
  }
  let opted_in = ac_generate_flags([
    "mw", "generate", ".", "--provider", "openai-compatible", "--base-url", "http://llm-gateway.corp/v1",
    "--model", "m", "--token-env", token_env, "--allow-insecure-http",
  ])
  match @cli.model_of_generate_flags(opted_in) {
    Ok(_) => ()
    Err(c) => abort("explicit opt-in should succeed: " + ac_outcome_text(c))
  }
  let loopback = ac_generate_flags([
    "mw", "generate", ".", "--provider", "openai-compatible", "--base-url", "http://127.0.0.1:8080/v1",
    "--model", "m", "--token-env", token_env,
  ])
  match @cli.model_of_generate_flags(loopback) {
    Ok(_) => ()
    Err(c) =>
      abort(
        "loopback plaintext HTTP should stay allowed: " + ac_outcome_text(c),
      )
  }
}

///|
test "parse: full M2 generate flag surface is accepted and typed" {
  let f = ac_generate_flags([
    "mw", "generate", "https://example.invalid/owner/repo.git", "--provider", "anthropic",
    "--base-url", "https://api.example.invalid/v1", "--model", "m", "--token-env",
    "MOONWIKI_TOK", "--proxy", "http://proxy.corp:3128", "--no-proxy", "--ca-bundle",
    "./ca.pem", "--max-tokens", "1000", "--max-cost", "3.5", "--scope", "packages:packages/a,packages/b",
    "--branch", "main", "--tag", "v1.0", "--commit", "abc123", "--subdir", "src",
    "--allow-partial", "--force", "--single-file", "--verbose", "--json", "--out",
    "docs", "--lang", "en",
  ])
  assert_true(
    f.source == Some("https://example.invalid/owner/repo.git"),
    msg="source",
  )
  assert_true(f.provider == "anthropic", msg="provider")
  assert_true(f.base_url == "https://api.example.invalid/v1", msg="base url")
  assert_true(f.model == "m", msg="model")
  assert_true(f.token_env == "MOONWIKI_TOK", msg="token env name")
  assert_true(f.proxy == "http://proxy.corp:3128", msg="proxy")
  assert_true(f.no_proxy, msg="no-proxy")
  assert_true(f.ca_bundle == "./ca.pem", msg="ca bundle")
  assert_true(f.max_tokens == Some("1000"), msg="max tokens")
  assert_true(f.max_cost == Some("3.5"), msg="max cost")
  assert_true(f.scope == Some("packages:packages/a,packages/b"), msg="scope")
  assert_true(f.branch == "main", msg="branch")
  assert_true(f.tag == "v1.0", msg="tag")
  assert_true(f.commit_ref == "abc123", msg="commit")
  assert_true(f.subdir == "src", msg="subdir")
  assert_true(f.allow_partial, msg="allow-partial")
  assert_true(f.force, msg="force")
  assert_true(f.single_file, msg="single-file")
  assert_true(f.verbose, msg="verbose")
  assert_true(f.json, msg="json")
  assert_true(f.out == "docs", msg="out")
  assert_true(f.lang == "en", msg="lang")
}

///|
test "validation: bad numeric / scope / max-cost values exit 2 without a run" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let cases : Array[Array[String]] = [
    ["mw", "generate", ".", "--model", "m", "--dry-run", "--max-tokens", "lots"],
    ["mw", "generate", ".", "--model", "m", "--dry-run", "--scope", "bogus"],
    ["mw", "generate", ".", "--model", "m", "--dry-run", "--max-cost", "1.0"],
    [
      "mw", "generate", ".", "--model", "m", "--dry-run", "--source-links", "bogus",
    ],
  ]
  for args in cases {
    let (io, _out, _err) = @cli.capturing_stdio()
    let outcome = @cli.run_generate_persist_fake(
      ac_generate_flags(args),
      session,
      fs,
      io,
    )
    assert_true(
      @cli.exit_code_of(outcome) == 2,
      msg="bad flag value maps to exit 2: " +
        @cli.exit_code_of(outcome).to_string(),
    )
  }
  assert_true(files.length() == 0, msg="validation failures write nothing")
  session.close()
}

///|
test "parse: --no-cache is accepted by generate and update and defaults off" {
  let generate_default = ac_generate_flags(["mw", "generate", "."])
  assert_false(generate_default.no_cache, msg="cache is on by default")
  let generate_no_cache = ac_generate_flags([
    "mw", "generate", ".", "--no-cache",
  ])
  assert_true(generate_no_cache.no_cache, msg="generate --no-cache parsed")
  match @cli.parse_args(["mw", "update", ".", "--no-cache"]) {
    Ok(@cli.Command::Update(flags)) =>
      assert_true(flags.no_cache, msg="update --no-cache parsed")
    Ok(_) => abort("expected Update command")
    Err(e) => abort("parse update --no-cache: " + e)
  }
  match @cli.parse_args(["mw", "validate", "--no-cache"]) {
    Err(_) => ()
    Ok(_) => fail("validate must reject --no-cache")
  }
}

///|
test "generate --json emits NDJSON progress events plus one run_finished line" {
  let session = ac_session()
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x", "--json",
  ])
  let (outcome, lines) = @cli.run_generate_persist_json_capture_fake(
    flags, session, fs, io,
  )
  assert_true(@cli.exit_code_of(outcome) == 0, msg="json run exits 0")
  assert_true(lines.length() > 0, msg="progress events are not dropped")
  assert_true(ac_lines_contain(lines, "\"kind\""), msg="events are NDJSON")
  assert_true(out.length() == 1, msg="exactly one terminal summary line")
  assert_true(
    ac_str_contains(out[0], "\"kind\":\"run_finished\""),
    msg="summary is run_finished",
  )
  assert_true(
    ac_str_contains(out[0], "\"command\":\"generate\""),
    msg="summary names the command",
  )
  assert_true(
    ac_str_contains(out[0], "\"exit_status\":0"),
    msg="summary records the exit status",
  )
  session.close()
}

///|
test "all-model-failure surfaces as a diagnosable provider error (exit 7)" {
  let session = ac_session_with(
    @spi.RecordingModelProvider::make(ac_caps(), []),
  )
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let flags = ac_generate_flags([
    "mw", "generate", ".", "--out", "wiki", "--model", "model-x",
  ])
  let outcome = @cli.run_generate_persist_fake(flags, session, fs, io)
  assert_true(
    @cli.exit_code_of(outcome) == 7,
    msg="all-model-failure maps to exit 7, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  assert_true(err.length() > 0, msg="failure is reported on stderr")
  assert_true(
    ac_lines_contain(err, "script exhausted"),
    msg="the error detail carries the model failure cause: " + ac_dump(err),
  )
  session.close()
}

///|
test "M1-3: search hit_details expose deterministic symbol without changing index bytes" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let rebuild = @cli.run_rebuild_index_persist_fake(
    ac_index_flags(["mw", "index", "rebuild", "."]),
    session,
    fs,
    io,
  )
  assert_true(@cli.exit_code_of(rebuild) == 0, msg="index rebuild exits 0")
  let chunks_before = match ac_find(files, ".moonwiki/index/chunks.jsonl") {
    Some(content) => content
    None => abort("chunks.jsonl missing")
  }
  let manifest_before = match ac_find(files, ".moonwiki/index/manifest.json") {
    Some(content) => content
    None => abort("manifest missing")
  }
  let bm25_manifest_before = match
    ac_find(files, ".moonwiki/index/bm25/manifest.json") {
    Some(content) => content
    None => abort("bm25 manifest missing")
  }
  assert_true(
    ac_str_contains(bm25_manifest_before, "\"content_digest\":"),
    msg="bm25 manifest carries content_digest",
  )
  assert_true(
    !ac_str_contains(chunks_before, "\"symbol\":"),
    msg="disk chunk format does not add symbol",
  )
  let (io1, out1, _err1) = @cli.capturing_stdio()
  let (search1, _lines1) = @cli.run_search_json_capture(
    ac_search_flags(["mw", "search", "a_index", ".", "--json"]),
    fs,
    session,
    io1,
  )
  assert_true(@cli.exit_code_of(search1) == 0, msg="search exits 0")
  assert_true(
    ac_str_contains(out1[0], "\"symbol\":\"a_index\""),
    msg="prebuilt hit_details carries declaration symbol: " + out1[0],
  )
  let (io2, out2, _err2) = @cli.capturing_stdio()
  let (search2, _lines2) = @cli.run_search_json_capture(
    ac_search_flags(["mw", "search", "a_index", ".", "--json"]),
    fs,
    session,
    io2,
  )
  assert_true(@cli.exit_code_of(search2) == 0, msg="repeat search exits 0")
  assert_eq(out1[0], out2[0], msg="repeated search output is byte-identical")
  let chunks_after = match ac_find(files, ".moonwiki/index/chunks.jsonl") {
    Some(content) => content
    None => abort("chunks.jsonl missing after search")
  }
  let manifest_after = match ac_find(files, ".moonwiki/index/manifest.json") {
    Some(content) => content
    None => abort("manifest missing after search")
  }
  let bm25_manifest_after = match
    ac_find(files, ".moonwiki/index/bm25/manifest.json") {
    Some(content) => content
    None => abort("bm25 manifest missing after search")
  }
  assert_eq(chunks_after, chunks_before, msg="chunks.jsonl unchanged")
  assert_eq(manifest_after, manifest_before, msg="manifest unchanged")
  assert_eq(
    bm25_manifest_after,
    bm25_manifest_before,
    msg="bm25 manifest/content_digest unchanged",
  )
  session.close()
}
