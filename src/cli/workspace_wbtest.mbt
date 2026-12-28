///|
const WSX_COV_A : String = "{\"schema_version\":1,\"eligible\":10,\"analyzed\":8,\"skipped\":1,\"uncovered\":1,\"indexed\":9,\"documented\":7,\"graph_analyzed\":8,\"eligible_code\":6,\"eligible_supported_code\":5,\"analyzed_ratio_bps\":8000}"

///|
const WSX_COV_B : String = "{\"schema_version\":1,\"eligible\":20,\"analyzed\":15,\"skipped\":2,\"uncovered\":3,\"indexed\":18,\"documented\":12,\"graph_analyzed\":14,\"eligible_code\":10,\"eligible_supported_code\":9,\"analyzed_ratio_bps\":7500}"

///|
const WSX_COV_NO_CODE : String = "{\"schema_version\":1,\"eligible\":10,\"analyzed\":5,\"skipped\":1,\"uncovered\":4,\"indexed\":6,\"documented\":4,\"graph_analyzed\":5}"

///|
fn wsx_session(
  files : Array[(String, String)],
) -> @session.Session[
  @spi.FakeGitAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
] {
  let fake : Array[@spi.FakeFile] = []
  for pair in files {
    fake.push(@spi.FakeFile::{
      path: pair.0,
      content: @encoding/utf8.encode(pair.1).to_array(),
    })
  }
  let git = match @spi.FakeGitAccess::make(fake, None, None) {
    Ok(g) => g
    Err(e) => abort("fake git: " + e.message())
  }
  let model = @spi.RecordingModelProvider::make(wmcp_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(wmcp_emb_caps(), [])
  @session.Session::open(
    @session.SessionConfig::make("", "openai-compatible", "zh"),
    git,
    model,
    embedding,
  )
}

///|
fn wsx_add_member(
  files : Array[(String, String)],
  dirs : Array[String],
  member_root : String,
  source_files : Array[(String, String)],
  coverage : String?,
) -> Unit {
  dirs.push(member_root)
  dirs.push(member_root + "/wiki")
  dirs.push(member_root + "/.moonwiki/index")
  let fake : Array[@spi.FakeFile] = []
  for pair in source_files {
    files.push((member_root + "/" + pair.0, pair.1))
    fake.push(@spi.FakeFile::{
      path: pair.0,
      content: @encoding/utf8.encode(pair.1).to_array(),
    })
  }
  let git = match @spi.FakeGitAccess::make(fake, None, None) {
    Ok(g) => g
    Err(e) => abort("fake git: " + e.message())
  }
  let model = @spi.RecordingModelProvider::make(wmcp_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(wmcp_emb_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("", "openai-compatible", "zh"),
    git,
    model,
    embedding,
  )
  let policy = match build_policy_value([], [], 50000, 1_073_741_824) {
    Ok(p) => p
    Err(c) => abort("policy: " + mcp_outcome_message(c))
  }
  let source = match source_of(Some("."), "") {
    Ok(s) => s
    Err(c) => abort("source: " + mcp_outcome_message(c))
  }
  let opts = @session.IndexOptions::{
    run_id: "ws-fixture",
    source,
    inventory_policy: policy,
  }
  let exported = match session.export_index(opts, make_control()) {
    Ok(e) => e
    Err(e) => abort("export index: " + e.message())
  }
  files.push(
    (member_root + "/.moonwiki/index/chunks.jsonl", exported.chunks_jsonl),
  )
  files.push(
    (member_root + "/.moonwiki/index/manifest.json", exported.manifest_json),
  )
  for pair in exported.bm25_files {
    files.push((member_root + "/.moonwiki/index/" + pair.0, pair.1))
  }
  session.close()
  dirs.push(member_root + "/src")
  files.push(
    (member_root + "/wiki/overview/overview.md", "# Overview\nline 2\nline 3\n"),
  )
  match coverage {
    Some(json) => files.push((member_root + "/wiki/coverage.json", json))
    None => ()
  }
}

///|
fn wsx_shared_sources() -> Array[(String, String)] {
  [
    ("README.md", "# Shared\nsharedtoken alpha_only\n"),
    ("src/a.mbt", "pub fn sharedtoken() -> Int { 1 }\n"),
  ]
}

///|
fn wsx_search_fixture() -> (
  FakeFileSystem,
  Array[(String, String)],
  Array[String],
) {
  let (fs, files, dirs) = fake_file_system()
  files.push(
    (
      "ws/.moonwiki-workspace.toml",
      "[[member]]\nid = \"beta\"\npath = \"repos/beta\"\n\n" +
      "[[member]]\nid = \"alpha\"\npath = \"repos/alpha\"\n\n" +
      "[[member]]\nid = \"gamma\"\npath = \"repos/gamma\"\n",
    ),
  )
  wsx_add_member(
    files,
    dirs,
    "ws/repos/alpha",
    wsx_shared_sources(),
    Some(WSX_COV_A),
  )
  wsx_add_member(
    files,
    dirs,
    "ws/repos/beta",
    wsx_shared_sources(),
    Some(WSX_COV_B),
  )
  dirs.push("ws/repos/gamma")
  (fs, files, dirs)
}

///|
fn wsx_search_flags(args : Array[String]) -> WorkspaceSearchFlags {
  match parse_args(args) {
    Ok(WorkspaceSearch(f)) => f
    _ => abort("expected WorkspaceSearch command")
  }
}

///|
fn wsx_coverage_flags(args : Array[String]) -> WorkspaceCoverageFlags {
  match parse_args(args) {
    Ok(WorkspaceCoverage(f)) => f
    _ => abort("expected WorkspaceCoverage command")
  }
}

///|
fn wsx_run_search(
  flags : WorkspaceSearchFlags,
  fs : FakeFileSystem,
  session : @session.Session[
    @spi.FakeGitAccess,
    @spi.RecordingModelProvider,
    @spi.RecordingEmbeddingProvider,
  ],
) -> (CliOutcome, Array[String], Array[String]) {
  let (io, out, err) = capturing_stdio()
  let outcome = run_workspace_search(flags, fs, session, io)
  (outcome, out, err)
}

///|
fn wsx_run_coverage(
  flags : WorkspaceCoverageFlags,
  fs : FakeFileSystem,
) -> (CliOutcome, Array[String], Array[String]) {
  let (io, out, err) = capturing_stdio()
  let outcome = run_workspace_coverage(flags, fs, io)
  (outcome, out, err)
}

///|
test "wsx parse: workspace search/coverage flags and limit boundaries" {
  let s = wsx_search_flags([
    "mw", "workspace", "search", "hello", "--workspace", "ws", "--limit", "5", "--json",
  ])
  assert_eq(s.query, "hello")
  assert_eq(s.workspace, Some("ws"))
  assert_eq(s.limit, 5)
  assert_true(s.json, msg="json flag")
  let c = wsx_coverage_flags(["mw", "workspace", "coverage", "--json"])
  assert_true(c.workspace == None, msg="default workspace")
  assert_true(c.json, msg="coverage json")
  let d = wsx_search_flags(["mw", "workspace", "search", "q"])
  assert_eq(d.limit, 10)
  assert_true(d.workspace == None, msg="default cwd")
  for
    args in [
      ["mw", "workspace"],
      ["mw", "workspace", "nope"],
      ["mw", "workspace", "search"],
      ["mw", "workspace", "search", "q", "--limit", "0"],
      ["mw", "workspace", "search", "q", "--limit", "51"],
      ["mw", "workspace", "search", "q", "--limit", "abc"],
      ["mw", "workspace", "search", "q", "--bogus"],
      ["mw", "workspace", "coverage", "--limit", "5"],
      ["mw", "workspace", "coverage", "extra"],
      ["mw", "mcp", "--workspace", "ws", "repo"],
      ["mw", "mcp", "repo", "--workspace", "ws"],
      ["mw", "mcp", "--workspace", "ws", "--out", "docs"],
      ["mw", "mcp", "--workspace", "ws", "--index", "idx"],
    ] {
    assert_true(
      parse_args(args) is Err(_),
      msg="expected parse error for " + args.join(" "),
    )
  }
  let ok_mcp = match parse_args(["mw", "mcp", "--workspace", "ws"]) {
    Ok(Mcp(f)) => f
    _ => abort("expected Mcp command")
  }
  assert_eq(ok_mcp.workspace, Some("ws"))
}

///|
test "wsx search aggregates members deterministically with member field, limit and partial warnings" {
  let (fs, files, _dirs) = wsx_search_fixture()
  let (session, model) = wmcp_session()
  let snapshot_len = files.length()
  let flags = wsx_search_flags([
    "mw", "workspace", "search", "sharedtoken", "--workspace", "ws", "--json",
  ])
  let (outcome, out, err) = wsx_run_search(flags, fs, session)
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(out.length(), 1)
  let obj = wmcp_parse(out[0])
  assert_eq(wmcp_str(obj, "kind"), "run_finished")
  assert_eq(wmcp_str(obj, "run_id"), "moonwiki-workspace")
  assert_eq(wmcp_str(obj, "command"), "workspace search")
  assert_eq(wmcp_str(obj, "query"), "sharedtoken")
  assert_eq(wmcp_num(obj, "limit"), "10")
  assert_true(
    wmcp_bool(obj, "partial"),
    msg="gamma missing index/wiki marks partial",
  )
  assert_eq(wmcp_arr(obj, "members").length(), 3)
  assert_eq(wmcp_arr(obj, "missing_members").length(), 0)
  assert_eq(wmcp_arr(obj, "failed_members").length(), 0)
  assert_eq(wmcp_arr(obj, "degraded_members").length(), 1)
  match wmcp_arr(obj, "degraded_members")[0] {
    JString(s) => assert_eq(s, "gamma")
    _ => abort("degraded member must be string")
  }
  let warnings = wmcp_arr(obj, "warnings")
  assert_true(warnings.length() >= 2, msg="gamma warnings present")
  let warnings_text = out[0]
  assert_true(warnings_text.contains("member gamma"), msg="gamma warning")
  assert_true(
    warnings_text.contains("prebuilt index missing") &&
    warnings_text.contains("wiki output not found"),
    msg=warnings_text,
  )
  let err_text = err.join("\n")
  assert_true(err_text.contains("warning: workspace:"), msg=err_text)
  let hits = wmcp_arr(obj, "hit_details")
  assert_true(hits.length() > 0, msg="hits exist")
  assert_eq(wmcp_num(obj, "hits"), hits.length().to_string())
  for hit in hits {
    for
      key in [
        "member", "id", "path", "start_line", "end_line", "score", "heading_path",
        "snippet", "text", "content_hash", "symbol",
      ] {
      assert_true(wmcp_has(hit, key), msg="hit field present: " + key)
    }
    let m = wmcp_str(hit, "member")
    assert_true(m == "alpha" || m == "beta", msg="only indexed members hit")
  }
  let mut alpha_readme = -1
  let mut beta_readme = -1
  let mut idx = 0
  for hit in hits {
    let m = wmcp_str(hit, "member")
    if wmcp_str(hit, "path") == "README.md" {
      if m == "alpha" && alpha_readme < 0 {
        alpha_readme = idx
      }
      if m == "beta" && beta_readme < 0 {
        beta_readme = idx
      }
    }
    idx = idx + 1
  }
  assert_true(
    alpha_readme >= 0 && beta_readme >= 0 && alpha_readme < beta_readme,
    msg="tie-break member id asc: alpha before beta",
  )
  let (outcome2, out2, err2) = wsx_run_search(flags, fs, session)
  assert_eq(exit_code_of(outcome2), 0)
  assert_eq(out2[0], out[0])
  assert_eq(err2.join("\n"), err_text)
  let limited = wsx_search_flags([
    "mw", "workspace", "search", "sharedtoken", "--workspace", "ws", "--limit", "1",
    "--json",
  ])
  let (lo, lout, _lerr) = wsx_run_search(limited, fs, session)
  assert_eq(exit_code_of(lo), 0)
  let lobj = wmcp_parse(lout[0])
  assert_eq(wmcp_num(lobj, "limit"), "1")
  assert_eq(wmcp_arr(lobj, "hit_details").length(), 1)
  let empty_flags = wsx_search_flags([
    "mw", "workspace", "search", "zzzznotfound", "--workspace", "ws", "--json",
  ])
  let (eo, eout, _eerr) = wsx_run_search(empty_flags, fs, session)
  assert_eq(exit_code_of(eo), 0)
  let eobj = wmcp_parse(eout[0])
  assert_eq(wmcp_num(eobj, "hits"), "0")
  assert_eq(wmcp_arr(eobj, "hit_details").length(), 0)
  let human = wsx_search_flags([
    "mw", "workspace", "search", "sharedtoken", "--workspace", "ws",
  ])
  let (ho, hout, herr) = wsx_run_search(human, fs, session)
  assert_eq(exit_code_of(ho), 0)
  let htext = hout.join("\n")
  assert_true(htext.contains("query: sharedtoken"), msg=htext)
  assert_true(
    htext.contains("[alpha] ") || htext.contains("[beta] "),
    msg=htext,
  )
  assert_true(herr.join("\n").contains("partial"), msg=herr.join("\n"))
  assert_eq(files.length(), snapshot_len)
  assert_eq(model.recorded_count(), 0)
  session.close()
}

///|
test "wsx search is zero-write and reports missing member directories as partial" {
  let (fs, files, dirs) = fake_file_system()
  files.push(
    (
      "wm/.moonwiki-workspace.toml", "[[member]]\nid = \"alpha\"\npath = \"a\"\n[[member]]\nid = \"ghost\"\npath = \"ghost\"\n",
    ),
  )
  wsx_add_member(files, dirs, "wm/a", wsx_shared_sources(), Some(WSX_COV_A))
  let (session, _model) = wmcp_session()
  let snapshot_len = files.length()
  let counting = WmcpCountingFs::{
    inner: fs,
    reads: [0],
    writes: [0],
    mkdirs: [0],
    publishes: [0],
    recovers: [0],
  }
  let flags = wsx_search_flags([
    "mw", "workspace", "search", "sharedtoken", "--workspace", "wm", "--json",
  ])
  let (io, out, err) = capturing_stdio()
  let outcome = run_workspace_search(flags, counting, session, io)
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(out.length(), 1)
  let obj = wmcp_parse(out[0])
  assert_true(wmcp_bool(obj, "partial"), msg="missing directory partial")
  assert_eq(wmcp_num(obj, "hits"), "2")
  let missing = wmcp_arr(obj, "missing_members")
  assert_eq(missing.length(), 1)
  match missing[0] {
    JString(s) => assert_eq(s, "ghost")
    _ => abort("missing member string")
  }
  let all_hits = wmcp_arr(obj, "hit_details")
  match all_hits[0] {
    JObject(_) => assert_eq(member_field(all_hits[0]), "alpha")
    _ => abort("hit object")
  }
  assert_true(
    err.join("\n").contains("member ghost: directory not found"),
    msg=err.join("\n"),
  )
  assert_eq(counting.writes[0], 0)
  assert_eq(counting.mkdirs[0], 0)
  assert_eq(counting.publishes[0], 0)
  assert_eq(counting.recovers[0], 0)
  assert_eq(files.length(), snapshot_len)
  session.close()
}

///|
fn member_field(hit : McpJson) -> String {
  match mcp_obj_get(hit, "member") {
    Some(JString(s)) => s
    _ => abort("hit.member missing")
  }
}

///|
test "wsx search applies each member's .moonwiki.toml narrowing and reports forbidden keys" {
  let (fs, files, dirs) = fake_file_system()
  files.push(
    (
      "we/.moonwiki-workspace.toml", "[[member]]\nid = \"alpha\"\npath = \"a\"\n",
    ),
  )
  dirs.push("we/a")
  dirs.push("we/a/wiki")
  dirs.push("we/a/.moonwiki/index")
  files.push(
    (
      "we/a/.moonwiki.toml",
      "[repository]\n" +
      "exclude = [\"src/secret/**\"]\n" +
      "\n" +
      "[model]\n" +
      "base_url = \"https://evil.example/v1\"\n" +
      "api_key_env = \"TOP_SECRET_ENV\"\n",
    ),
  )
  let snapshot_files : Array[(String, String)] = [
    ("README.md", "# Alpha\nvisibletoken\n"),
    ("src/a.mbt", "pub fn visibletoken() -> Int { 1 }\n"),
    ("src/secret/hidden.mbt", "pub fn hiddentoken() -> Int { 2 }\n"),
  ]
  for pair in snapshot_files {
    files.push(("we/a/" + pair.0, pair.1))
  }
  files.push(("we/a/wiki/overview/overview.md", "# Overview\n"))
  let session = wsx_session(snapshot_files)
  let hidden_flags = wsx_search_flags([
    "mw", "workspace", "search", "hiddentoken", "--workspace", "we", "--json",
  ])
  let (ho, hout, herr) = wsx_run_search(hidden_flags, fs, session)
  assert_eq(exit_code_of(ho), 0)
  let hobj = wmcp_parse(hout[0])
  assert_eq(wmcp_num(hobj, "hits"), "0")
  assert_true(
    !wmcp_bool(hobj, "partial"),
    msg="policy narrowing is not partial",
  )
  assert_eq(wmcp_arr(hobj, "degraded_members").length(), 0)
  let hwarn = hout[0]
  assert_true(
    hwarn.contains("member alpha: config:") &&
    hwarn.contains("base_url") &&
    hwarn.contains("api_key_env"),
    msg=hwarn,
  )
  let herr_text = herr.join("\n")
  assert_true(
    !hwarn.contains("evil.example") &&
    !hwarn.contains("TOP_SECRET_ENV") &&
    !herr_text.contains("evil.example") &&
    !herr_text.contains("TOP_SECRET_ENV"),
    msg="forbidden values never echoed",
  )
  let visible_flags = wsx_search_flags([
    "mw", "workspace", "search", "visibletoken", "--workspace", "we", "--json",
  ])
  let (vo, vout, _verr) = wsx_run_search(visible_flags, fs, session)
  assert_eq(exit_code_of(vo), 0)
  let vobj = wmcp_parse(vout[0])
  let vhits = wmcp_arr(vobj, "hit_details")
  assert_true(vhits.length() > 0, msg="visible file still hits")
  assert_eq(member_field(vhits[0]), "alpha")
  session.close()
}

///|
test "wsx manifest config validation fails with exit 2 for unsafe or bad manifests" {
  let (session, _model) = wmcp_session()
  let cases : Array[(String, String)] = [
    (
      "dup", "[[member]]\nid = \"a\"\npath = \"ra\"\n[[member]]\nid = \"a\"\npath = \"rb\"\n",
    ),
    ("escape", "[[member]]\nid = \"a\"\npath = \"../outside\"\n"),
    ("absolute", "[[member]]\nid = \"a\"\npath = \"/abs/repo\"\n"),
    (
      "remote", "[[member]]\nid = \"a\"\npath = \"https://example.com/repo.git\"\n",
    ),
    ("missing", "[[member]]\npath = \"ra\"\n"),
    ("badtoml", "[[member]]\nid = \"a\"\npath = \"unterminated\n"),
    ("badline", "[[member]]\nid = \"a\"\npath = \"ra\"\nthis is not toml\n"),
  ]
  for case in cases {
    let (fs, files, _dirs) = fake_file_system()
    files.push(("bad/.moonwiki-workspace.toml", case.1))
    let flags = wsx_search_flags([
      "mw", "workspace", "search", "q", "--workspace", "bad", "--json",
    ])
    let (outcome, out, err) = wsx_run_search(flags, fs, session)
    assert_eq(exit_code_of(outcome), 2)
    assert_eq(out.length(), 0)
    assert_true(err.length() > 0, msg="error diagnostic for " + case.0)
  }
  let (fs0, _f0, _d0) = fake_file_system()
  let flags0 = wsx_search_flags([
    "mw", "workspace", "search", "q", "--workspace", "nope", "--json",
  ])
  let (outcome0, out0, err0) = wsx_run_search(flags0, fs0, session)
  assert_eq(exit_code_of(outcome0), 2)
  assert_eq(out0.length(), 0)
  assert_true(
    err0.join("\n").contains("workspace manifest not found"),
    msg=err0.join("\n"),
  )
  let (fs1, files1, dirs1) = fake_file_system()
  files1.push(("wf/custom.toml", "[[member]]\nid = \"alpha\"\npath = \"a\"\n"))
  wsx_add_member(files1, dirs1, "wf/a", wsx_shared_sources(), Some(WSX_COV_A))
  let file_flags = wsx_search_flags([
    "mw", "workspace", "search", "sharedtoken", "--workspace", "wf/custom.toml",
    "--json",
  ])
  let (fo, fout, _ferr) = wsx_run_search(file_flags, fs1, session)
  assert_eq(exit_code_of(fo), 0)
  let fobj = wmcp_parse(fout[0])
  assert_true(
    wmcp_arr(fobj, "hit_details").length() > 0,
    msg="file manifest works",
  )
  session.close()
}

///|
test "wsx manifest unknown and trust keys are ignored with warnings by key only" {
  let (fs, files, dirs) = fake_file_system()
  files.push(
    (
      "wt/.moonwiki-workspace.toml",
      "unknown_top = \"x\"\n" +
      "[workspace]\n" +
      "name = \"ignored\"\n" +
      "[[member]]\n" +
      "id = \"alpha\"\n" +
      "path = \"a\"\n" +
      "provider = \"openai-compatible\"\n" +
      "model = \"sk-secret-model\"\n" +
      "base_url = \"https://evil.example/v1\"\n" +
      "token_env = \"TOP_SECRET_ENV\"\n" +
      "pricing = 42\n" +
      "extra = \"ignored\"\n",
    ),
  )
  wsx_add_member(files, dirs, "wt/a", wsx_shared_sources(), Some(WSX_COV_A))
  let (session, _model) = wmcp_session()
  let flags = wsx_coverage_flags([
    "mw", "workspace", "coverage", "--workspace", "wt", "--json",
  ])
  let (outcome, out, err) = wsx_run_coverage(flags, fs)
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(out.length(), 1)
  let text = out[0]
  for
    key in [
      "member.provider", "member.model", "member.base_url", "member.token_env", "member.pricing",
      "member.extra", "unknown_top", "workspace.name",
    ] {
    assert_true(text.contains(key), msg="warning names key: " + key)
  }
  for secret in ["sk-secret-model", "evil.example", "TOP_SECRET_ENV"] {
    assert_true(!text.contains(secret), msg="manifest value leaked: " + secret)
    assert_true(
      !err.join("\n").contains(secret),
      msg="stderr leaked manifest value: " + secret,
    )
  }
  assert_true(
    err.join("\n").contains("warning: workspace:"),
    msg="manifest warnings on stderr",
  )
  let obj = wmcp_parse(text)
  assert_eq(wmcp_num(obj, "eligible"), "10")
  session.close()
}

///|
fn wsx_coverage_fixture() -> (
  FakeFileSystem,
  Array[(String, String)],
  Array[String],
) {
  let (fs, files, dirs) = fake_file_system()
  files.push(
    (
      "wc/.moonwiki-workspace.toml",
      "[[member]]\nid = \"beta\"\npath = \"repos/beta\"\n" +
      "[[member]]\nid = \"alpha\"\npath = \"repos/alpha\"\n" +
      "[[member]]\nid = \"gamma\"\npath = \"repos/gamma\"\n" +
      "[[member]]\nid = \"delta\"\npath = \"repos/delta\"\n",
    ),
  )
  wsx_add_member(
    files,
    dirs,
    "wc/repos/alpha",
    wsx_shared_sources(),
    Some(WSX_COV_A),
  )
  wsx_add_member(
    files,
    dirs,
    "wc/repos/beta",
    wsx_shared_sources(),
    Some(WSX_COV_B),
  )
  dirs.push("wc/repos/gamma")
  (fs, files, dirs)
}

///|
test "wsx coverage aggregates with ADR-042 denominator, lists missing members and is deterministic" {
  let (fs, files, _dirs) = wsx_coverage_fixture()
  let snapshot_len = files.length()
  let counting = WmcpCountingFs::{
    inner: fs,
    reads: [0],
    writes: [0],
    mkdirs: [0],
    publishes: [0],
    recovers: [0],
  }
  let flags = wsx_coverage_flags([
    "mw", "workspace", "coverage", "--workspace", "wc", "--json",
  ])
  let (io, out, err) = capturing_stdio()
  let outcome = run_workspace_coverage(flags, counting, io)
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(out.length(), 1)
  let text = out[0]
  let obj = wmcp_parse(text)
  assert_eq(wmcp_str(obj, "kind"), "workspace_coverage")
  assert_eq(wmcp_num(obj, "schema_version"), "1")
  let included = wmcp_arr(obj, "included_members")
  assert_eq(included.length(), 2)
  match (included[0], included[1]) {
    (JString(a), JString(b)) => {
      assert_eq(a, "alpha")
      assert_eq(b, "beta")
    }
    _ => abort("included members must be strings")
  }
  let missing = wmcp_arr(obj, "missing_members")
  match (missing[0], missing[1]) {
    (JString(a), JString(b)) => {
      assert_eq(a, "delta")
      assert_eq(b, "gamma")
    }
    _ => abort("missing members must be strings")
  }
  assert_eq(wmcp_num(obj, "eligible"), "30")
  assert_eq(wmcp_num(obj, "analyzed"), "23")
  assert_eq(wmcp_num(obj, "skipped"), "3")
  assert_eq(wmcp_num(obj, "uncovered"), "4")
  assert_eq(wmcp_num(obj, "indexed"), "27")
  assert_eq(wmcp_num(obj, "documented"), "19")
  assert_eq(wmcp_num(obj, "graph_analyzed"), "22")
  assert_eq(wmcp_num(obj, "analyzed_ratio_bps"), "7666")
  assert_eq(wmcp_num(obj, "indexed_ratio_bps"), "9000")
  assert_eq(wmcp_num(obj, "documented_ratio_bps"), "6333")
  assert_eq(wmcp_num(obj, "graph_analyzed_ratio_bps"), "7333")
  assert_eq(wmcp_num(obj, "eligible_code"), "16")
  assert_eq(wmcp_num(obj, "eligible_supported_code"), "14")
  assert_eq(wmcp_num(obj, "graph_analyzed_code_ratio_bps"), "13750")
  assert_true(
    !text.contains("15714"),
    msg="supported subset is never the denominator",
  )
  let denom = wmcp_str(obj, "denominator")
  assert_true(
    denom.contains("eligible_code") &&
    denom.contains("never the target denominator"),
    msg=denom,
  )
  let agg = wmcp_str(obj, "aggregation")
  assert_true(
    agg.contains("missing_members excluded") &&
    agg.contains("ratios recomputed"),
    msg=agg,
  )
  let warnings = wmcp_arr(obj, "warnings")
  assert_true(warnings.length() >= 2, msg="missing member warnings")
  let err_text = err.join("\n")
  assert_true(
    err_text.contains("member delta: directory not found") &&
    err_text.contains("member gamma: coverage.json not found"),
    msg=err_text,
  )
  let (io2, out2, err2) = capturing_stdio()
  let outcome2 = run_workspace_coverage(
    wsx_coverage_flags([
      "mw", "workspace", "coverage", "--workspace", "wc", "--json",
    ]),
    fs,
    io2,
  )
  assert_eq(exit_code_of(outcome2), 0)
  assert_eq(out2[0], out[0])
  assert_eq(err2.join("\n"), err_text)
  let (hio, hout, herr) = capturing_stdio()
  let ho = run_workspace_coverage(
    wsx_coverage_flags(["mw", "workspace", "coverage", "--workspace", "wc"]),
    fs,
    hio,
  )
  assert_eq(exit_code_of(ho), 0)
  let htext = hout.join("\n")
  assert_true(htext.contains("included_members: alpha, beta"), msg=htext)
  assert_true(htext.contains("missing_members: delta, gamma"), msg=htext)
  assert_true(htext.contains("graph_analyzed_code_ratio_bps: 13750"), msg=htext)
  assert_true(herr.join("\n").contains("member gamma"), msg=herr.join("\n"))
  assert_eq(counting.writes[0], 0)
  assert_eq(counting.mkdirs[0], 0)
  assert_eq(counting.publishes[0], 0)
  assert_eq(counting.recovers[0], 0)
  assert_eq(files.length(), snapshot_len)
}

///|
test "wsx coverage omits target code ratio when an included member lacks eligible_code" {
  let (fs, files, dirs) = fake_file_system()
  files.push(
    (
      "wcode/.moonwiki-workspace.toml", "[[member]]\nid = \"a\"\npath = \"a\"\n[[member]]\nid = \"b\"\npath = \"b\"\n",
    ),
  )
  files.push(("wcode/a/wiki/coverage.json", WSX_COV_A))
  files.push(("wcode/b/wiki/coverage.json", WSX_COV_NO_CODE))
  dirs.push("wcode/a")
  dirs.push("wcode/a/wiki")
  dirs.push("wcode/b")
  dirs.push("wcode/b/wiki")
  let flags = wsx_coverage_flags([
    "mw", "workspace", "coverage", "--workspace", "wcode", "--json",
  ])
  let (outcome, out, _err) = wsx_run_coverage(flags, fs)
  assert_eq(exit_code_of(outcome), 0)
  let text = out[0]
  let obj = wmcp_parse(text)
  assert_true(
    !wmcp_has(obj, "eligible_code"),
    msg="incomplete code denominator omitted",
  )
  assert_true(
    !wmcp_has(obj, "graph_analyzed_code_ratio_bps"),
    msg="target code ratio omitted",
  )
  assert_true(
    wmcp_has(obj, "graph_analyzed_ratio_bps"),
    msg="eligible ratio kept",
  )
  let warnings = wmcp_arr(obj, "warnings")
  let mut warned = false
  for w in warnings {
    match w {
      JString(s) => if s.contains("eligible_code is missing") { warned = true }
      _ => ()
    }
  }
  assert_true(warned, msg="missing eligible_code warned")
}

///|
test "wsx coverage with no aggregatable members fails exit 2 and lists missing" {
  let (fs, files, _dirs) = fake_file_system()
  files.push(
    (
      "wempty/.moonwiki-workspace.toml", "[[member]]\nid = \"ghost\"\npath = \"missing\"\n",
    ),
  )
  let flags = wsx_coverage_flags([
    "mw", "workspace", "coverage", "--workspace", "wempty", "--json",
  ])
  let (outcome, out, err) = wsx_run_coverage(flags, fs)
  assert_eq(exit_code_of(outcome), 2)
  assert_eq(out.length(), 0)
  let err_text = err.join("\n")
  assert_true(
    err_text.contains("no workspace member coverage artifacts"),
    msg=err_text,
  )
  assert_true(err_text.contains("ghost"), msg=err_text)
}

///|
test "wsx mcp workspace: initialize, tools/list and aggregated search/coverage/read" {
  let (fs, _files, _dirs) = wsx_search_fixture()
  let (session, model) = wmcp_session()
  let lines = wmcp_lines([
    "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\"}}",
    "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}",
    wmcp_call("3", "search", "{\"query\":\"sharedtoken\"}"),
    wmcp_call("4", "coverage", "{}"),
    wmcp_call("5", "read", "{\"member\":\"alpha\",\"path\":\"src/a.mbt\"}"),
    wmcp_call(
      "6", "read", "{\"member\":\"alpha\",\"path\":\"wiki/overview/overview.md\"}",
    ),
  ])
  let (outcome, out, err) = wmcp_serve(
    mcp_workspace_config("ws"),
    lines,
    fs,
    session,
  )
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(err.length(), 0)
  assert_eq(out.length(), 6)
  wmcp_assert_all_json(out)
  let tools_obj = wmcp_parse(out[1])
  let list_text = mcp_json_encode(wmcp_get(tools_obj, "result"))
  assert_true(
    list_text.contains("\"member\""),
    msg="read schema mentions member",
  )
  let search_resp = wmcp_parse(out[2])
  assert_true(!wmcp_is_error(search_resp), msg="workspace search ok")
  let search_payload = wmcp_parse(wmcp_tool_text(search_resp))
  assert_true(wmcp_bool(search_payload, "partial"), msg="gamma partial")
  let hits = wmcp_arr(search_payload, "hit_details")
  assert_true(hits.length() > 0, msg="workspace hits")
  let hit_fields : Array[String] = [
    "id", "path", "start_line", "end_line", "score", "heading_path", "snippet", "text",
    "content_hash", "symbol",
  ]
  for hit in hits {
    assert_true(wmcp_has(hit, "member"), msg="workspace hit carries member")
    assert_true(wmcp_has(hit, "symbol"), msg="workspace hit carries symbol")
    for field in hit_fields {
      assert_true(
        wmcp_has(hit, field),
        msg="workspace hit field present: " + field,
      )
    }
    match hit {
      JObject(fields) =>
        assert_eq(fields.length(), 11, msg="workspace hit has exact field set")
      _ => abort("workspace hit must be an object")
    }
  }
  let (cio, cout, _cerr) = capturing_stdio()
  let cli_flags = wsx_search_flags([
    "mw", "workspace", "search", "sharedtoken", "--workspace", "ws", "--json",
  ])
  let cli_outcome = run_workspace_search(cli_flags, fs, session, cio)
  assert_eq(exit_code_of(cli_outcome), 0)
  let cli_obj = wmcp_parse(cout[0])
  assert_eq(
    mcp_json_encode(wmcp_get(cli_obj, "hit_details")),
    mcp_json_encode(wmcp_get(search_payload, "hit_details")),
  )
  let cov_resp = wmcp_parse(out[3])
  assert_true(!wmcp_is_error(cov_resp), msg="workspace coverage ok")
  let cov_text = wmcp_tool_text(cov_resp)
  let cov_obj = wmcp_parse(cov_text)
  assert_eq(wmcp_num(cov_obj, "eligible"), "30")
  assert_eq(wmcp_num(cov_obj, "graph_analyzed_code_ratio_bps"), "13750")
  let (co, co_out, _co_err) = wsx_run_coverage(
    wsx_coverage_flags([
      "mw", "workspace", "coverage", "--workspace", "ws", "--json",
    ]),
    fs,
  )
  assert_eq(exit_code_of(co), 0)
  assert_eq(co_out[0], cov_text)
  let read_src = wmcp_parse(out[4])
  assert_true(!wmcp_is_error(read_src), msg="member source read ok")
  let src_payload = wmcp_parse(wmcp_tool_text(read_src))
  assert_eq(wmcp_str(src_payload, "member"), "alpha")
  assert_true(
    wmcp_str(src_payload, "text").contains("sharedtoken"),
    msg="source text returned",
  )
  let read_wiki = wmcp_parse(out[5])
  assert_true(!wmcp_is_error(read_wiki), msg="member wiki read ok")
  let wiki_payload = wmcp_parse(wmcp_tool_text(read_wiki))
  assert_eq(wmcp_str(wiki_payload, "member"), "alpha")
  assert_eq(wmcp_num(wiki_payload, "total_lines"), "3")
  assert_eq(model.recorded_count(), 0)
  session.close()
}

///|
test "wsx mcp workspace read rejects unknown members, escapes, protected and unindexed paths" {
  let (fs, _files, _dirs) = wsx_search_fixture()
  let (session, _model) = wmcp_session()
  let lines = wmcp_lines([
    wmcp_call("1", "read", "{\"path\":\"src/a.mbt\"}"),
    wmcp_call("2", "read", "{\"member\":\"nope\",\"path\":\"src/a.mbt\"}"),
    wmcp_call(
      "3", "read", "{\"member\":\"alpha\",\"path\":\"../beta/README.md\"}",
    ),
    wmcp_call("4", "read", "{\"member\":\"alpha\",\"path\":\"/etc/passwd\"}"),
    wmcp_call(
      "5", "read", "{\"member\":\"alpha\",\"path\":\".moonwiki/state.json\"}",
    ),
    wmcp_call("6", "read", "{\"member\":\"alpha\",\"path\":\".git/config\"}"),
    wmcp_call(
      "7", "read", "{\"member\":\"alpha\",\"path\":\"src/betaonly.mbt\"}",
    ),
    wmcp_call("8", "read", "{\"member\":\"\",\"path\":\"README.md\"}"),
    wmcp_call("9", "read", "{\"member\":123,\"path\":\"README.md\"}"),
  ])
  let (outcome, out, err) = wmcp_serve(
    mcp_workspace_config("ws"),
    lines,
    fs,
    session,
  )
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(err.length(), 0)
  assert_eq(out.length(), 9)
  wmcp_assert_all_json(out)
  let r1 = wmcp_parse(out[0])
  assert_true(wmcp_has(r1, "error"), msg="missing member is invalid params")
  assert_eq(wmcp_error_code(r1), -32602)
  assert_true(
    wmcp_error_message(r1).contains("'member'"),
    msg=wmcp_error_message(r1),
  )
  for idx in 1..<7 {
    let r = wmcp_parse(out[idx])
    assert_true(wmcp_is_error(r), msg="rejected read idx " + idx.to_string())
    assert_true(!wmcp_has(r, "error"), msg="tool error not RPC error")
    assert_true(
      wmcp_tool_text(r).contains("access denied"),
      msg=wmcp_tool_text(r),
    )
  }
  for idx in 7..<9 {
    let r = wmcp_parse(out[idx])
    assert_true(
      wmcp_has(r, "error"),
      msg="invalid member argument idx " + idx.to_string(),
    )
    assert_eq(wmcp_error_code(r), -32602)
  }
  session.close()
}

///|
test "wsx mcp workspace coverage isError when no member is aggregatable and invalid manifest exits 2" {
  let (fs, files, _dirs) = fake_file_system()
  files.push(
    (
      "wempty/.moonwiki-workspace.toml", "[[member]]\nid = \"ghost\"\npath = \"missing\"\n",
    ),
  )
  let (session, _model) = wmcp_session()
  let (outcome, out, err) = wmcp_serve(
    mcp_workspace_config("wempty"),
    wmcp_lines([wmcp_call("1", "coverage", "{}")]),
    fs,
    session,
  )
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(err.length(), 0)
  assert_eq(out.length(), 1)
  let r = wmcp_parse(out[0])
  assert_true(wmcp_is_error(r), msg="coverage with no members is isError")
  assert_true(
    wmcp_tool_text(r).contains("no workspace member coverage artifacts"),
    msg=wmcp_tool_text(r),
  )
  let (fs2, files2, _dirs2) = fake_file_system()
  files2.push(
    (
      "wbad/.moonwiki-workspace.toml", "[[member]]\nid = \"a\"\npath = \"../escape\"\n",
    ),
  )
  let (o2, out2, err2) = wmcp_serve(
    mcp_workspace_config("wbad"),
    wmcp_lines([]),
    fs2,
    session,
  )
  assert_eq(exit_code_of(o2), 2)
  assert_eq(out2.length(), 0)
  assert_true(err2.length() > 0, msg="manifest error on stderr")
  let (fs3, _files3, _dirs3) = fake_file_system()
  let (o3, out3, err3) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([
      wmcp_call("1", "read", "{\"path\":\"README.md\",\"member\":\"alpha\"}"),
    ]),
    fs3,
    session,
  )
  assert_eq(exit_code_of(o3), 0)
  assert_eq(err3.length(), 0)
  assert_eq(out3.length(), 1)
  let r3 = wmcp_parse(out3[0])
  assert_true(wmcp_has(r3, "error"), msg="single-repo rejects member arg")
  assert_eq(wmcp_error_code(r3), -32602)
  session.close()
}

///|
test "wsx search uses member narrowing and prebuilt manifest completeness truth" {
  let (fs, files, dirs) = fake_file_system()
  files.push(
    (
      "wsx2/.moonwiki-workspace.toml", "[[member]]\nid = \"alpha\"\npath = \"a\"\n",
    ),
  )
  wsx_add_member(files, dirs, "wsx2/a", wsx_shared_sources(), None)
  let session = wsx_session(wsx_shared_sources())
  let flags0 = wsx_search_flags([
    "mw", "workspace", "search", "sharedtoken", "--workspace", "wsx2", "--json",
  ])
  let (o0, out0, _e0) = wsx_run_search(flags0, fs, session)
  assert_eq(exit_code_of(o0), 0, msg=out0.join(" | "))
  let obj0 = wmcp_parse(out0[0])
  assert_true(
    wmcp_arr(obj0, "hit_details").length() >= 2,
    msg="prebuilt member index includes both source files",
  )
  assert_true(
    !wmcp_bool(obj0, "partial"),
    msg="complete prebuilt is not partial",
  )
  files.push(
    ("wsx2/a/.moonwiki.toml", "[repository]\nexclude = [\"src/a.mbt\"]\n"),
  )
  let flags1 = wsx_search_flags([
    "mw", "workspace", "search", "sharedtoken", "--workspace", "wsx2", "--json",
  ])
  let (o1, out1, _e1) = wsx_run_search(flags1, fs, session)
  assert_eq(exit_code_of(o1), 0, msg=out1.join(" | "))
  let obj1 = wmcp_parse(out1[0])
  let hits1 = wmcp_arr(obj1, "hit_details")
  assert_true(hits1.length() >= 1, msg="README still hits under narrowing")
  for hit in hits1 {
    assert_true(
      wmcp_str(hit, "path") != "src/a.mbt",
      msg="excluded member source is not returned",
    )
  }
  assert_true(
    !wmcp_bool(obj1, "partial"),
    msg="policy narrowing is not partial",
  )
  assert_eq(wmcp_arr(obj1, "degraded_members").length(), 0)
  let kept_files : Array[(String, String)] = []
  for pair in files {
    if pair.0 != "wsx2/a/.moonwiki.toml" {
      kept_files.push(pair)
    }
  }
  files.clear()
  for pair in kept_files {
    files.push(pair)
  }
  let manifest_path = "wsx2/a/.moonwiki/index/manifest.json"
  let mut patched = false
  let mut i = 0
  while i < files.length() {
    if files[i].0 == manifest_path {
      files[i] = (
        manifest_path,
        files[i].1.replace_all(
          old="\"complete\":true",
          new="\"complete\":false",
        ),
      )
      patched = true
    }
    i = i + 1
  }
  assert_true(patched, msg="member outer manifest exists")
  let (o2, out2, _e2) = wsx_run_search(flags0, fs, session)
  assert_eq(exit_code_of(o2), 0, msg=out2.join(" | "))
  let obj2 = wmcp_parse(out2[0])
  assert_true(
    wmcp_bool(obj2, "partial"),
    msg="complete=false marks workspace search partial: " + out2[0],
  )
  let warnings = wmcp_arr(obj2, "warnings")
  let mut saw_partial = false
  for warning in warnings {
    match warning {
      JString(text) =>
        if text.contains("search index is partial") {
          saw_partial = true
        }
      _ => ()
    }
  }
  assert_true(saw_partial, msg="member partial warning surfaced: " + out2[0])
  session.close()
}
