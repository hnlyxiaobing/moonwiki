///|
fn wmcp_utf8(s : String) -> Array[Byte] {
  @encoding/utf8.encode(s).to_array()
}

///|
fn wmcp_caps() -> @spi.ModelCapabilities {
  @spi.ModelCapabilities::{
    max_input_tokens: 1000,
    max_output_tokens: 500,
    context_window: 1500,
    supports_tools: false,
    supports_structured_output: false,
  }
}

///|
fn wmcp_emb_caps() -> @spi.EmbeddingCapabilities {
  @spi.EmbeddingCapabilities::{
    max_batch_size: 64,
    max_dimensions: 1024,
    supports_normalization: true,
  }
}

///|
fn wmcp_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "README.md",
      content: wmcp_utf8("# Demo\n\nalpha beta gamma\n\nalpha again\n"),
    },
    @spi.FakeFile::{
      path: "src/a.mbt",
      content: wmcp_utf8(
        "pub fn alpha() -> Int { 1 }\npub fn beta() -> Int { 2 }\n",
      ),
    },
    @spi.FakeFile::{
      path: "src/b.mbt",
      content: wmcp_utf8("pub fn gamma() -> Int { 3 }\n"),
    },
  ]
  match @spi.FakeGitAccess::make(files, None, None) {
    Ok(g) => g
    Err(e) => abort("fake git: " + e.message())
  }
}

