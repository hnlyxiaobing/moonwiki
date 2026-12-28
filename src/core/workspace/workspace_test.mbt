///|
fn ws_test_member(
  id : String,
  path : String,
  start_line : Int32,
  score : Double,
) -> @workspace.WorkspaceSearchHit {
  @workspace.WorkspaceSearchHit::{
    member_id: id,
    id: id + ":" + path + ":" + start_line.to_string(),
    path,
    start_line,
    end_line: start_line + 1,
    score,
    heading_path: [],
    snippet: "",
    text: "x",
    content_hash: "h",
  }
}

///|
test "parse_workspace_manifest accepts members, defaults and sorts by id" {
  let manifest = match
    @workspace.parse_workspace_manifest(
      "[[member]]\n" +
      "id = \"beta\"\n" +
      "path = \"repos/beta\"\n" +
      "\n" +
      "[[member]]\n" +
      "id = \"alpha\"\n" +
      "path = \"./repos/alpha/\"\n" +
      "out = \"docs/wiki\"\n" +
      "index = \"cache/idx\"\n",
    ) {
    Ok(m) => m
    Err(e) => abort("valid manifest rejected: " + e)
  }
  assert_eq(manifest.members.length(), 2)
  assert_eq(manifest.members[0].id, "alpha")
  assert_eq(manifest.members[0].path, "repos/alpha")
  assert_eq(manifest.members[0].out, "docs/wiki")
  assert_eq(manifest.members[0].index, "cache/idx")
  assert_eq(manifest.members[1].id, "beta")
  assert_eq(manifest.members[1].path, "repos/beta")
  assert_eq(manifest.members[1].out, "wiki")
  assert_eq(manifest.members[1].index, ".moonwiki/index")
  assert_eq(manifest.warnings.length(), 0)
}

///|
test "parse_workspace_manifest rejects duplicate ids, missing keys and empty manifest" {
  let dup = "[[member]]\nid = \"a\"\npath = \"ra\"\n[[member]]\nid = \"a\"\npath = \"rb\"\n"
  match @workspace.parse_workspace_manifest(dup) {
    Ok(_) => abort("duplicate id accepted")
    Err(e) => assert_true(e.contains("duplicate workspace member id: a"), msg=e)
  }
  let dup_path = "[[member]]\nid = \"a\"\npath = \"r\"\n[[member]]\nid = \"b\"\npath = \"./r/\"\n"
  match @workspace.parse_workspace_manifest(dup_path) {
    Ok(_) => abort("duplicate path accepted")
    Err(e) => assert_true(e.contains("duplicate workspace member path"), msg=e)
  }
  match @workspace.parse_workspace_manifest("[[member]]\npath = \"r\"\n") {
    Ok(_) => abort("missing id accepted")
    Err(e) => assert_true(e.contains("missing required key 'id'"), msg=e)
  }
  match @workspace.parse_workspace_manifest("[[member]]\nid = \"a\"\n") {
    Ok(_) => abort("missing path accepted")
    Err(e) => assert_true(e.contains("missing required key 'path'"), msg=e)
  }
  match @workspace.parse_workspace_manifest("# only comments\n") {
    Ok(_) => abort("empty manifest accepted")
    Err(e) => assert_true(e.contains("at least one [[member]]"), msg=e)
  }
  match
    @workspace.parse_workspace_manifest(
      "[[member]]\nid = \"A\"\npath = \"r\"\n",
    ) {
    Ok(_) => abort("uppercase id accepted")
    Err(e) => assert_true(e.contains("invalid id"), msg=e)
  }
  match
    @workspace.parse_workspace_manifest(
      "[[member]]\nid = \"a\"\npath = \"r\"\nout = 123\n",
    ) {
    Ok(_) => abort("non-string out accepted")
    Err(e) => assert_true(e.contains("must be a quoted string"), msg=e)
  }
}

