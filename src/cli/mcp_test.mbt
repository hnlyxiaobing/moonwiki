// Blackbox tests for the public `mw mcp` CLI surface and test seam (ADR-065).

///|
fn mcpb_mcp_flags(args : Array[String]) -> @cli.McpFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Mcp(f)) => f
    Ok(_) => abort("expected Mcp command")
    Err(e) => abort("parse mcp: " + e)
  }
}

///|
test "parse: mcp defaults and flags" {
  let d = mcpb_mcp_flags(["mw", "mcp"])
  assert_true(d.source == None, msg="source default")
  assert_eq(d.subdir, "")
  assert_eq(d.out, "wiki")
  assert_eq(d.index_dir, ".moonwiki/index")
  let f = mcpb_mcp_flags([
    "mw", "mcp", "repo", "--subdir", "pkg", "--out", "docs", "--index", "custom-index",
  ])
  assert_true(f.source == Some("repo"), msg="source")
  assert_eq(f.subdir, "pkg")
  assert_eq(f.out, "docs")
  assert_eq(f.index_dir, "custom-index")
}

///|
test "parse: mcp rejects unknown/model/credential/network flags" {
  for
    args in [
      ["mw", "mcp", "--model", "m"],
      ["mw", "mcp", "--provider", "openai-compatible"],
      ["mw", "mcp", "--token-env", "TOKEN"],
      ["mw", "mcp", "--base-url", "https://example.com"],
      ["mw", "mcp", "--proxy", "http://proxy"],
      ["mw", "mcp", "--json"],
      ["mw", "mcp", "--verbose"],
      ["mw", "mcp", "--nope"],
      ["mw", "mcp", "a", "b"],
      ["mw", "mcp", "--out"],
    ] {
    assert_true(
      @cli.parse_args(args) is Err(_),
      msg="expected Err for " + args.join(" "),
    )
  }
}

///|
test "mcp public seam serves ping, initialize, line errors and EOF" {
  let session = @session.Session::open_default("", "openai-compatible", "zh")
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, out, err) = @cli.capturing_stdio()
  let lines : Array[@cli.McpLine] = [
    @cli.McpLine::Line(
      "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-03-26\"}}",
    ),
    @cli.McpLine::Line(""),
    @cli.McpLine::Line(
      "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}",
    ),
    @cli.McpLine::Line("{\"jsonrpc\":\"2.0\",\"id\":\"p\",\"method\":\"ping\"}"),
    @cli.McpLine::TooLong,
    @cli.McpLine::InvalidUtf8,
  ]
  let outcome = @cli.run_mcp_fake(
    @cli.default_mcp_config(),
    lines,
    fs,
    session,
    io,
  )
  assert_eq(@cli.exit_code_of(outcome), 0)
  assert_eq(err.length(), 0)
  assert_eq(out.length(), 4)
  assert_true(
    out[0].contains("\"protocolVersion\":\"2025-03-26\""),
    msg="initialize echoes supported version: " + out[0],
  )
  assert_true(
    out[0].contains("\"name\":\"moonwiki\""),
    msg="serverInfo name: " + out[0],
  )
  assert_true(out[1].contains("\"id\":\"p\""), msg="ping id echoed")
  assert_true(out[1].contains("\"result\":{}"), msg="ping result empty")
  assert_true(
    out[2].contains("-32700") && out[2].contains("\"id\":null"),
    msg="too-long line is parse error id null",
  )
  assert_true(
    out[3].contains("-32700") && out[3].contains("\"id\":null"),
    msg="invalid utf8 line is parse error id null",
  )
  assert_eq(files.length(), 0, msg="no files written")
  session.close()
}

///|
test "mcp public seam rejects remote source with exit code 2" {
  let session = @session.Session::open_default("", "openai-compatible", "zh")
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let (io, out, err) = @cli.capturing_stdio()
  let cfg = @cli.mcp_config(
    "https://example.com/org/repo.git", "", "wiki", ".moonwiki/index",
  )
  let outcome = @cli.run_mcp_fake(cfg, [], fs, session, io)
  assert_eq(@cli.exit_code_of(outcome), 2)
  assert_eq(out.length(), 0)
  assert_true(err.length() > 0, msg="diagnostic on stderr")
  session.close()
}