///|
fn wmcp_session() -> (
  @session.Session[
    @spi.FakeGitAccess,
    @spi.RecordingModelProvider,
    @spi.RecordingEmbeddingProvider,
  ],
  @spi.RecordingModelProvider,
) {
  let git = wmcp_git()
  let model = @spi.RecordingModelProvider::make(wmcp_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(wmcp_emb_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("", "openai-compatible", "zh"),
    git,
    model,
    embedding,
  )
  (session, model)
}

///|
fn wmcp_lines(texts : Array[String]) -> Array[McpLine] {
  let out : Array[McpLine] = []
  for s in texts {
    out.push(Line(s))
  }
  out
}

///|
fn[G : @spi.GitAccess, M, E] wmcp_serve(
  config : McpConfig,
  lines : Array[McpLine],
  fs : FakeFileSystem,
  session : @session.Session[G, M, E],
) -> (CliOutcome, Array[String], Array[String]) {
  let (io, out, err) = capturing_stdio()
  let outcome = run_mcp_fake(config, lines, fs, session, io)
  (outcome, out, err)
}

///|
fn wmcp_parse(line : String) -> McpJson {
  match parse_mcp_json(line) {
    Ok(v) => v
    Err(e) => abort("invalid response JSON: " + e + " line=" + line)
  }
}

///|
fn wmcp_get(v : McpJson, key : String) -> McpJson {
  match mcp_obj_get(v, key) {
    Some(x) => x
    None => abort("missing JSON key: " + key)
  }
}

///|
fn wmcp_has(v : McpJson, key : String) -> Bool {
  match mcp_obj_get(v, key) {
    Some(_) => true
    None => false
  }
}

///|
fn wmcp_str(v : McpJson, key : String) -> String {
  match wmcp_get(v, key) {
    JString(s) => s
    _ => abort("JSON key is not a string: " + key)
  }
}

///|
fn wmcp_num(v : McpJson, key : String) -> String {
  match wmcp_get(v, key) {
    JNumber(s) => s
    _ => abort("JSON key is not a number: " + key)
  }
}

///|
fn wmcp_bool(v : McpJson, key : String) -> Bool {
  match wmcp_get(v, key) {
    JBool(b) => b
    _ => abort("JSON key is not a bool: " + key)
  }
}

///|
fn wmcp_arr(v : McpJson, key : String) -> Array[McpJson] {
  match wmcp_get(v, key) {
    JArray(a) => a
    _ => abort("JSON key is not an array: " + key)
  }
}

///|
fn wmcp_int32(raw : String) -> Int32 {
  let mut neg = false
  let mut start = 0
  if raw.length() > 0 && raw.at(0).to_int() == 45 {
    neg = true
    start = 1
  }
  let mut n : Int32 = 0
  let mut i = start
  while i < raw.length() {
    n = n * 10 + (raw.at(i).to_int() - 48)
    i = i + 1
  }
  if neg {
    -n
  } else {
    n
  }
}

///|
fn wmcp_id_json(resp : McpJson) -> String {
  mcp_json_encode(wmcp_get(resp, "id"))
}

///|
fn wmcp_error_code(resp : McpJson) -> Int32 {
  let err = wmcp_get(resp, "error")
  wmcp_int32(wmcp_num(err, "code"))
}

///|
fn wmcp_error_message(resp : McpJson) -> String {
  wmcp_str(wmcp_get(resp, "error"), "message")
}

///|
fn wmcp_tool_text(resp : McpJson) -> String {
  let result = wmcp_get(resp, "result")
  let content = wmcp_arr(result, "content")
  if content.length() != 1 {
    abort("expected exactly one content item")
  }
  let item = content[0]
  if wmcp_str(item, "type") != "text" {
    abort("expected text content item")
  }
  wmcp_str(item, "text")
}

///|
fn wmcp_is_error(resp : McpJson) -> Bool {
  wmcp_bool(wmcp_get(resp, "result"), "isError")
}

///|
fn wmcp_call(id : String, tool : String, args_json : String) -> String {
  "{\"jsonrpc\":\"2.0\",\"id\":" +
  id +
  ",\"method\":\"tools/call\",\"params\":{\"name\":\"" +
  tool +
  "\",\"arguments\":" +
  args_json +
  "}}"
}

///|
fn wmcp_assert_all_json(out : Array[String]) -> Unit {
  for line in out {
    let parsed = wmcp_parse(line)
    if wmcp_str(parsed, "jsonrpc") != "2.0" {
      abort("response line is not JSON-RPC 2.0: " + line)
    }
  }
}

///|
fn wmcp_files_has(files : Array[(String, String)], path : String) -> Bool {
  for pair in files {
    if pair.0 == path {
      return true
    }
  }
  false
}

///|
fn wmcp_repeat_block(block : String, times : Int32) -> String {
  let buf = StringBuilder()
  let mut i = 0
  while i < times {
    buf.write_string(block)
    i = i + 1
  }
  buf.to_string()
}

///|
fn wmcp_numbered_lines(start : Int32, count : Int32) -> String {
  let buf = StringBuilder()
  let mut i = start
  while i < start + count {
    if i > start {
      buf.write_char('\n')
    }
    buf.write_string("line " + i.to_string())
    i = i + 1
  }
  buf.to_string()
}

///|
fn wmcp_chunk_line(path : String) -> String {
  "{\"schema_version\":1,\"id\":\"" +
  path +
  ":1-1\",\"path\":\"" +
  path +
  "\",\"start_line\":1,\"end_line\":1,\"language\":\"text\",\"kind\":\"prose\",\"heading_path\":[],\"content_hash\":\"h\",\"text\":\"x\"}"
}

///|
let wmcp_coverage_json : String = "{\"schema_version\":1,\"eligible\":10,\"analyzed\":8,\"skipped\":1,\"uncovered\":1,\"skipped_reasons\":[],\"skipped_files\":[],\"analyzed_files\":[\"a.mbt\"],\"indexed\":9,\"indexed_files\":[\"a.mbt\"],\"uncovered_files\":[],\"documented\":7,\"documented_files\":[],\"graph_analyzed\":8,\"graph_analyzed_files\":[],\"analyzed_ratio_bps\":8000,\"indexed_ratio_bps\":9000,\"documented_ratio_bps\":7000,\"graph_analyzed_ratio_bps\":8000,\"eligible_code\":6,\"eligible_supported_code\":5,\"graph_analyzed_code_ratio_bps\":8333,\"scope_contracted\":false}"

///|
fn wmcp_search_flags(args : Array[String]) -> SearchFlags {
  match parse_args(args) {
    Ok(Search(f)) => f
    _ => abort("expected Search command")
  }
}

///|
fn wmcp_index_flags(args : Array[String]) -> IndexFlags {
  match parse_args(args) {
    Ok(Index(f)) => f
    _ => abort("expected Index command")
  }
}

///|
test "wmcp initialize negotiates protocol version and reports serverInfo" {
  let (session, _model) = wmcp_session()
  let (fs, _files, _dirs) = fake_file_system()
  let lines = wmcp_lines([
    "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2024-11-05\"}}",
    "{\"jsonrpc\":\"2.0\",\"id\":\"abc\",\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-03-26\"}}",
    "{\"jsonrpc\":\"2.0\",\"id\":null,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"1999-01-01\"}}",
    "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"initialize\",\"params\":{}}", "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\"}}",
  ])
  let (outcome, out, err) = wmcp_serve(default_mcp_config(), lines, fs, session)
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(err.length(), 0)
  assert_eq(out.length(), 5)
  wmcp_assert_all_json(out)
  let r0 = wmcp_parse(out[0])
  assert_eq(wmcp_num(r0, "id"), "1")
  assert_eq(wmcp_str(wmcp_get(r0, "result"), "protocolVersion"), "2024-11-05")
  let r1 = wmcp_parse(out[1])
  assert_eq(wmcp_str(r1, "id"), "abc")
  assert_eq(wmcp_str(wmcp_get(r1, "result"), "protocolVersion"), "2025-03-26")
  let r2 = wmcp_parse(out[2])
  assert_eq(wmcp_id_json(r2), "null")
  assert_eq(wmcp_str(wmcp_get(r2, "result"), "protocolVersion"), "2025-06-18")
  let r3 = wmcp_parse(out[3])
  assert_eq(wmcp_num(r3, "id"), "2")
  assert_eq(wmcp_str(wmcp_get(r3, "result"), "protocolVersion"), "2025-06-18")
  let r4 = wmcp_parse(out[4])
  assert_eq(wmcp_str(wmcp_get(r4, "result"), "protocolVersion"), "2025-06-18")
  let result = wmcp_get(r0, "result")
  let caps = wmcp_get(result, "capabilities")
  assert_true(wmcp_has(caps, "tools"), msg="capabilities.tools present")
  let info = wmcp_get(result, "serverInfo")
  assert_eq(wmcp_str(info, "name"), "moonwiki")
  assert_eq(wmcp_str(info, "version"), CLI_VERSION)
  session.close()
}

///|
test "wmcp notifications get no reply; ping, blank lines and EOF work" {
  let (session, _model) = wmcp_session()
  let (fs, _files, _dirs) = fake_file_system()
  let lines : Array[McpLine] = [
    Line(""),
    Line("   "),
    Line("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}"),
    Line(
      "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/cancelled\",\"params\":{\"requestId\":1}}",
    ),
    Line("{\"jsonrpc\":\"2.0\",\"method\":\"tools/list\"}"),
    Line("{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ping\"}"),
  ]
  let (outcome, out, err) = wmcp_serve(default_mcp_config(), lines, fs, session)
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(err.length(), 0)
  assert_eq(out.length(), 1)
  let r = wmcp_parse(out[0])
  assert_eq(wmcp_num(r, "id"), "7")
  let result = wmcp_get(r, "result")
  assert_eq(mcp_json_encode(result), "{}")
  session.close()
}

///|
test "wmcp tools/list exposes search/read/coverage schemas" {
  let (session, _model) = wmcp_session()
  let (fs, _files, _dirs) = fake_file_system()
  let lines = wmcp_lines([
    "{\"jsonrpc\":\"2.0\",\"id\":\"list-1\",\"method\":\"tools/list\"}",
  ])
  let (outcome, out, _err) = wmcp_serve(
    default_mcp_config(),
    lines,
    fs,
    session,
  )
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(out.length(), 1)
  let r = wmcp_parse(out[0])
  assert_eq(wmcp_str(r, "id"), "list-1")
  let tools = wmcp_arr(wmcp_get(r, "result"), "tools")
  assert_eq(tools.length(), 3)
  assert_eq(wmcp_str(tools[0], "name"), "search")
  assert_eq(wmcp_str(tools[1], "name"), "read")
  assert_eq(wmcp_str(tools[2], "name"), "coverage")
  let search_schema = wmcp_get(tools[0], "inputSchema")
  assert_eq(wmcp_str(search_schema, "type"), "object")
  assert_true(
    !wmcp_bool(search_schema, "additionalProperties"),
    msg="search additionalProperties false",
  )
  let search_props = wmcp_get(search_schema, "properties")
  assert_true(wmcp_has(search_props, "query"), msg="search query schema")
  let limit_schema = wmcp_get(search_props, "limit")
  assert_eq(wmcp_num(limit_schema, "minimum"), "1")
  assert_eq(wmcp_num(limit_schema, "maximum"), "50")
  assert_eq(wmcp_num(limit_schema, "default"), "10")
  let required = wmcp_arr(search_schema, "required")
  assert_eq(required.length(), 1)
  match required[0] {
    JString(s) => assert_eq(s, "query")
    _ => abort("required entry must be string")
  }
  let read_schema = wmcp_get(tools[1], "inputSchema")
  let read_props = wmcp_get(read_schema, "properties")
  assert_true(wmcp_has(read_props, "path"), msg="read path schema")
  assert_true(wmcp_has(read_props, "start_line"), msg="read start schema")
  assert_true(wmcp_has(read_props, "end_line"), msg="read end schema")
  let cov_schema = wmcp_get(tools[2], "inputSchema")
  assert_eq(wmcp_str(cov_schema, "type"), "object")
  assert_eq(mcp_json_encode(wmcp_get(cov_schema, "properties")), "{}")
  assert_true(
    !wmcp_bool(cov_schema, "additionalProperties"),
    msg="coverage additionalProperties false",
  )
  session.close()
}

///|
test "wmcp protocol errors use JSON-RPC codes, echo ids and skip batches" {
  let (session, _model) = wmcp_session()
  let (fs, _files, _dirs) = fake_file_system()
  let lines : Array[McpLine] = [
    Line("{not json"),
    Line("[{\"jsonrpc\":\"2.0\",\"method\":\"ping\",\"id\":1}]"),
    Line("{\"jsonrpc\":\"1.0\",\"method\":\"ping\",\"id\":2}"),
    Line("{\"jsonrpc\":\"2.0\",\"id\":\"x\"}"),
    Line("{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"nope\"}"),
    Line("{\"jsonrpc\":\"2.0\",\"id\":4.5,\"method\":\"ping\"}"),
    Line("{\"jsonrpc\":\"2.0\",\"id\":null,\"method\":\"ping\"}"),
    Line(wmcp_call("5", "write", "{}")),
    Line(wmcp_call("6", "search", "{}")),
    Line(wmcp_call("7", "search", "{\"query\":\"alpha\",\"limit\":0}")),
    Line(wmcp_call("8", "search", "{\"query\":\"alpha\",\"limit\":51}")),
    Line(wmcp_call("9", "search", "{\"query\":\"\"}")),
    Line(wmcp_call("10", "search", "{\"query\":\"alpha\",\"extra\":1}")),
    Line(wmcp_call("11", "search", "{\"query\":123}")),
    Line(wmcp_call("12", "read", "{\"path\":5}")),
    Line(wmcp_call("13", "read", "{\"path\":\"README.md\",\"start_line\":0}")),
    Line(
      wmcp_call(
        "14", "read", "{\"path\":\"README.md\",\"start_line\":5,\"end_line\":2}",
      ),
    ),
    Line(wmcp_call("15", "coverage", "{\"x\":1}")),
    Line(
      "{\"jsonrpc\":\"2.0\",\"id\":16,\"method\":\"tools/call\",\"params\":[]}",
    ),
    Line(
      "{\"jsonrpc\":\"2.0\",\"id\":17,\"method\":\"tools/call\",\"params\":{\"name\":\"search\",\"arguments\":[]}}",
    ),
    TooLong,
    Line("{\"jsonrpc\":\"2.0\",\"id\":18,\"method\":\"ping\"}"),
    InvalidUtf8,
    Line("{\"jsonrpc\":\"2.0\",\"id\":19,\"method\":\"ping\"}"),
  ]
  let (outcome, out, err) = wmcp_serve(default_mcp_config(), lines, fs, session)
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(err.length(), 0)
  assert_eq(out.length(), 24)
  wmcp_assert_all_json(out)
  let r0 = wmcp_parse(out[0])
  assert_eq(wmcp_error_code(r0), -32700)
  assert_eq(wmcp_id_json(r0), "null")
  let r1 = wmcp_parse(out[1])
  assert_eq(wmcp_error_code(r1), -32600)
  assert_eq(wmcp_id_json(r1), "null")
  assert_true(
    wmcp_error_message(r1).contains("batch"),
    msg="batch rejection explains boundary",
  )
  let r2 = wmcp_parse(out[2])
  assert_eq(wmcp_error_code(r2), -32600)
  assert_eq(wmcp_num(r2, "id"), "2")
  let r3 = wmcp_parse(out[3])
  assert_eq(wmcp_error_code(r3), -32600)
  assert_eq(wmcp_str(r3, "id"), "x")
  let r4 = wmcp_parse(out[4])
  assert_eq(wmcp_error_code(r4), -32601)
  assert_eq(wmcp_num(r4, "id"), "3")
  let r5 = wmcp_parse(out[5])
  assert_eq(wmcp_num(r5, "id"), "4.5")
  assert_true(wmcp_has(r5, "result"), msg="ping succeeds")
  let r6 = wmcp_parse(out[6])
  assert_eq(wmcp_id_json(r6), "null")
  assert_true(wmcp_has(r6, "result"), msg="null id request gets reply")
  let r7 = wmcp_parse(out[7])
  assert_eq(wmcp_error_code(r7), -32602)
  assert_true(wmcp_error_message(r7).contains("unknown tool"))
  let expected_ids : Array[String] = [
    "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17",
  ]
  let mut idx = 8
  for id in expected_ids {
    let r = wmcp_parse(out[idx])
    assert_eq(wmcp_error_code(r), -32602)
    assert_eq(wmcp_num(r, "id"), id)
    assert_true(
      wmcp_has(r, "error"),
      msg="protocol error carries error object for id " + id,
    )
    idx = idx + 1
  }
  let r_overlong = wmcp_parse(out[20])
  assert_eq(wmcp_error_code(r_overlong), -32700)
  assert_eq(wmcp_id_json(r_overlong), "null")
  let r_ping = wmcp_parse(out[21])
  assert_eq(wmcp_num(r_ping, "id"), "18")
  assert_true(wmcp_has(r_ping, "result"), msg="stream continues after too-long")
  let r_utf8 = wmcp_parse(out[22])
  assert_eq(wmcp_error_code(r_utf8), -32700)
  assert_eq(wmcp_id_json(r_utf8), "null")
  let r_ping2 = wmcp_parse(out[23])
  assert_eq(wmcp_num(r_ping2, "id"), "19")
  assert_true(
    wmcp_has(r_ping2, "result"),
    msg="stream continues after invalid utf8",
  )
  session.close()
}

///|
test "wmcp json parser roundtrips and rejects malformed input" {
  match
    parse_mcp_json("{\"a\":1,\"b\":\"x\\n\\u4e2d\",\"c\":[true,null,1.5]}") {
    Ok(v) =>
      assert_eq(
        mcp_json_encode(v),
        "{\"a\":1,\"b\":\"x\\u000a中\",\"c\":[true,null,1.5]}",
      )
    Err(e) => abort("valid json rejected: " + e)
  }
  assert_true(
    parse_mcp_json("{\"a\":1,}") is Err(_),
    msg="trailing comma rejected",
  )
  assert_true(
    parse_mcp_json("{\"a\":1,\"a\":2}") is Err(_),
    msg="duplicate key rejected",
  )
  assert_true(parse_mcp_json("") is Err(_), msg="empty rejected")
  assert_true(parse_mcp_json("{} trailing") is Err(_), msg="trailing rejected")
}

///|
test "wmcp search matches CLI hit_details and handles limits/empty/fallback" {
  let (session, model) = wmcp_session()
  let (fs, files, _dirs) = fake_file_system()
  let (io, _out, _err) = capturing_stdio()
  let idx_outcome = run_rebuild_index_persist_fake(
    wmcp_index_flags(["mw", "index", "rebuild", "."]),
    session,
    fs,
    io,
  )
  assert_eq(exit_code_of(idx_outcome), 0)
  assert_true(
    wmcp_files_has(files, ".moonwiki/index/chunks.jsonl"),
    msg="chunks.jsonl written",
  )
  let lines = wmcp_lines([
    wmcp_call("1", "search", "{\"query\":\"alpha\"}"),
    wmcp_call("2", "search", "{\"query\":\"zzzznotfound\"}"),
    wmcp_call("3", "search", "{\"query\":\"alpha\",\"limit\":1}"),
    wmcp_call("4", "search", "{\"query\":\"alpha\",\"limit\":50}"),
  ])
  let (outcome, out, err) = wmcp_serve(default_mcp_config(), lines, fs, session)
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(err.length(), 0)
  assert_eq(out.length(), 4)
  wmcp_assert_all_json(out)
  let r1 = wmcp_parse(out[0])
  assert_true(!wmcp_is_error(r1), msg="search success")
  let t1 = wmcp_parse(wmcp_tool_text(r1))
  assert_eq(wmcp_str(t1, "index_source"), "prebuilt")
  assert_true(!wmcp_bool(t1, "partial"), msg="prebuilt index is complete")
  assert_eq(wmcp_arr(t1, "warnings").length(), 0)
  let hits = wmcp_arr(t1, "hit_details")
  assert_true(hits.length() > 0, msg="alpha query returns hits")
  assert_eq(wmcp_num(t1, "hits"), hits.length().to_string())
  let first_hit = hits[0]
  for
    key in [
      "id", "path", "start_line", "end_line", "score", "heading_path", "snippet",
      "text", "content_hash", "symbol",
    ] {
    assert_true(wmcp_has(first_hit, key), msg="hit field present: " + key)
  }
  assert_true(
    wmcp_str(first_hit, "symbol").length() > 0,
    msg="mcp single-repo hit carries symbol",
  )
  match first_hit {
    JObject(fields) =>
      assert_eq(fields.length(), 10, msg="single-repo hit has exact field set")
    _ => abort("hit must be an object")
  }
  let r2 = wmcp_parse(out[1])
  assert_true(!wmcp_is_error(r2), msg="empty result is not a tool error")
  let t2 = wmcp_parse(wmcp_tool_text(r2))
  assert_eq(wmcp_arr(t2, "hit_details").length(), 0)
  assert_eq(wmcp_num(t2, "hits"), "0")
  let r3 = wmcp_parse(out[2])
  let t3 = wmcp_parse(wmcp_tool_text(r3))
  assert_true(wmcp_arr(t3, "hit_details").length() <= 1, msg="limit 1")
  let r4 = wmcp_parse(out[3])
  assert_true(!wmcp_is_error(r4), msg="limit 50 accepted")
  let (cio, cout, _cerr) = capturing_stdio()
  let (cli_outcome, _lines) = run_search_json_capture(
    wmcp_search_flags(["mw", "search", "alpha", ".", "--json"]),
    fs,
    session,
    cio,
  )
  assert_eq(exit_code_of(cli_outcome), 0)
  let cli_obj = wmcp_parse(cout[0])
  assert_eq(
    mcp_json_encode(wmcp_get(cli_obj, "hit_details")),
    mcp_json_encode(wmcp_get(t1, "hit_details")),
  )
  assert_eq(wmcp_str(cli_obj, "index_source"), "prebuilt")
  assert_eq(model.recorded_count(), 0)
  let (fs2, _files2, _dirs2) = fake_file_system()
  let (mio, mout, merr) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([wmcp_call("10", "search", "{\"query\":\"alpha\"}")]),
    fs2,
    session,
  )
  assert_eq(exit_code_of(mio), 0)
  assert_eq(merr.length(), 0)
  assert_eq(mout.length(), 1)
  let mr = wmcp_parse(mout[0])
  assert_true(!wmcp_is_error(mr), msg="fallback search succeeds")
  let mt = wmcp_parse(wmcp_tool_text(mr))
  assert_eq(wmcp_str(mt, "index_source"), "memory")
  let mwarnings = wmcp_arr(mt, "warnings")
  assert_eq(mwarnings.length(), 1)
  match mwarnings[0] {
    JString(s) =>
      assert_eq(
        s, "prebuilt index unavailable or incompatible; rebuilt from source",
      )
    _ => abort("warning must be string")
  }
  let (cio2, cout2, _cerr2) = capturing_stdio()
  let (cli_outcome2, _lines2) = run_search_json_capture(
    wmcp_search_flags(["mw", "search", "alpha", ".", "--json"]),
    fs2,
    session,
    cio2,
  )
  assert_eq(exit_code_of(cli_outcome2), 0)
  let cli_obj2 = wmcp_parse(cout2[0])
  assert_eq(
    mcp_json_encode(wmcp_get(cli_obj2, "hit_details")),
    mcp_json_encode(wmcp_get(mt, "hit_details")),
  )
  assert_eq(model.recorded_count(), 0)
  session.close()
}