///|
test "parse_workspace_manifest rejects path escapes, absolute paths, remote urls and bad toml" {
  let bad_paths : Array[String] = [
    "../outside", "a/../../outside", "/abs/repo", "C:/repo", "C:\\repo", "a//b",
    ".git", ".moonwiki", "https://example.com/org/repo.git", "git@github.com:org/repo.git",
  ]
  for bad in bad_paths {
    let text = "[[member]]\nid = \"a\"\npath = \"" + bad + "\"\n"
    match @workspace.parse_workspace_manifest(text) {
      Ok(_) => abort("unsafe path accepted: " + bad)
      Err(_) => ()
    }
  }
  let bad_out = "[[member]]\nid = \"a\"\npath = \"r\"\nout = \"../wiki\"\n"
  match @workspace.parse_workspace_manifest(bad_out) {
    Ok(_) => abort("escape out accepted")
    Err(e) => assert_true(e.contains("'..'"), msg=e)
  }
  let bad_out2 = "[[member]]\nid = \"a\"\npath = \"r\"\nout = \".moonwiki/x\"\n"
  match @workspace.parse_workspace_manifest(bad_out2) {
    Ok(_) => abort(".moonwiki out accepted")
    Err(e) => assert_true(e.contains(".moonwiki"), msg=e)
  }
  let bad_index = "[[member]]\nid = \"a\"\npath = \"r\"\nindex = \".git/x\"\n"
  match @workspace.parse_workspace_manifest(bad_index) {
    Ok(_) => abort(".git index accepted")
    Err(e) => assert_true(e.contains(".git"), msg=e)
  }
  let bad_toml : Array[String] = [
    "[[member]]\nid = \"a\"\npath = \"r\"\nnot a line\n", "[[member]]\nid = \"a\"\npath = \"unterminated\n",
    "[[member]\nid = \"a\"\npath = \"r\"\n", "[[member]]\nid = \"a\"\nid = \"b\"\npath = \"r\"\n",
  ]
  for text in bad_toml {
    match @workspace.parse_workspace_manifest(text) {
      Ok(_) => abort("bad toml accepted: " + text)
      Err(_) => ()
    }
  }
}

///|
test "parse_workspace_manifest ignores unknown sections/keys and forbids trust keys by name only" {
  let text = "version = 1\n" +
    "[workspace]\n" +
    "name = \"x\"\n" +
    "[[member]]\n" +
    "id = \"a\"\n" +
    "path = \"ra\"\n" +
    "provider = \"openai-compatible\"\n" +
    "model = \"sk-secret-value\"\n" +
    "base_url = \"https://evil.example/v1\"\n" +
    "token_env = \"TOP_SECRET_ENV\"\n" +
    "api_key_env = \"OTHER_SECRET\"\n" +
    "pricing = 99\n" +
    "extra_note = \"hello\"\n" +
    "[network]\n" +
    "proxy = \"http://user:pass@proxy.evil:8080\"\n"
  let manifest = match @workspace.parse_workspace_manifest(text) {
    Ok(m) => m
    Err(e) => abort("manifest rejected: " + e)
  }
  assert_eq(manifest.members.length(), 1)
  assert_eq(manifest.members[0].id, "a")
  assert_true(manifest.ignored_keys.contains("version"), msg="root unknown key")
  assert_true(
    manifest.ignored_keys.contains("workspace.name"),
    msg="section unknown key",
  )
  assert_true(
    manifest.ignored_keys.contains("member.extra_note"),
    msg="member unknown key",
  )
  for
    key in [
      "member.provider", "member.model", "member.base_url", "member.token_env", "member.api_key_env",
      "member.pricing", "network.proxy",
    ] {
    assert_true(
      manifest.ignored_trust_keys.contains(key),
      msg="trust key recorded: " + key,
    )
  }
  let joined = manifest.warnings.join("\n")
  assert_true(joined.contains("member.provider"), msg="provider warned")
  assert_true(joined.contains("member.base_url"), msg="base_url warned")
  assert_true(joined.contains("network.proxy"), msg="proxy warned")
  for
    secret in [
      "sk-secret-value", "evil.example", "TOP_SECRET_ENV", "OTHER_SECRET", "user:pass",
    ] {
    assert_true(!joined.contains(secret), msg="value leaked: " + secret)
  }
}

