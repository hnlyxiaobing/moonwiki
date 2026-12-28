///|
fn str_search_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    ac_file(
      "README.md", "# Search Truth\n\nvisibletoken lives in the readme overview text.\n",
    ),
    ac_file("src/a.mbt", "///|\npub fn visibletoken() -> Int {\n  1\n}\n"),
    ac_file(
      "src/secret/hidden.mbt", "///|\npub fn hiddentoken() -> Int {\n  2\n}\n",
    ),
  ]
  ac_must_spi(@spi.FakeGitAccess::make(files, None, None), "search truth git")
}

///|
fn str_search_session() -> @session.Session[
  @spi.FakeGitAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
] {
  let model = @spi.RecordingModelProvider::make(ac_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(ac_emb_caps(), [])
  @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "en"),
    str_search_git(),
    model,
    embedding,
  )
}

///|
fn str_set_file(
  files : Array[(String, String)],
  path : String,
  content : String,
) -> Unit {
  let mut replaced = false
  let mut i = 0
  while i < files.length() {
    if files[i].0 == path {
      files[i] = (path, content)
      replaced = true
    }
    i = i + 1
  }
  if !replaced {
    files.push((path, content))
  }
}

///|
fn str_remove_file(files : Array[(String, String)], path : String) -> Unit {
  let kept : Array[(String, String)] = []
  for pair in files {
    if pair.0 != path {
      kept.push(pair)
    }
  }
  files.clear()
  for pair in kept {
    files.push(pair)
  }
}

///|
fn str_search_json(
  args : Array[String],
  fs : @cli.FakeFileSystem,
  session : @session.Session[
    @spi.FakeGitAccess,
    @spi.RecordingModelProvider,
    @spi.RecordingEmbeddingProvider,
  ],
) -> (Int32, String, Array[String]) {
  let (io, out, err) = @cli.capturing_stdio()
  let (outcome, _lines) = @cli.run_search_json_capture(
    ac_search_flags(args),
    fs,
    session,
    io,
  )
  (@cli.exit_code_of(outcome), if out.length() > 0 { out[0] } else { "" }, err)
}

///|
test "search truth: repository narrowing bypasses the prebuilt index with zero calls" {
  let session = str_search_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let rebuilt = @cli.run_rebuild_index_persist_fake(
    ac_index_flags(["mw", "index", "rebuild", "."]),
    session,
    fs,
    io,
  )
  assert_eq(@cli.exit_code_of(rebuilt), 0, msg=ac_dump(err))
  let (code0, summary0, _err0) = str_search_json(
    ["mw", "search", "hiddentoken", ".", "--json"],
    fs,
    session,
  )
  assert_eq(code0, 0)
  assert_true(summary0.contains("\"index_source\":\"prebuilt\""), msg=summary0)
  assert_true(
    summary0.contains("\"hits\":1"),
    msg="excluded file is present in the prebuilt index: " + summary0,
  )
  str_set_file(
    files, ".moonwiki.toml", "[repository]\nexclude = [\"src/secret/**\"]\n",
  )
  let (code1, summary1, _err1) = str_search_json(
    ["mw", "search", "hiddentoken", ".", "--json"],
    fs,
    session,
  )
  assert_eq(code1, 0)
  assert_true(
    summary1.contains("\"index_source\":\"memory\""),
    msg="narrowing must rebuild from source instead of the stale prebuilt index: " +
      summary1,
  )
  assert_true(
    summary1.contains("\"hits\":0"),
    msg="excluded file is not visible: " + summary1,
  )
  let (code2, summary2, _err2) = str_search_json(
    ["mw", "search", "visibletoken", ".", "--json"],
    fs,
    session,
  )
  assert_eq(code2, 0)
  assert_true(summary2.contains("\"index_source\":\"memory\""), msg=summary2)
  assert_true(
    !summary2.contains("\"hits\":0"),
    msg="visible file still hits under narrowing: " + summary2,
  )
  session.close()
}

///|
test "search truth: prebuilt manifest complete=false marks results partial and corrupt falls back" {
  let session = str_search_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let rebuilt = @cli.run_rebuild_index_persist_fake(
    ac_index_flags(["mw", "index", "rebuild", "."]),
    session,
    fs,
    io,
  )
  assert_eq(@cli.exit_code_of(rebuilt), 0, msg=ac_dump(err))
  let manifest_path = ".moonwiki/index/manifest.json"
  let manifest = match ac_find(files, manifest_path) {
    Some(text) => text
    None => abort("index manifest missing")
  }
  assert_true(
    manifest.contains("\"complete\":true"),
    msg="fixture manifest records complete=true: " + manifest,
  )
  str_set_file(
    files,
    manifest_path,
    manifest.replace_all(old="\"complete\":true", new="\"complete\":false"),
  )
  let (code, summary, _err) = str_search_json(
    ["mw", "search", "visibletoken", ".", "--json"],
    fs,
    session,
  )
  assert_eq(code, 0)
  assert_true(
    summary.contains("\"index_source\":\"prebuilt\""),
    msg="complete=false still uses the prebuilt index: " + summary,
  )
  assert_true(
    summary.contains("\"partial\":true"),
    msg="complete=false marks the result partial: " + summary,
  )
  assert_true(
    summary.contains(
      "search index is partial (prebuilt index manifest complete=false)",
    ),
    msg="partial warning is emitted: " + summary,
  )
  str_set_file(files, manifest_path, "{ corrupt json")
  let (code2, summary2, _err2) = str_search_json(
    ["mw", "search", "visibletoken", ".", "--json"],
    fs,
    session,
  )
  assert_eq(code2, 0)
  assert_true(
    summary2.contains("\"index_source\":\"memory\""),
    msg="corrupt outer manifest falls back to memory: " + summary2,
  )
  assert_true(
    summary2.contains("prebuilt index manifest is corrupt; rebuilt from source"),
    msg="corrupt manifest warning present: " + summary2,
  )
  str_remove_file(files, manifest_path)
  session.close()
}