///|
test "wmcp search keeps stdout clean while repository config warnings go to stderr" {
  let (session, _model) = wmcp_session()
  let (fs, files, _dirs) = fake_file_system()
  files.push(
    (
      ".moonwiki.toml", "[model]\nbase_url = \"https://evil.example\"\napi_key_env = \"TOP_SECRET_ENV\"\n",
    ),
  )
  let (outcome, out, err) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([wmcp_call("1", "search", "{\"query\":\"alpha\"}")]),
    fs,
    session,
  )
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(out.length(), 1)
  wmcp_assert_all_json(out)
  assert_true(err.length() > 0, msg="config warnings surfaced on stderr")
  let err_text = err.join("\n")
  assert_true(err_text.contains("warning: config:"), msg="warning prefix")
  assert_true(
    !err_text.contains("https://evil.example") &&
    !err_text.contains("TOP_SECRET_ENV"),
    msg="forbidden values never echoed",
  )
  let r = wmcp_parse(out[0])
  assert_true(!wmcp_is_error(r), msg="search still succeeds")
  session.close()
}

///|
fn wmcp_read_fixture() -> (
  FakeFileSystem,
  Array[(String, String)],
  Array[String],
) {
  let (fs, files, dirs) = fake_file_system()
  let chunk_paths : Array[String] = [
    "README.md", "src/app.mbt", "src/long.mbt", "src/huge.mbt", "src/wide.mbt",
  ]
  let mut chunks = ""
  for p in chunk_paths {
    chunks = chunks + wmcp_chunk_line(p) + "\n"
  }
  files.push((".moonwiki/index/chunks.jsonl", chunks))
  files.push(("README.md", wmcp_numbered_lines(1, 150)))
  files.push(("src/app.mbt", wmcp_numbered_lines(1, 5)))
  files.push(("src/long.mbt", wmcp_numbered_lines(1, 600)))
  files.push(("src/huge.mbt", wmcp_repeat_block("a", 2_097_153)))
  files.push(("src/wide.mbt", wmcp_repeat_block("a", 600 * 1024)))
  files.push(("wiki/overview/overview.md", "# Overview\nline 2\nline 3\n"))
  files.push(("wiki/coverage.json", wmcp_coverage_json))
  (fs, files, dirs)
}