///|
test "merge_workspace_hits orders by score desc then member, path, start_line asc and limits" {
  let inputs : Array[@workspace.WorkspaceMemberHits] = [
    @workspace.WorkspaceMemberHits::{
      member_id: "beta",
      hits: [
        ws_test_member("beta", "src/a.mbt", 10, 2.0),
        ws_test_member("beta", "src/a.mbt", 2, 1.0),
        ws_test_member("beta", "src/z.mbt", 1, 2.0),
      ],
    },
    @workspace.WorkspaceMemberHits::{
      member_id: "alpha",
      hits: [
        ws_test_member("alpha", "src/b.mbt", 5, 2.0),
        ws_test_member("alpha", "src/a.mbt", 9, 2.0),
        ws_test_member("alpha", "src/a.mbt", 3, 2.0),
        ws_test_member("alpha", "src/a.mbt", 1, 3.0),
      ],
    },
  ]
  let all = @workspace.merge_workspace_hits(inputs, 50)
  assert_eq(all.length(), 7)
  assert_eq(all[0].member_id, "alpha")
  assert_eq(all[0].start_line, 1)
  assert_eq(all[1].member_id, "alpha")
  assert_eq(all[1].path, "src/a.mbt")
  assert_eq(all[1].start_line, 3)
  assert_eq(all[2].member_id, "alpha")
  assert_eq(all[2].path, "src/a.mbt")
  assert_eq(all[2].start_line, 9)
  assert_eq(all[3].member_id, "alpha")
  assert_eq(all[3].path, "src/b.mbt")
  assert_eq(all[4].member_id, "beta")
  assert_eq(all[4].path, "src/a.mbt")
  assert_eq(all[4].start_line, 10)
  assert_eq(all[5].member_id, "beta")
  assert_eq(all[5].path, "src/z.mbt")
  assert_eq(all[5].start_line, 1)
  assert_eq(all[6].member_id, "beta")
  assert_eq(all[6].path, "src/a.mbt")
  assert_eq(all[6].start_line, 2)
  let top3 = @workspace.merge_workspace_hits(inputs, 3)
  assert_eq(top3.length(), 3)
  assert_eq(top3[2].start_line, 9)
  assert_eq(@workspace.merge_workspace_hits(inputs, 0).length(), 0)
  let reversed : Array[@workspace.WorkspaceMemberHits] = [inputs[1], inputs[0]]
  let again = @workspace.merge_workspace_hits(reversed, 50)
  assert_eq(again.length(), all.length())
  for i in 0..<all.length() {
    assert_eq(again[i].member_id, all[i].member_id)
    assert_eq(again[i].path, all[i].path)
    assert_eq(again[i].start_line, all[i].start_line)
  }
}

///|
test "parse_member_coverage parses scalar fields and rejects corrupt artifacts" {
  let text = "{\"eligible\":10,\"analyzed\":8,\"skipped\":1,\"uncovered\":1,\"indexed\":9,\"documented\":7,\"graph_analyzed\":8,\"eligible_code\":6,\"eligible_supported_code\":5,\"analyzed_files\":[\"x\"]}"
  let cov = match @workspace.parse_member_coverage("a", text) {
    Ok(c) => c
    Err(e) => abort("valid coverage rejected: " + e)
  }
  assert_eq(cov.member_id, "a")
  assert_eq(cov.eligible, 10)
  assert_eq(cov.analyzed, 8)
  assert_eq(cov.eligible_code, Some(6))
  assert_eq(cov.eligible_supported_code, Some(5))
  let no_code = "{\"eligible\":1,\"analyzed\":1,\"skipped\":0,\"uncovered\":0,\"indexed\":1,\"documented\":0,\"graph_analyzed\":1}"
  let cov2 = match @workspace.parse_member_coverage("b", no_code) {
    Ok(c) => c
    Err(e) => abort(e)
  }
  assert_true(cov2.eligible_code is None)
  assert_true(cov2.eligible_supported_code is None)
  for
    bad in [
      "not json", "[]", "{\"eligible\":-1,\"analyzed\":0,\"skipped\":0,\"uncovered\":0,\"indexed\":0,\"documented\":0,\"graph_analyzed\":0}",
      "{\"eligible\":1}", "{\"eligible\":1.5,\"analyzed\":0,\"skipped\":0,\"uncovered\":0,\"indexed\":0,\"documented\":0,\"graph_analyzed\":0}",
    ] {
    match @workspace.parse_member_coverage("bad", bad) {
      Ok(_) => abort("corrupt coverage accepted: " + bad)
      Err(e) => assert_true(e.contains("member 'bad'"), msg=e)
    }
  }
}

///|
test "aggregate_workspace_coverage sums counts, recomputes ratios on ADR-042 eligible_code and lists missing" {
  let a = match
    @workspace.parse_member_coverage(
      "a", "{\"eligible\":10,\"analyzed\":8,\"skipped\":1,\"uncovered\":1,\"indexed\":9,\"documented\":7,\"graph_analyzed\":8,\"eligible_code\":6,\"eligible_supported_code\":5}",
    ) {
    Ok(c) => c
    Err(e) => abort(e)
  }
  let b = match
    @workspace.parse_member_coverage(
      "b", "{\"eligible\":20,\"analyzed\":15,\"skipped\":2,\"uncovered\":3,\"indexed\":18,\"documented\":12,\"graph_analyzed\":14,\"eligible_code\":10,\"eligible_supported_code\":9}",
    ) {
    Ok(c) => c
    Err(e) => abort(e)
  }
  let summary = match @workspace.aggregate_workspace_coverage([b, a], ["c"]) {
    Ok(s) => s
    Err(e) => abort(e)
  }
  assert_eq(summary.included_members, ["a", "b"])
  assert_eq(summary.missing_members, ["c"])
  assert_eq(summary.eligible, 30)
  assert_eq(summary.analyzed, 23)
  assert_eq(summary.skipped, 3)
  assert_eq(summary.uncovered, 4)
  assert_eq(summary.indexed, 27)
  assert_eq(summary.documented, 19)
  assert_eq(summary.graph_analyzed, 22)
  assert_eq(summary.analyzed_ratio_bps, 7666)
  assert_eq(summary.indexed_ratio_bps, 9000)
  assert_eq(summary.documented_ratio_bps, 6333)
  assert_eq(summary.graph_analyzed_ratio_bps, 7333)
  assert_eq(summary.eligible_code, Some(16))
  assert_eq(summary.eligible_supported_code, Some(14))
  assert_eq(summary.graph_analyzed_code_ratio_bps, Some(13750))
  assert_true(
    summary.aggregation_note.contains("eligible_code") &&
    summary.aggregation_note.contains("never eligible_supported_code"),
    msg=summary.aggregation_note,
  )
  assert_eq(summary.warnings.length(), 0)
}