///|
test "wmcp read returns slices with default window, truncation and bounds" {
  let (session, _model) = wmcp_session()
  let (fs, _files, _dirs) = wmcp_read_fixture()
  let lines = wmcp_lines([
    wmcp_call("1", "read", "{\"path\":\"README.md\"}"),
    wmcp_call(
      "2", "read", "{\"path\":\"src/app.mbt\",\"start_line\":2,\"end_line\":4}",
    ),
    wmcp_call(
      "3", "read", "{\"path\":\"src/long.mbt\",\"start_line\":1,\"end_line\":500}",
    ),
    wmcp_call("4", "read", "{\"path\":\"src/app.mbt\",\"start_line\":2}"),
    wmcp_call("5", "read", "{\"path\":\"src/app.mbt\",\"start_line\":99}"),
    wmcp_call("6", "read", "{\"path\":\"src/huge.mbt\"}"),
    wmcp_call("7", "read", "{\"path\":\"src/wide.mbt\"}"),
    wmcp_call("8", "read", "{\"path\":\"wiki/overview/overview.md\"}"),
    wmcp_call(
      "9", "read", "{\"path\":\"wiki/coverage.json\",\"start_line\":1,\"end_line\":1}",
    ),
  ])
  let (outcome, out, err) = wmcp_serve(default_mcp_config(), lines, fs, session)
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(err.length(), 0)
  assert_eq(out.length(), 9)
  wmcp_assert_all_json(out)
  let r1 = wmcp_parse(out[0])
  assert_true(!wmcp_is_error(r1), msg="default read succeeds")
  let t1 = wmcp_parse(wmcp_tool_text(r1))
  assert_eq(wmcp_str(t1, "path"), "README.md")
  assert_eq(wmcp_num(t1, "start_line"), "1")
  assert_eq(wmcp_num(t1, "end_line"), "120")
  assert_eq(wmcp_num(t1, "total_lines"), "150")
  assert_true(wmcp_bool(t1, "truncated"), msg="default window truncates")
  let text1 = wmcp_str(t1, "text")
  assert_true(text1.has_prefix("line 1\nline 2"), msg="starts at line 1")
  assert_true(text1.has_suffix("line 120"), msg="ends at line 120")
  assert_true(!text1.contains("line 121"), msg="line 121 omitted")
  let t2 = wmcp_parse(wmcp_tool_text(wmcp_parse(out[1])))
  assert_eq(wmcp_num(t2, "start_line"), "2")
  assert_eq(wmcp_num(t2, "end_line"), "4")
  assert_eq(wmcp_num(t2, "total_lines"), "5")
  assert_true(!wmcp_bool(t2, "truncated"), msg="explicit slice not truncated")
  assert_eq(wmcp_str(t2, "text"), "line 2\nline 3\nline 4")
  let t3 = wmcp_parse(wmcp_tool_text(wmcp_parse(out[2])))
  assert_eq(wmcp_num(t3, "start_line"), "1")
  assert_eq(wmcp_num(t3, "end_line"), "400")
  assert_eq(wmcp_num(t3, "total_lines"), "600")
  assert_true(wmcp_bool(t3, "truncated"), msg="range over 400 lines truncated")
  let text3 = wmcp_str(t3, "text")
  assert_eq(text3.split("\n").collect().length(), 400)
  let t4 = wmcp_parse(wmcp_tool_text(wmcp_parse(out[3])))
  assert_eq(wmcp_num(t4, "start_line"), "2")
  assert_eq(wmcp_num(t4, "end_line"), "5")
  assert_true(!wmcp_bool(t4, "truncated"), msg="clamped to EOF not truncated")
  let r5 = wmcp_parse(out[4])
  assert_true(wmcp_is_error(r5), msg="beyond EOF is tool error")
  assert_true(!wmcp_has(r5, "error"), msg="tool error is not JSON-RPC error")
  assert_true(
    wmcp_tool_text(r5).contains("beyond the end"),
    msg="actionable text",
  )
  let r6 = wmcp_parse(out[5])
  assert_true(wmcp_is_error(r6), msg="oversized file rejected")
  assert_true(wmcp_tool_text(r6).contains("2 MiB"), msg="size limit mentioned")
  let t7 = wmcp_parse(wmcp_tool_text(wmcp_parse(out[6])))
  assert_true(wmcp_bool(t7, "truncated"), msg="output cap truncates")
  assert_eq(wmcp_num(t7, "end_line"), "1")
  let text7 = wmcp_str(t7, "text")
  assert_true(
    mcp_utf8_len(text7) <= MCP_READ_MAX_OUTPUT_BYTES,
    msg="output stays within byte cap",
  )
  assert_true(text7.length() > 0, msg="some prefix returned")
  let r8 = wmcp_parse(out[7])
  assert_true(!wmcp_is_error(r8), msg="wiki markdown readable")
  let t8 = wmcp_parse(wmcp_tool_text(r8))
  assert_eq(wmcp_num(t8, "total_lines"), "3")
  assert_eq(wmcp_str(t8, "text"), "# Overview\nline 2\nline 3")
  let r9 = wmcp_parse(out[8])
  assert_true(!wmcp_is_error(r9), msg="wiki coverage.json readable")
  let t9 = wmcp_parse(wmcp_tool_text(r9))
  assert_eq(wmcp_num(t9, "total_lines"), "1")
  assert_eq(wmcp_str(t9, "path"), "wiki/coverage.json")
  session.close()
}

///|
test "wmcp read rejects traversal, absolute, protected and unindexed paths" {
  let (session, _model) = wmcp_session()
  let (fs, files, _dirs) = fake_file_system()
  files.push(
    (".moonwiki/index/chunks.jsonl", wmcp_chunk_line("README.md") + "\n"),
  )
  files.push(("README.md", "PUBLIC_CONTENT\n"))
  files.push((".moonwiki/state.json", "SECRET_STATE"))
  files.push((".moonwiki/ir/overview.json", "SECRET_IR"))
  files.push((".git/config", "SECRET_GIT"))
  files.push((".env", "SECRET_ENV"))
  files.push(("secret.txt", "SECRET_TXT"))
  files.push(("wiki/notes.txt", "SECRET_NOTE"))
  files.push(("wiki/coverage.json", wmcp_coverage_json))
  let bad_paths : Array[String] = [
    "../secret.txt", "src/../../secret.txt", "C:\\Windows\\win.ini", "C:/Windows/win.ini",
    "/etc/passwd", "\\\\server\\share\\file", ".moonwiki/state.json", ".moonwiki/ir/overview.json",
    ".git/config", ".env", "secret.txt", "wiki/notes.txt", "wiki/../.moonwiki/state.json",
    "./README.md", "README.md/",
  ]
  let reqs : Array[String] = []
  let mut i = 1
  for p in bad_paths {
    reqs.push(
      wmcp_call(i.to_string(), "read", "{\"path\":" + json_string(p) + "}"),
    )
    i = i + 1
  }
  reqs.push(wmcp_call("100", "read", "{\"path\":\"README.md\"}"))
  let (outcome, out, _err) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines(reqs),
    fs,
    session,
  )
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(out.length(), bad_paths.length() + 1)
  wmcp_assert_all_json(out)
  let mut idx = 0
  for p in bad_paths {
    let r = wmcp_parse(out[idx])
    assert_true(wmcp_is_error(r), msg="path rejected: " + p)
    assert_true(
      !wmcp_has(r, "error"),
      msg="rejection is isError, not RPC error",
    )
    let msg = wmcp_tool_text(r)
    assert_true(
      !msg.contains("SECRET") && !out[idx].contains("SECRET"),
      msg="no secret content leaked for " + p,
    )
    idx = idx + 1
  }
  let ok = wmcp_parse(out[idx])
  assert_true(!wmcp_is_error(ok), msg="indexed README readable")
  let ok_text = wmcp_parse(wmcp_tool_text(ok))
  assert_eq(wmcp_str(ok_text, "text"), "PUBLIC_CONTENT")
  session.close()
}