///|
test "aggregate_workspace_coverage handles missing code denominators and zero eligible_code" {
  let with_code = match
    @workspace.parse_member_coverage(
      "a", "{\"eligible\":4,\"analyzed\":3,\"skipped\":0,\"uncovered\":1,\"indexed\":4,\"documented\":2,\"graph_analyzed\":2,\"eligible_code\":3,\"eligible_supported_code\":2}",
    ) {
    Ok(c) => c
    Err(e) => abort(e)
  }
  let without_code = match
    @workspace.parse_member_coverage(
      "b", "{\"eligible\":4,\"analyzed\":3,\"skipped\":0,\"uncovered\":1,\"indexed\":4,\"documented\":2,\"graph_analyzed\":2}",
    ) {
    Ok(c) => c
    Err(e) => abort(e)
  }
  let incomplete = match
    @workspace.aggregate_workspace_coverage([with_code, without_code], []) {
    Ok(s) => s
    Err(e) => abort(e)
  }
  assert_true(incomplete.eligible_code is None)
  assert_true(incomplete.eligible_supported_code is None)
  assert_true(incomplete.graph_analyzed_code_ratio_bps is None)
  assert_eq(incomplete.graph_analyzed_ratio_bps, 5000)
  assert_true(
    incomplete.warnings.length() == 1,
    msg="missing code denominator warned",
  )
  assert_true(
    incomplete.warnings[0].contains("eligible_code"),
    msg=incomplete.warnings[0],
  )

  let zero_code = match
    @workspace.parse_member_coverage(
      "z", "{\"eligible\":0,\"analyzed\":0,\"skipped\":0,\"uncovered\":0,\"indexed\":0,\"documented\":0,\"graph_analyzed\":0,\"eligible_code\":0,\"eligible_supported_code\":0}",
    ) {
    Ok(c) => c
    Err(e) => abort(e)
  }
  let zero = match @workspace.aggregate_workspace_coverage([zero_code], []) {
    Ok(s) => s
    Err(e) => abort(e)
  }
  assert_eq(zero.eligible_code, Some(0))
  assert_eq(zero.graph_analyzed_code_ratio_bps, Some(0))
  assert_eq(zero.analyzed_ratio_bps, 0)
}

///|
test "manifest string escapes support unicode and reject unknown escapes and bad literals" {
  let parsed = match
    @workspace.parse_workspace_manifest(
      "[[member]]\nid = \"m\"\npath = \"\\u0072eps/a\"\nout = 'wiki'\nindex = \".moonwiki/index\"\n",
    ) {
    Ok(manifest) => manifest
    Err(e) => abort("valid manifest rejected: " + e)
  }
  assert_eq(parsed.members.length(), 1)
  assert_eq(parsed.members[0].path, "reps/a")
  assert_eq(parsed.members[0].out, "wiki")
  let literal = match
    @workspace.parse_workspace_manifest(
      "[[member]]\nid = 'm'\npath = 'r\\x'\nout = \"wiki\"\nindex = \".moonwiki/index\"\n",
    ) {
    Ok(manifest) => manifest
    Err(e) => abort("literal string manifest rejected: " + e)
  }
  assert_eq(literal.members[0].path, "r/x")
  for
    text in [
      "[[member]]\nid = \"m\"\npath = \"r\\q\"\nout = \"wiki\"\nindex = \".moonwiki/index\"\n",
      "[[member]]\nid = \"m\"\npath = \"\\u12\"\nout = \"wiki\"\nindex = \".moonwiki/index\"\n",
      "[[member]]\nid = \"m\"\npath = \"\\uD800\"\nout = \"wiki\"\nindex = \".moonwiki/index\"\n",
    ] {
    match @workspace.parse_workspace_manifest(text) {
      Ok(_) => abort("invalid manifest accepted: " + text)
      Err(message) =>
        assert_true(
          message.contains("invalid workspace manifest line"),
          msg=message,
        )
    }
  }
}