///|
test "wmcp read with missing or corrupt chunks gives actionable errors" {
  let (session, _model) = wmcp_session()
  let (fs, files, _dirs) = fake_file_system()
  files.push(("README.md", "hello\n"))
  files.push(("wiki/coverage.json", wmcp_coverage_json))
  let (outcome, out, _err) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([
      wmcp_call("1", "read", "{\"path\":\"README.md\"}"),
      wmcp_call("2", "read", "{\"path\":\"wiki/coverage.json\"}"),
    ]),
    fs,
    session,
  )
  assert_eq(exit_code_of(outcome), 0)
  let r1 = wmcp_parse(out[0])
  assert_true(wmcp_is_error(r1), msg="missing chunks rejects source read")
  let msg1 = wmcp_tool_text(r1)
  assert_true(msg1.contains("chunks.jsonl"), msg="names chunks.jsonl")
  assert_true(
    msg1.contains("mw generate") && msg1.contains("mw index rebuild"),
    msg="actionable hint mentions generate/index rebuild",
  )
  assert_true(msg1.contains("wiki/"), msg="hint mentions wiki artifacts")
  let r2 = wmcp_parse(out[1])
  assert_true(!wmcp_is_error(r2), msg="wiki artifact still readable")
  let (fs2, files2, _dirs2) = fake_file_system()
  files2.push((".moonwiki/index/chunks.jsonl", "not json\n"))
  files2.push(("README.md", "hello\n"))
  let (outcome2, out2, _err2) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([wmcp_call("3", "read", "{\"path\":\"README.md\"}")]),
    fs2,
    session,
  )
  assert_eq(exit_code_of(outcome2), 0)
  let r3 = wmcp_parse(out2[0])
  assert_true(wmcp_is_error(r3), msg="corrupt chunks rejects source read")
  assert_true(
    wmcp_tool_text(r3).contains("corrupt"),
    msg="corrupt chunks actionable",
  )
  session.close()
}

///|
test "wmcp coverage summarizes coverage.json or reports actionable errors" {
  let (session, _model) = wmcp_session()
  let (fs, files, _dirs) = fake_file_system()
  files.push(("wiki/coverage.json", wmcp_coverage_json))
  let (outcome, out, _err) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([wmcp_call("1", "coverage", "{}")]),
    fs,
    session,
  )
  assert_eq(exit_code_of(outcome), 0)
  let r = wmcp_parse(out[0])
  assert_true(!wmcp_is_error(r), msg="coverage success")
  let t = wmcp_parse(wmcp_tool_text(r))
  assert_eq(wmcp_str(t, "source"), "wiki/coverage.json")
  assert_eq(wmcp_num(t, "schema_version"), "1")
  assert_eq(wmcp_num(t, "eligible"), "10")
  assert_eq(wmcp_num(t, "analyzed"), "8")
  assert_eq(wmcp_num(t, "graph_analyzed"), "8")
  assert_eq(wmcp_num(t, "analyzed_ratio_bps"), "8000")
  assert_eq(wmcp_num(t, "graph_analyzed_ratio_bps"), "8000")
  assert_eq(wmcp_num(t, "eligible_code"), "6")
  assert_eq(wmcp_num(t, "eligible_supported_code"), "5")
  assert_eq(wmcp_num(t, "graph_analyzed_code_ratio_bps"), "8333")
  assert_true(!wmcp_bool(t, "scope_contracted"), msg="scope_contracted")
  assert_true(!wmcp_has(t, "analyzed_files"), msg="list fields omitted")
  let (fs2, _files2, _dirs2) = fake_file_system()
  let (outcome2, out2, _err2) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([wmcp_call("2", "coverage", "{}")]),
    fs2,
    session,
  )
  assert_eq(exit_code_of(outcome2), 0)
  let r2 = wmcp_parse(out2[0])
  assert_true(wmcp_is_error(r2), msg="missing coverage is tool error")
  let msg2 = wmcp_tool_text(r2)
  assert_true(
    msg2.contains("wiki/coverage.json") && msg2.contains("mw generate"),
    msg="missing coverage actionable: " + msg2,
  )
  let (fs3, files3, _dirs3) = fake_file_system()
  files3.push(("wiki/coverage.json", "{broken"))
  let (outcome3, out3, _err3) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([wmcp_call("3", "coverage", "{}")]),
    fs3,
    session,
  )
  assert_eq(exit_code_of(outcome3), 0)
  let r3 = wmcp_parse(out3[0])
  assert_true(wmcp_is_error(r3), msg="corrupt coverage is tool error")
  assert_true(
    wmcp_tool_text(r3).contains("not valid JSON"),
    msg="corrupt coverage actionable",
  )
  let (fs4, files4, _dirs4) = fake_file_system()
  files4.push(("wiki/coverage.json", "[1,2,3]"))
  let (outcome4, out4, _err4) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([wmcp_call("4", "coverage", "{}")]),
    fs4,
    session,
  )
  assert_eq(exit_code_of(outcome4), 0)
  let r4 = wmcp_parse(out4[0])
  assert_true(wmcp_is_error(r4), msg="non-object coverage is tool error")
  assert_true(
    wmcp_tool_text(r4).contains("not a JSON object"),
    msg="non-object coverage actionable",
  )
  session.close()
}

///|
struct WmcpCountingFs {
  inner : FakeFileSystem
  reads : Array[Int32]
  writes : Array[Int32]
  mkdirs : Array[Int32]
  publishes : Array[Int32]
  recovers : Array[Int32]
}

///|
impl FileSystem for WmcpCountingFs with fn read_file(
  self : WmcpCountingFs,
  path : String,
) -> Result[String, FsError] {
  self.reads[0] = self.reads[0] + 1
  FileSystem::read_file(self.inner, path)
}

///|
impl FileSystem for WmcpCountingFs with fn write_file(
  self : WmcpCountingFs,
  path : String,
  content : String,
) -> Result[Unit, FsError] {
  self.writes[0] = self.writes[0] + 1
  FileSystem::write_file(self.inner, path, content)
}

///|
impl FileSystem for WmcpCountingFs with fn list_dir(
  self : WmcpCountingFs,
  path : String,
) -> Result[Array[String], FsError] {
  FileSystem::list_dir(self.inner, path)
}

///|
impl FileSystem for WmcpCountingFs with fn exists(
  self : WmcpCountingFs,
  path : String,
) -> Bool {
  FileSystem::exists(self.inner, path)
}

///|
impl FileSystem for WmcpCountingFs with fn mkdir_p(
  self : WmcpCountingFs,
  path : String,
) -> Result[Unit, FsError] {
  self.mkdirs[0] = self.mkdirs[0] + 1
  FileSystem::mkdir_p(self.inner, path)
}

///|
impl FileSystem for WmcpCountingFs with fn recover_publish(
  self : WmcpCountingFs,
  root : String,
) -> Result[PublishRecoveryView, @session.SessionError] {
  let _ = root
  self.recovers[0] = self.recovers[0] + 1
  Ok(PublishRecoveryView::{ warnings: [], full_rebuild_required: None, })
}

///|
impl FileSystem for WmcpCountingFs with fn publish_artifacts(
  self : WmcpCountingFs,
  root : String,
  run_id : String,
  artifacts : Array[@session.PublishArtifact],
  state_relative : String,
) -> Result[PublishReceipt, @session.SessionError] {
  let _ = (root, run_id, artifacts, state_relative)
  self.publishes[0] = self.publishes[0] + 1
  Err(@session.SessionError::InvalidInput("unexpected publish during mcp"))
}

///|
impl FileSystem for WmcpCountingFs with fn read_workspace_state(
  self : WmcpCountingFs,
  root : String,
) -> Result[@session.WorkspaceState?, @session.SessionError] {
  let _ = (self, root)
  Ok(None)
}

///|
impl FileSystem for WmcpCountingFs with fn read_file_limited(
  self : WmcpCountingFs,
  path : String,
  max_bytes : Int32,
) -> Result[LimitedText, FsError] {
  FileSystem::read_file_limited(self.inner, path, max_bytes)
}

///|
impl FileSystem for WmcpCountingFs with fn real_path(
  self : WmcpCountingFs,
  path : String,
) -> Result[String, FsError] {
  FileSystem::real_path(self.inner, path)
}

///|
impl FileSystem for WmcpCountingFs with fn remove_dir(
  self : WmcpCountingFs,
  path : String,
) -> Result[Unit, FsError] {
  FileSystem::remove_dir(self.inner, path)
}

///|
test "wmcp tools are zero-write and zero-model" {
  let (session, model) = wmcp_session()
  let (fs, files, _dirs) = fake_file_system()
  let (io, _out, _err) = capturing_stdio()
  let idx_outcome = run_rebuild_index_persist_fake(
    wmcp_index_flags(["mw", "index", "rebuild", "."]),
    session,
    fs,
    io,
  )
  assert_eq(exit_code_of(idx_outcome), 0)
  files.push(("README.md", "alpha beta gamma\n"))
  files.push(("wiki/coverage.json", wmcp_coverage_json))
  let snapshot_len = files.length()
  let counting = WmcpCountingFs::{
    inner: fs,
    reads: [0],
    writes: [0],
    mkdirs: [0],
    publishes: [0],
    recovers: [0],
  }
  let (tio, tout, terr) = capturing_stdio()
  let outcome = run_mcp(
    default_mcp_config(),
    counting,
    fake_line_reader(
      wmcp_lines([
        wmcp_call("1", "search", "{\"query\":\"alpha\"}"),
        wmcp_call("2", "read", "{\"path\":\"README.md\"}"),
        wmcp_call("3", "coverage", "{}"),
      ]),
    ),
    session,
    tio,
  )
  assert_eq(exit_code_of(outcome), 0)
  assert_eq(terr.length(), 0)
  assert_eq(tout.length(), 3)
  for line in tout {
    let r = wmcp_parse(line)
    assert_true(!wmcp_is_error(r), msg="tool call succeeds: " + line)
  }
  assert_true(counting.reads[0] > 0, msg="reads happened")
  assert_eq(counting.writes[0], 0)
  assert_eq(counting.mkdirs[0], 0)
  assert_eq(counting.publishes[0], 0)
  assert_eq(counting.recovers[0], 0)
  assert_eq(files.length(), snapshot_len)
  assert_eq(model.recorded_count(), 0)
  session.close()
}

///|
test "wmcp config validation rejects remote sources and unsafe dirs" {
  let (session, _model) = wmcp_session()
  let (fs, _files, _dirs) = fake_file_system()
  let bad_configs : Array[McpConfig] = [
    mcp_config("https://example.com/repo.git", "", "wiki", ".moonwiki/index"),
    mcp_config("git@github.com:org/repo.git", "", "wiki", ".moonwiki/index"),
    mcp_config(".", "", "../wiki", ".moonwiki/index"),
    mcp_config(".", "", "/abs/wiki", ".moonwiki/index"),
    mcp_config(".", "", ".moonwiki", ".moonwiki/index"),
    mcp_config(".", "", "wiki", "../index"),
    mcp_config(".", "", "", ".moonwiki/index"),
  ]
  for cfg in bad_configs {
    let (io, out, err) = capturing_stdio()
    let outcome = run_mcp(cfg, fs, fake_line_reader([]), session, io)
    assert_eq(exit_code_of(outcome), 2)
    assert_eq(out.length(), 0)
    assert_true(err.length() > 0, msg="arg error diagnostic on stderr")
  }
  session.close()
}

///|
test "wmcp search honors repository narrowing and prebuilt completeness truth" {
  let (session, model) = wmcp_session()
  let (fs, files, _dirs) = fake_file_system()
  let (io, _out, err) = capturing_stdio()
  let idx = run_rebuild_index_persist_fake(
    wmcp_index_flags(["mw", "index", "rebuild", "."]),
    session,
    fs,
    io,
  )
  assert_eq(exit_code_of(idx), 0, msg=err.join(" | "))
  let (before_outcome, before_out, before_err) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([wmcp_call("1", "search", "{\"query\":\"alpha\"}")]),
    fs,
    session,
  )
  assert_eq(exit_code_of(before_outcome), 0)
  assert_eq(before_err.length(), 0)
  let before = wmcp_parse(wmcp_tool_text(wmcp_parse(before_out[0])))
  assert_eq(wmcp_str(before, "index_source"), "prebuilt")
  assert_true(
    wmcp_arr(before, "hit_details").length() >= 2,
    msg="prebuilt index contains both alpha files: " + mcp_json_encode(before),
  )
  files.push((".moonwiki.toml", "[repository]\nexclude = [\"src/a.mbt\"]\n"))
  let (after_outcome, after_out, after_err) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([wmcp_call("2", "search", "{\"query\":\"alpha\"}")]),
    fs,
    session,
  )
  assert_eq(exit_code_of(after_outcome), 0)
  let after = wmcp_parse(wmcp_tool_text(wmcp_parse(after_out[0])))
  assert_eq(
    wmcp_str(after, "index_source"),
    "memory",
    msg="narrowing bypasses the stale prebuilt index: " + mcp_json_encode(after),
  )
  let after_hits = wmcp_arr(after, "hit_details")
  assert_true(after_hits.length() >= 1, msg="visible README still hits")
  for hit in after_hits {
    assert_true(
      wmcp_str(hit, "path") != "src/a.mbt",
      msg="excluded source file is not returned",
    )
  }
  assert_true(after_err.length() == 0, msg="narrowing is not a warning path")
  let (fs2, files2, _dirs2) = fake_file_system()
  let (io2, _out2, err2) = capturing_stdio()
  let idx2 = run_rebuild_index_persist_fake(
    wmcp_index_flags(["mw", "index", "rebuild", "."]),
    session,
    fs2,
    io2,
  )
  assert_eq(exit_code_of(idx2), 0, msg=err2.join(" | "))
  let manifest_path = ".moonwiki/index/manifest.json"
  let mut patched = false
  let mut i = 0
  while i < files2.length() {
    if files2[i].0 == manifest_path {
      files2[i] = (
        manifest_path,
        files2[i].1.replace_all(
          old="\"complete\":true",
          new="\"complete\":false",
        ),
      )
      patched = true
    }
    i = i + 1
  }
  assert_true(patched, msg="outer manifest exists")
  let (partial_outcome, partial_out, _partial_err) = wmcp_serve(
    default_mcp_config(),
    wmcp_lines([wmcp_call("3", "search", "{\"query\":\"alpha\"}")]),
    fs2,
    session,
  )
  assert_eq(exit_code_of(partial_outcome), 0)
  let partial = wmcp_parse(wmcp_tool_text(wmcp_parse(partial_out[0])))
  assert_eq(wmcp_str(partial, "index_source"), "prebuilt")
  assert_true(
    wmcp_bool(partial, "partial"),
    msg="complete=false marks MCP search partial: " + mcp_json_encode(partial),
  )
  let warnings = wmcp_arr(partial, "warnings")
  let mut saw_partial_warning = false
  for warning in warnings {
    match warning {
      JString(text) =>
        if text.contains("search index is partial") {
          saw_partial_warning = true
        }
      _ => ()
    }
  }
  assert_true(saw_partial_warning, msg="partial warning present")
  assert_eq(model.recorded_count(), 0, msg="search never calls the model")
  let _ = (files, before_err)
  session.close()
}
