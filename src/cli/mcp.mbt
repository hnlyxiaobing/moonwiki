///|
const MCP_SEARCH_QUERY_MAX_CHARS : Int32 = 512

///|
const MCP_SEARCH_LIMIT_DEFAULT : Int32 = 10

///|
const MCP_SEARCH_LIMIT_MAX : Int32 = 50

///|
const MCP_READ_DEFAULT_LINES : Int32 = 120

///|
const MCP_READ_MAX_LINES : Int32 = 400

///|
const MCP_READ_MAX_FILE_BYTES : Int32 = 2_097_152

///|
const MCP_READ_MAX_OUTPUT_BYTES : Int32 = 524_288

///|
const MCP_READ_PATH_MAX_CHARS : Int32 = 1024

///|
const MCP_ERR_PARSE : Int32 = -32700

///|
const MCP_ERR_INVALID_REQUEST : Int32 = -32600

///|
const MCP_ERR_METHOD_NOT_FOUND : Int32 = -32601

///|
const MCP_ERR_INVALID_PARAMS : Int32 = -32602

///|
let mcp_supported_protocol_versions : Array[String] = [
  "2024-11-05", "2025-03-26", "2025-06-18",
]

///|
const MCP_LATEST_PROTOCOL_VERSION : String = "2025-06-18"

///|
pub struct McpConfig {
  source : String
  subdir : String
  out : String
  index_dir : String
  workspace : String?
}

///|
priv struct McpWorkspaceRuntime {
  root : String
  manifest : @session.WorkspaceManifest
}

///|
pub fn default_mcp_config() -> McpConfig {
  McpConfig::{
    source: ".",
    subdir: "",
    out: "wiki",
    index_dir: ".moonwiki/index",
    workspace: None,
  }
}

///|
pub fn mcp_config(
  source : String,
  subdir : String,
  out : String,
  index_dir : String,
) -> McpConfig {
  McpConfig::{ source, subdir, out, index_dir, workspace: None, }
}

///|
pub fn mcp_workspace_config(workspace : String) -> McpConfig {
  McpConfig::{
    source: ".",
    subdir: "",
    out: "wiki",
    index_dir: ".moonwiki/index",
    workspace: Some(workspace),
  }
}

///|
fn mcp_config_from_flags(f : McpFlags) -> McpConfig {
  McpConfig::{
    source: match f.source {
      Some(s) => s
      None => "."
    },
    subdir: f.subdir,
    out: f.out,
    index_dir: f.index_dir,
    workspace: f.workspace,
  }
}

///|
fn mcp_normalize_relative_dir(raw : String) -> Result[String, String] {
  if raw.length() == 0 {
    return Err("directory must not be empty")
  }
  for c in raw {
    let code = c.to_int()
    if code < 32 || code == 127 {
      return Err("directory contains control characters")
    }
  }
  let mut s = raw.replace_all(old="\\", new="/")
  let mut stripping = true
  while stripping {
    if s.has_prefix("./") {
      s = s[2:].to_owned()
    } else {
      stripping = false
    }
  }
  while s.length() > 0 && s.at(s.length() - 1) == '/' {
    s = s[:s.length() - 1].to_owned()
  }
  if s.length() == 0 {
    return Err("directory must not be empty")
  }
  if s.has_prefix("/") {
    return Err("absolute paths are not allowed")
  }
  if s.contains_char(':') {
    return Err("drive-qualified paths are not allowed")
  }
  for raw_seg in s.split("/") {
    let seg = raw_seg.to_owned()
    if seg.length() == 0 {
      return Err("path must not contain empty segments")
    }
    if seg == "." || seg == ".." {
      return Err("path must not contain '.' or '..' segments")
    }
  }
  Ok(s)
}

///|
fn mcp_first_segment(path : String) -> String {
  let mut out = ""
  for c in path {
    if c == '/' {
      break
    }
    out = out + c.to_string()
  }
  out
}

///|
fn mcp_validate_config(config : McpConfig) -> Result[McpConfig, String] {
  match config.workspace {
    Some(ws) => {
      if ws.length() == 0 {
        return Err("--workspace must not be empty")
      }
      if is_remote(ws) {
        return Err(
          "workspace only supports local paths; remote URLs are not supported (zero-network contract)",
        )
      }
      for c in ws {
        let code = c.to_int()
        if code < 32 || code == 127 {
          return Err("--workspace contains control characters")
        }
      }
      return Ok(McpConfig::{
        source: ".",
        subdir: "",
        out: "wiki",
        index_dir: ".moonwiki/index",
        workspace: Some(ws),
      })
    }
    None => ()
  }
  if config.source.length() == 0 {
    return Err("mcp source must not be empty")
  }
  if is_remote(config.source) {
    return Err(
      "mcp only supports local source directories; remote URLs are not supported (zero-network contract)",
    )
  }
  for c in config.source {
    let code = c.to_int()
    if code < 32 || code == 127 {
      return Err("mcp source contains control characters")
    }
  }
  let out = match mcp_normalize_relative_dir(config.out) {
    Ok(v) => v
    Err(e) => return Err("--out: " + e)
  }
  let out_first = mcp_first_segment(out)
  if out_first == ".moonwiki" || out_first == ".git" {
    return Err("--out: .moonwiki and .git directories are not allowed")
  }
  let index_dir = match mcp_normalize_relative_dir(config.index_dir) {
    Ok(v) => v
    Err(e) => return Err("--index: " + e)
  }
  Ok(McpConfig::{
    source: config.source,
    subdir: config.subdir,
    out,
    index_dir,
    workspace: None,
  })
}

///|
pub fn[G : @spi.GitAccess, M, E, FS : FileSystem, LR : LineReader] run_mcp(
  config : McpConfig,
  fs : FS,
  reader : LR,
  session : @session.Session[G, M, E],
  io : Stdio,
) -> CliOutcome {
  let validated = match mcp_validate_config(config) {
    Ok(c) => c
    Err(msg) => {
      let outcome = ArgError(msg)
      report_outcome(outcome, io)
      return outcome
    }
  }
  let config = validated
  let workspace : McpWorkspaceRuntime? = match config.workspace {
    Some(ws) =>
      match workspace_load_manifest(fs, ws) {
        Ok((root, manifest)) => {
          for warning in manifest.warnings {
            io.err("warning: workspace: " + warning)
          }
          Some(McpWorkspaceRuntime::{ root, manifest, })
        }
        Err(msg) => {
          let outcome = ArgError(msg)
          report_outcome(outcome, io)
          return outcome
        }
      }
    None => None
  }
  let mut running = true
  while running {
    match reader.next_line() {
      Line(text) => {
        let trimmed = text.trim().to_owned()
        if trimmed.length() > 0 {
          match mcp_handle_line(text, config, fs, session, io, workspace) {
            Some(response) => io.out(response)
            None => ()
          }
        }
      }
      TooLong =>
        io.out(
          mcp_error_response(
            "null",
            MCP_ERR_PARSE,
            "parse error: message line exceeds maximum length of 1048576 bytes",
          ),
        )
      InvalidUtf8 =>
        io.out(
          mcp_error_response(
            "null",
            MCP_ERR_PARSE,
            "parse error: message is not valid UTF-8",
          ),
        )
      Eof => running = false
      IoError => {
        io.err("error: mcp: failed to read stdin")
        return Internal("mcp: failed to read stdin")
      }
    }
  }
  Ok
}

///|
fn mcp_fields_get(fields : Array[(String, McpJson)], key : String) -> McpJson? {
  for pair in fields {
    if pair.0 == key {
      return Some(pair.1)
    }
  }
  None
}

///|
fn mcp_ok_response(id_json : String, result_json : String) -> String {
  json_object([
    ("jsonrpc", json_string("2.0")),
    ("id", id_json),
    ("result", result_json),
  ])
}

///|
fn mcp_error_response(
  id_json : String,
  code : Int32,
  message : String,
) -> String {
  json_object([
    ("jsonrpc", json_string("2.0")),
    ("id", id_json),
    (
      "error",
      json_object([
        ("code", code.to_string()),
        ("message", json_string(message)),
      ]),
    ),
  ])
}

///|
fn mcp_tool_result_response(
  id_json : String,
  text : String,
  is_error : Bool,
) -> String {
  let item = json_object([
    ("type", json_string("text")),
    ("text", json_string(text)),
  ])
  let result = json_object([
    ("content", "[" + item + "]"),
    ("isError", json_bool(is_error)),
  ])
  mcp_ok_response(id_json, result)
}

///|
fn[G : @spi.GitAccess, M, E, FS : FileSystem] mcp_handle_line(
  line : String,
  config : McpConfig,
  fs : FS,
  session : @session.Session[G, M, E],
  io : Stdio,
  workspace : McpWorkspaceRuntime?,
) -> String? {
  let parsed = match parse_mcp_json(line) {
    Ok(v) => v
    Err(_) =>
      return Some(mcp_error_response("null", MCP_ERR_PARSE, "parse error"))
  }
  match parsed {
    JArray(_) =>
      Some(
        mcp_error_response(
          "null",
          MCP_ERR_INVALID_REQUEST,
          "invalid request: batch requests are not supported",
        ),
      )
    JObject(fields) =>
      mcp_handle_request(fields, config, fs, session, io, workspace)
    _ =>
      Some(
        mcp_error_response("null", MCP_ERR_INVALID_REQUEST, "invalid request"),
      )
  }
}

///|
fn[G : @spi.GitAccess, M, E, FS : FileSystem] mcp_handle_request(
  fields : Array[(String, McpJson)],
  config : McpConfig,
  fs : FS,
  session : @session.Session[G, M, E],
  io : Stdio,
  workspace : McpWorkspaceRuntime?,
) -> String? {
  let id_opt : String? = match mcp_fields_get(fields, "id") {
    None => None
    Some(JNull) => Some("null")
    Some(JString(s)) => Some(json_string(s))
    Some(JNumber(raw)) => Some(raw)
    Some(_) =>
      return Some(
        mcp_error_response(
          "null",
          MCP_ERR_INVALID_REQUEST,
          "invalid request: id must be a string, number, or null",
        ),
      )
  }
  let id_for_error = match id_opt {
    Some(s) => s
    None => "null"
  }
  let jsonrpc_ok = match mcp_fields_get(fields, "jsonrpc") {
    Some(JString(v)) => v == "2.0"
    _ => false
  }
  if !jsonrpc_ok {
    return Some(
      mcp_error_response(
        id_for_error,
        MCP_ERR_INVALID_REQUEST,
        "invalid request: jsonrpc must be \"2.0\"",
      ),
    )
  }
  let method_name = match mcp_fields_get(fields, "method") {
    Some(JString(m)) => m
    _ =>
      return Some(
        mcp_error_response(
          id_for_error,
          MCP_ERR_INVALID_REQUEST,
          "invalid request: method must be a string",
        ),
      )
  }
  if method_name.length() == 0 {
    return Some(
      mcp_error_response(
        id_for_error,
        MCP_ERR_INVALID_REQUEST,
        "invalid request: method must not be empty",
      ),
    )
  }
  let id_json = match id_opt {
    Some(s) => s
    None => return None
  }
  let params : Array[(String, McpJson)] = match
    mcp_fields_get(fields, "params") {
    None => []
    Some(JNull) => []
    Some(JObject(param_fields)) => param_fields
    Some(_) =>
      return Some(
        mcp_error_response(
          id_json,
          MCP_ERR_INVALID_PARAMS,
          "invalid params: params must be an object",
        ),
      )
  }
  if method_name == "initialize" {
    Some(mcp_ok_response(id_json, mcp_initialize_result(params)))
  } else if method_name == "notifications/initialized" {
    Some(mcp_ok_response(id_json, "{}"))
  } else if method_name == "ping" {
    Some(mcp_ok_response(id_json, "{}"))
  } else if method_name == "tools/list" {
    Some(
      mcp_ok_response(
        id_json,
        mcp_tools_list_result(
          match workspace {
            Some(_) => true
            None => false
          },
        ),
      ),
    )
  } else if method_name == "tools/call" {
    Some(
      mcp_handle_tools_call(id_json, params, config, fs, session, io, workspace),
    )
  } else {
    Some(
      mcp_error_response(
        id_json,
        MCP_ERR_METHOD_NOT_FOUND,
        "method not found: " + method_name,
      ),
    )
  }
}

///|
fn mcp_protocol_version_supported(version : String) -> Bool {
  for supported in mcp_supported_protocol_versions {
    if supported == version {
      return true
    }
  }
  false
}

///|
fn mcp_negotiate_protocol_version(requested : String) -> String {
  if mcp_protocol_version_supported(requested) {
    requested
  } else {
    MCP_LATEST_PROTOCOL_VERSION
  }
}

///|
fn mcp_initialize_result(params : Array[(String, McpJson)]) -> String {
  let requested = match mcp_fields_get(params, "protocolVersion") {
    Some(JString(v)) => v
    _ => ""
  }
  let negotiated = mcp_negotiate_protocol_version(requested)
  json_object([
    ("protocolVersion", json_string(negotiated)),
    ("capabilities", json_object([("tools", "{}")])),
    (
      "serverInfo",
      json_object([
        ("name", json_string("moonwiki")),
        ("version", json_string(CLI_VERSION)),
      ]),
    ),
  ])
}

///|
fn mcp_search_input_schema() -> String {
  let properties = json_object([
    (
      "query",
      json_object([
        ("type", json_string("string")),
        (
          "description",
          json_string("Non-empty search query (maximum 512 characters)."),
        ),
      ]),
    ),
    (
      "limit",
      json_object([
        ("type", json_string("integer")),
        ("minimum", "1"),
        ("maximum", "50"),
        ("default", "10"),
        (
          "description",
          json_string("Maximum number of hits to return (1..50, default 10)."),
        ),
      ]),
    ),
  ])
  json_object([
    ("type", json_string("object")),
    ("properties", properties),
    ("required", "[" + json_string("query") + "]"),
    ("additionalProperties", "false"),
  ])
}

///|
fn mcp_read_input_schema(workspace_mode : Bool) -> String {
  let path_prop = json_object([
    ("type", json_string("string")),
    (
      "description",
      json_string(
        "Relative POSIX-style path: an indexed source path, or a generated wiki artifact under <out>/.",
      ),
    ),
  ])
  let start_prop = json_object([
    ("type", json_string("integer")),
    ("minimum", "1"),
    ("description", json_string("1-based first line to return (default 1).")),
  ])
  let end_prop = json_object([
    ("type", json_string("integer")),
    ("minimum", "1"),
    (
      "description",
      json_string(
        "1-based last line to return (default start_line + 119; at most 400 lines per call).",
      ),
    ),
  ])
  let member_prop = json_object([
    ("type", json_string("string")),
    (
      "description",
      json_string(
        "Workspace member id (required in workspace mode; single-repo mode rejects this argument).",
      ),
    ),
  ])
  let properties = if workspace_mode {
    json_object([
      ("member", member_prop),
      ("path", path_prop),
      ("start_line", start_prop),
      ("end_line", end_prop),
    ])
  } else {
    json_object([
      ("path", path_prop),
      ("start_line", start_prop),
      ("end_line", end_prop),
    ])
  }
  let required = if workspace_mode {
    "[" + json_string("path") + "," + json_string("member") + "]"
  } else {
    "[" + json_string("path") + "]"
  }
  json_object([
    ("type", json_string("object")),
    ("properties", properties),
    ("required", required),
    ("additionalProperties", "false"),
  ])
}

///|
fn mcp_coverage_input_schema() -> String {
  json_object([
    ("type", json_string("object")),
    ("properties", "{}"),
    ("required", "[]"),
    ("additionalProperties", "false"),
  ])
}

///|
fn mcp_tools_list_result(workspace_mode : Bool) -> String {
  let search_tool = json_object([
    ("name", json_string("search")),
    (
      "description",
      json_string(
        "Search the prebuilt BM25 index (falls back to an in-memory index over the source snapshot). Read-only, zero model, zero network.",
      ),
    ),
    ("inputSchema", mcp_search_input_schema()),
  ])
  let read_tool = json_object([
    ("name", json_string("read")),
    (
      "description",
      json_string(
        "Read a slice of an indexed source file or a generated wiki artifact under <out>/. Rejects absolute paths, '..' escapes, .moonwiki/** and .git/**.",
      ),
    ),
    ("inputSchema", mcp_read_input_schema(workspace_mode)),
  ])
  let coverage_tool = json_object([
    ("name", json_string("coverage")),
    (
      "description",
      json_string(
        "Summarize the generated coverage artifact at <out>/coverage.json (deterministic scalar fields plus source path).",
      ),
    ),
    ("inputSchema", mcp_coverage_input_schema()),
  ])
  json_object([
    ("tools", "[" + search_tool + "," + read_tool + "," + coverage_tool + "]"),
  ])
}

///|
priv enum McpToolOutcome {
  ToolOk(String)
  ToolErr(String)
}

///|
fn[G : @spi.GitAccess, M, E, FS : FileSystem] mcp_handle_tools_call(
  id_json : String,
  params : Array[(String, McpJson)],
  config : McpConfig,
  fs : FS,
  session : @session.Session[G, M, E],
  io : Stdio,
  workspace : McpWorkspaceRuntime?,
) -> String {
  let name = match mcp_fields_get(params, "name") {
    Some(JString(v)) => v
    _ =>
      return mcp_error_response(
        id_json,
        MCP_ERR_INVALID_PARAMS,
        "invalid params: tools/call requires a string 'name'",
      )
  }
  let args_fields : Array[(String, McpJson)] = match
    mcp_fields_get(params, "arguments") {
    None => []
    Some(JNull) => []
    Some(JObject(fields)) => fields
    Some(_) =>
      return mcp_error_response(
        id_json,
        MCP_ERR_INVALID_PARAMS,
        "invalid params: 'arguments' must be an object",
      )
  }
  if name == "search" {
    match mcp_parse_search_args(args_fields) {
      Err(msg) =>
        mcp_error_response(
          id_json,
          MCP_ERR_INVALID_PARAMS,
          "invalid params: " + msg,
        )
      Ok(args) =>
        match mcp_tool_search(args, config, fs, session, io, workspace) {
          ToolOk(text) => mcp_tool_result_response(id_json, text, false)
          ToolErr(msg) => mcp_tool_result_response(id_json, msg, true)
        }
    }
  } else if name == "read" {
    match
      mcp_parse_read_args(
        args_fields,
        match workspace {
          Some(_) => true
          None => false
        },
      ) {
      Err(msg) =>
        mcp_error_response(
          id_json,
          MCP_ERR_INVALID_PARAMS,
          "invalid params: " + msg,
        )
      Ok(args) =>
        match mcp_tool_read(args, config, fs, workspace) {
          ToolOk(text) => mcp_tool_result_response(id_json, text, false)
          ToolErr(msg) => mcp_tool_result_response(id_json, msg, true)
        }
    }
  } else if name == "coverage" {
    match mcp_check_empty_args(args_fields) {
      Err(msg) =>
        mcp_error_response(
          id_json,
          MCP_ERR_INVALID_PARAMS,
          "invalid params: " + msg,
        )
      Ok(_) =>
        match mcp_tool_coverage(config, fs, workspace) {
          ToolOk(text) => mcp_tool_result_response(id_json, text, false)
          ToolErr(msg) => mcp_tool_result_response(id_json, msg, true)
        }
    }
  } else {
    mcp_error_response(id_json, MCP_ERR_INVALID_PARAMS, "unknown tool: " + name)
  }
}

///|
fn mcp_outcome_message(c : CliOutcome) -> String {
  match c {
    ArgError(msg) => msg
    SessionFailed(e) => e.message()
    Internal(msg) => msg
    ScopeContracted => "scope contracted"
    BudgetPartial => "budget exhausted"
    ValidationIssues => "validation failed"
    Ok => ""
  }
}

///|
priv struct McpSearchArgs {
  query : String
  limit : Int32
}

///|
priv struct McpReadArgs {
  path : String
  start_line : Int32?
  end_line : Int32?
  member_id : String?
}

///|
fn mcp_parse_search_args(
  fields : Array[(String, McpJson)],
) -> Result[McpSearchArgs, String] {
  let mut query : String? = None
  let mut limit : Int32? = None
  for pair in fields {
    let key = pair.0
    if key == "query" {
      match pair.1 {
        JString(s) => query = Some(s)
        _ => return Err("'query' must be a string")
      }
    } else if key == "limit" {
      match mcp_json_uint(pair.1) {
        Some(n) => limit = Some(n)
        None => return Err("'limit' must be an integer in [1, 50]")
      }
    } else {
      return Err("unknown argument '" + key + "'")
    }
  }
  let q = match query {
    Some(s) => s
    None => return Err("'query' is required")
  }
  if q.trim().to_owned().length() == 0 {
    return Err("'query' must not be empty")
  }
  if q.length() > MCP_SEARCH_QUERY_MAX_CHARS {
    return Err("'query' exceeds the maximum length of 512 characters")
  }
  let l = match limit {
    Some(n) =>
      if n < 1 || n > MCP_SEARCH_LIMIT_MAX {
        return Err("'limit' must be an integer in [1, 50]")
      } else {
        n
      }
    None => MCP_SEARCH_LIMIT_DEFAULT
  }
  Ok(McpSearchArgs::{ query: q, limit: l, })
}

///|
fn mcp_parse_read_args(
  fields : Array[(String, McpJson)],
  workspace_mode : Bool,
) -> Result[McpReadArgs, String] {
  let mut path : String? = None
  let mut start_line : Int32? = None
  let mut end_line : Int32? = None
  let mut member_id : String? = None
  for pair in fields {
    let key = pair.0
    if key == "path" {
      match pair.1 {
        JString(s) => path = Some(s)
        _ => return Err("'path' must be a string")
      }
    } else if key == "member" && workspace_mode {
      match pair.1 {
        JString(s) =>
          if s.length() == 0 {
            return Err("'member' must not be empty")
          } else if s.length() > 64 {
            return Err("'member' is too long (maximum 64 characters)")
          } else {
            member_id = Some(s)
          }
        _ => return Err("'member' must be a string")
      }
    } else if key == "start_line" {
      match mcp_json_uint(pair.1) {
        Some(n) =>
          if n >= 1 {
            start_line = Some(n)
          } else {
            return Err("'start_line' must be an integer >= 1")
          }
        None => return Err("'start_line' must be an integer >= 1")
      }
    } else if key == "end_line" {
      match mcp_json_uint(pair.1) {
        Some(n) =>
          if n >= 1 {
            end_line = Some(n)
          } else {
            return Err("'end_line' must be an integer >= 1")
          }
        None => return Err("'end_line' must be an integer >= 1")
      }
    } else {
      return Err("unknown argument '" + key + "'")
    }
  }
  let p = match path {
    Some(s) => s
    None => return Err("'path' is required")
  }
  if p.length() == 0 {
    return Err("'path' must not be empty")
  }
  if p.length() > MCP_READ_PATH_MAX_CHARS {
    return Err("'path' is too long (maximum 1024 characters)")
  }
  match (start_line, end_line) {
    (Some(s), Some(e)) =>
      if e < s {
        return Err("'end_line' must be >= 'start_line'")
      }
    _ => ()
  }
  if workspace_mode && member_id == None {
    return Err("'member' is required in workspace mode")
  }
  Ok(McpReadArgs::{ path: p, start_line, end_line, member_id, })
}

///|
fn mcp_check_empty_args(
  fields : Array[(String, McpJson)],
) -> Result[Unit, String] {
  for pair in fields {
    return Err("unknown argument '" + pair.0 + "'")
  }
  Ok(())
}

///|
fn[G : @spi.GitAccess, M, E, FS : FileSystem] mcp_tool_search(
  args : McpSearchArgs,
  config : McpConfig,
  fs : FS,
  session : @session.Session[G, M, E],
  io : Stdio,
  workspace : McpWorkspaceRuntime?,
) -> McpToolOutcome {
  match workspace {
    Some(ws) => {
      let exec = workspace_search_execute(
        fs,
        session,
        ws.root,
        ws.manifest,
        args.query,
        args.limit,
      )
      let payload = json_object([
        ("query", json_string(args.query)),
        ("hits", exec.hits.length().to_string()),
        ("hit_details", workspace_hit_details_json(exec.hits)),
        ("members", json_string_array(exec.members)),
        ("missing_members", json_string_array(exec.missing_members)),
        ("failed_members", json_string_array(exec.failed_members)),
        ("degraded_members", json_string_array(exec.degraded_members)),
        ("partial", json_bool(exec.partial)),
        ("warnings", json_string_array(exec.warnings)),
      ])
      return ToolOk(payload)
    }
    None => ()
  }
  let (policy, narrows) = match
    build_repo_policy_and_narrows(fs, io, source=config.source) {
    Ok(pair) => pair
    Err(c) => return ToolErr("search is unavailable: " + mcp_outcome_message(c))
  }
  let source = match source_of(Some(config.source), config.subdir) {
    Ok(s) => s
    Err(c) => return ToolErr("search is unavailable: " + mcp_outcome_message(c))
  }
  let prebuilt_info = read_prebuilt_index_info(fs, config.index_dir, narrows)
  let opts = @session.SearchOptions::{
    run_id: "moonwiki-mcp-search",
    source,
    inventory_policy: policy,
    query: args.query,
    limit: args.limit,
    prebuilt_index_files: if narrows {
      None
    } else {
      Some(prebuilt_info.files)
    },
  }
  match session.search(opts, make_control()) {
    Ok(report) => {
      let (partial, warnings) = prebuilt_search_truth(report, prebuilt_info)
      let payload = json_object([
        ("query", json_string(report.query)),
        ("hits", report.hits.length().to_string()),
        ("hit_details", search_hit_details_json(report)),
        ("index_source", json_string(report.index_source)),
        ("index_chunk_count", report.index_chunk_count.to_string()),
        ("partial", json_bool(partial)),
        ("warnings", json_string_array(warnings)),
      ])
      ToolOk(payload)
    }
    Err(e) => ToolErr("search failed: " + e.message())
  }
}

///|
fn mcp_push_unique(items : Array[String], value : String) -> Unit {
  for item in items {
    if item == value {
      return
    }
  }
  items.push(value)
}

///|
fn mcp_contains(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
fn mcp_path_rejection(path : String) -> String? {
  if path.length() == 0 {
    return Some("path is empty")
  }
  if path.length() > MCP_READ_PATH_MAX_CHARS {
    return Some("path is too long")
  }
  for c in path {
    let code = c.to_int()
    if code < 32 || code == 127 {
      return Some("path contains control characters")
    }
    if c == '\\' {
      return Some("path must use forward slashes")
    }
    if c == ':' {
      return Some("absolute or drive-qualified paths are not allowed")
    }
  }
  if path.has_prefix("/") {
    return Some("absolute paths are not allowed")
  }
  for raw_seg in path.split("/") {
    let seg = raw_seg.to_owned()
    if seg.length() == 0 {
      return Some("path must not contain empty segments")
    }
    if seg == "." || seg == ".." {
      return Some("path must not contain '.' or '..' segments")
    }
    if seg == ".moonwiki" || seg == ".git" {
      return Some("access to .moonwiki and .git is not allowed")
    }
  }
  None
}

///|
#cfg(platform="windows")
fn mcp_path_compare_key(path : String) -> String {
  let normalized = path.replace_all(old="\\", new="/").to_upper()
  let mut end = normalized.length()
  while end > 1 && normalized.at(end - 1) == '/' {
    end = end - 1
  }
  normalized[:end].to_owned()
}

///|
#cfg(not(platform="windows"))
fn mcp_path_compare_key(path : String) -> String {
  let normalized = path.replace_all(old="\\", new="/")
  let mut end = normalized.length()
  while end > 1 && normalized.at(end - 1) == '/' {
    end = end - 1
  }
  normalized[:end].to_owned()
}

///|
fn mcp_path_has_dot_segment(path : String) -> Bool {
  for raw in path.split("/") {
    let seg = raw.trim().to_owned()
    if seg == "." || seg == ".." {
      return true
    }
  }
  false
}

///|
fn mcp_path_within_root(candidate : String, root : String) -> Bool {
  if mcp_path_has_dot_segment(candidate) ||
    (root != "." && mcp_path_has_dot_segment(root)) {
    return false
  }
  let c = mcp_path_compare_key(candidate)
  let r = mcp_path_compare_key(root)
  if r == "." || r.length() == 0 {
    return !(c.has_prefix("/") || c == ".." || c.has_prefix("../"))
  }
  c == r || c.has_prefix(r + "/")
}

///|
fn mcp_source_fs_path(source : String, rel : String) -> String {
  let normalized = source.replace_all(old="\\", new="/")
  let mut root = normalized
  while root.length() > 1 && root.at(root.length() - 1) == '/' {
    root = root[:root.length() - 1].to_owned()
  }
  if root == "." || root.length() == 0 {
    rel
  } else {
    root + "/" + rel
  }
}

///|
fn[FS : FileSystem] mcp_read_chunk_paths_at(
  fs : FS,
  index_dir_fs : String,
  index_label : String,
  out_label : String,
) -> Result[Array[String], String] {
  let chunks_path = index_dir_fs + "/chunks.jsonl"
  let shown_path = index_label + "/chunks.jsonl"
  let content = match fs.read_file(chunks_path) {
    Ok(c) => c
    Err(NotFound) =>
      return Err(
        "index chunks file not found at " +
        shown_path +
        "; run 'mw generate' or 'mw index rebuild' first, or read generated wiki artifacts under " +
        out_label +
        "/",
      )
    Err(_) =>
      return Err(
        "index chunks file is not readable at " +
        shown_path +
        "; run 'mw index rebuild' or read generated wiki artifacts under " +
        out_label +
        "/",
      )
  }
  let paths : Array[String] = []
  for raw in content.split("\n") {
    let line = raw.trim().to_owned()
    if line.length() > 0 {
      let parsed = match parse_mcp_json(line) {
        Ok(v) => v
        Err(_) =>
          return Err(
            "index chunks file is corrupt at " +
            shown_path +
            "; run 'mw index rebuild' to regenerate it",
          )
      }
      match mcp_obj_get(parsed, "path") {
        Some(JString(p)) => mcp_push_unique(paths, p)
        _ =>
          return Err(
            "index chunks file is corrupt at " +
            shown_path +
            "; run 'mw index rebuild' to regenerate it",
          )
      }
    }
  }
  Ok(paths)
}

///|
fn[FS : FileSystem] mcp_read_chunk_paths(
  fs : FS,
  config : McpConfig,
) -> Result[Array[String], String] {
  mcp_read_chunk_paths_at(fs, config.index_dir, config.index_dir, config.out)
}

///|
fn mcp_split_lines(content : String) -> Array[String] {
  let out : Array[String] = []
  if content.length() == 0 {
    return out
  }
  let parts = content.split("\n").collect()
  let n = parts.length()
  let mut i = 0
  while i < n {
    let raw = parts[i]
    if !(i == n - 1 && raw.length() == 0) {
      let line = if raw.length() > 0 && raw.at(raw.length() - 1).to_int() == 13 {
        raw[0:raw.length() - 1].to_owned()
      } else {
        raw.to_owned()
      }
      out.push(line)
    }
    i = i + 1
  }
  out
}

///|
fn mcp_utf8_len(s : String) -> Int32 {
  let mut n = 0
  for c in s {
    let code = c.to_int()
    if code < 0x80 {
      n = n + 1
    } else if code < 0x800 {
      n = n + 2
    } else if code < 0x10000 {
      n = n + 3
    } else {
      n = n + 4
    }
  }
  n
}

///|
fn mcp_truncate_utf8(s : String, max_bytes : Int32) -> String {
  if max_bytes <= 0 {
    return ""
  }
  let buf = StringBuilder()
  let mut used = 0
  let mut stopped = false
  for c in s {
    if stopped {
      continue
    }
    let code = c.to_int()
    let bytes = if code < 0x80 {
      1
    } else if code < 0x800 {
      2
    } else if code < 0x10000 {
      3
    } else {
      4
    }
    if used + bytes > max_bytes {
      stopped = true
    } else {
      buf.write_char(c)
      used = used + bytes
    }
  }
  buf.to_string()
}

///|
fn mcp_find_member(
  manifest : @session.WorkspaceManifest,
  member_id : String,
) -> @session.WorkspaceMember? {
  for m in manifest.members {
    if m.id == member_id {
      return Some(m)
    }
  }
  None
}

///|
fn[FS : FileSystem] mcp_read_file_slice(
  args : McpReadArgs,
  path : String,
  fs_path : String,
  member_id : String?,
  fs : FS,
  allowed_root : String,
) -> McpToolOutcome {
  let resolved = match fs.real_path(fs_path) {
    Ok(value) => value
    Err(NotFound) => return ToolErr("file not found: " + path)
    Err(InvalidPath) => return ToolErr("access denied: invalid path: " + path)
    Err(IoError) =>
      return ToolErr("access denied: cannot resolve path safely: " + path)
  }
  let root_resolved = match fs.real_path(allowed_root) {
    Ok(value) => value
    Err(_) =>
      return ToolErr(
        "access denied: cannot resolve the allowed root for: " + path,
      )
  }
  if !mcp_path_within_root(resolved, root_resolved) {
    return ToolErr(
      "access denied: path resolves outside the allowed wiki/source root: " +
      path,
    )
  }
  let content = match fs.read_file_limited(fs_path, MCP_READ_MAX_FILE_BYTES) {
    Ok(limited) =>
      if limited.truncated {
        return ToolErr("file exceeds the 2 MiB read limit: " + path)
      } else {
        limited.text
      }
    Err(NotFound) => return ToolErr("file not found: " + path)
    Err(InvalidPath) => return ToolErr("access denied: invalid path: " + path)
    Err(IoError) => return ToolErr("file is not readable: " + path)
  }
  let bytes = @encoding/utf8.encode(content)
  if bytes.length() > MCP_READ_MAX_FILE_BYTES {
    return ToolErr("file exceeds the 2 MiB read limit: " + path)
  }
  let lines = mcp_split_lines(content)
  let total = lines.length()
  let start = match args.start_line {
    Some(s) => s
    None => 1
  }
  if start > total {
    return ToolErr(
      "start_line " +
      start.to_string() +
      " is beyond the end of the file (" +
      total.to_string() +
      " lines)",
    )
  }
  let req_end = match args.end_line {
    Some(e) => e
    None => start + MCP_READ_DEFAULT_LINES - 1
  }
  let end_limit = start + MCP_READ_MAX_LINES - 1
  let wanted_end = if req_end > total { total } else { req_end }
  let clamped_end = if wanted_end > end_limit { end_limit } else { wanted_end }
  let mut truncated = clamped_end < wanted_end ||
    (args.end_line == None && clamped_end < total)
  let buf = StringBuilder()
  let mut remaining = MCP_READ_MAX_OUTPUT_BYTES
  let mut last = start - 1
  let mut line_no = start
  let mut stopped = false
  while line_no <= clamped_end && !stopped {
    let line = lines[line_no - 1]
    let need_newline = if line_no > start { 1 } else { 0 }
    let line_bytes = mcp_utf8_len(line)
    let need = line_bytes + need_newline
    if need <= remaining {
      if need_newline == 1 {
        buf.write_char('\n')
        remaining = remaining - 1
      }
      buf.write_string(line)
      remaining = remaining - line_bytes
      last = line_no
    } else {
      if need_newline == 1 && remaining > 0 {
        buf.write_char('\n')
        remaining = remaining - 1
      }
      if remaining > 0 {
        let piece = mcp_truncate_utf8(line, remaining)
        buf.write_string(piece)
        remaining = remaining - mcp_utf8_len(piece)
        last = line_no
      }
      truncated = true
      stopped = true
    }
    line_no = line_no + 1
  }
  let pairs : Array[(String, String)] = match member_id {
    Some(id) => [("member", json_string(id))]
    None => []
  }
  pairs.push(("path", json_string(path)))
  pairs.push(("start_line", start.to_string()))
  pairs.push(("end_line", last.to_string()))
  pairs.push(("total_lines", total.to_string()))
  pairs.push(("truncated", json_bool(truncated)))
  pairs.push(("text", json_string(buf.to_string())))
  ToolOk(json_object(pairs))
}

///|
fn[FS : FileSystem] mcp_tool_read(
  args : McpReadArgs,
  config : McpConfig,
  fs : FS,
  workspace : McpWorkspaceRuntime?,
) -> McpToolOutcome {
  let path = args.path
  match workspace {
    Some(ws) => {
      let member_id = match args.member_id {
        Some(id) => id
        None => return ToolErr("'member' is required in workspace mode")
      }
      let m = match mcp_find_member(ws.manifest, member_id) {
        Some(found) => found
        None =>
          return ToolErr(
            "access denied: unknown workspace member: " + member_id,
          )
      }
      match mcp_path_rejection(path) {
        Some(reason) => return ToolErr("access denied: " + reason + ": " + path)
        None => ()
      }
      let member_root = workspace_join(ws.root, m.path)
      let wiki_prefix = m.out + "/"
      let is_wiki = path.has_prefix(wiki_prefix) &&
        (path.has_suffix(".md") || path.has_suffix(".json"))
      let fs_path = if is_wiki {
        member_root + "/" + path
      } else {
        let index_label = workspace_join(m.path, m.index)
        let out_label = workspace_join(m.path, m.out)
        match
          mcp_read_chunk_paths_at(
            fs,
            member_root + "/" + m.index,
            index_label,
            out_label,
          ) {
          Err(msg) => return ToolErr(msg)
          Ok(paths) =>
            if !mcp_contains(paths, path) {
              return ToolErr(
                "access denied: path is not an indexed source file or a generated wiki artifact under " +
                out_label +
                "/ for member '" +
                member_id +
                "' (run 'mw generate' or 'mw index rebuild' first)",
              )
            } else {
              member_root + "/" + path
            }
        }
      }
      let allowed_root = if is_wiki {
        member_root + "/" + m.out
      } else {
        member_root
      }
      return mcp_read_file_slice(
        args,
        path,
        fs_path,
        Some(member_id),
        fs,
        allowed_root,
      )
    }
    None => ()
  }
  match mcp_path_rejection(path) {
    Some(reason) => return ToolErr("access denied: " + reason + ": " + path)
    None => ()
  }
  let wiki_prefix = config.out + "/"
  let is_wiki = path.has_prefix(wiki_prefix) &&
    (path.has_suffix(".md") || path.has_suffix(".json"))
  let fs_path = if is_wiki {
    path
  } else {
    match mcp_read_chunk_paths(fs, config) {
      Err(msg) => return ToolErr(msg)
      Ok(paths) =>
        if !mcp_contains(paths, path) {
          return ToolErr(
            "access denied: path is not an indexed source file or a generated wiki artifact under " +
            config.out +
            "/ (run 'mw generate' or 'mw index rebuild' first)",
          )
        } else {
          mcp_source_fs_path(config.source, path)
        }
    }
  }
  let allowed_root = if is_wiki {
    config.out
  } else if config.source.length() == 0 {
    "."
  } else {
    config.source
  }
  mcp_read_file_slice(args, path, fs_path, None, fs, allowed_root)
}

///|
fn[FS : FileSystem] mcp_tool_coverage(
  config : McpConfig,
  fs : FS,
  workspace : McpWorkspaceRuntime?,
) -> McpToolOutcome {
  match workspace {
    Some(ws) => {
      let exec = workspace_coverage_execute(fs, ws.root, ws.manifest)
      let summary = match exec.summary {
        Some(s) => s
        None => {
          let msg = match exec.error {
            Some(e) => e
            None => "workspace coverage aggregation failed"
          }
          return ToolErr(msg)
        }
      }
      if summary.included_members.length() == 0 {
        return ToolErr(
          "no workspace member coverage artifacts could be aggregated (missing: " +
          workspace_join_ids(summary.missing_members) +
          ")",
        )
      }
      return ToolOk(workspace_coverage_json(summary, exec.warnings))
    }
    None => ()
  }
  let source = config.out + "/coverage.json"
  let content = match fs.read_file(source) {
    Ok(c) => c
    Err(NotFound) =>
      return ToolErr(
        "coverage.json not found at " +
        source +
        "; run 'mw generate' or 'mw update' first",
      )
    Err(_) => return ToolErr("coverage.json is not readable at " + source)
  }
  let parsed = match parse_mcp_json(content) {
    Ok(v) => v
    Err(_) => return ToolErr("coverage.json is not valid JSON at " + source)
  }
  match parsed {
    JObject(fields) => {
      let pairs : Array[(String, String)] = [("source", json_string(source))]
      let keys : Array[String] = [
        "schema_version", "eligible", "analyzed", "skipped", "uncovered", "indexed",
        "documented", "graph_analyzed", "analyzed_ratio_bps", "indexed_ratio_bps",
        "documented_ratio_bps", "graph_analyzed_ratio_bps", "eligible_code", "eligible_supported_code",
        "graph_analyzed_code_ratio_bps", "scope_contracted", "legacy_layout_detected",
      ]
      for key in keys {
        match mcp_fields_get(fields, key) {
          Some(v) =>
            match v {
              JNumber(_) | JBool(_) | JString(_) | JNull =>
                pairs.push((key, mcp_json_encode(v)))
              _ => ()
            }
          None => ()
        }
      }
      ToolOk(json_object(pairs))
    }
    _ => ToolErr("coverage.json is not a JSON object at " + source)
  }
}

///|
pub fn run_mcp_defaulted(f : McpFlags, io : Stdio) -> Int32 {
  let raw_config = mcp_config_from_flags(f)
  let config = match mcp_validate_config(raw_config) {
    Ok(c) => c
    Err(msg) => {
      let c = ArgError(msg)
      report_outcome(c, io)
      return exit_code_of(c)
    }
  }
  let source = match source_of(Some(config.source), config.subdir) {
    Ok(s) => s
    Err(c) => {
      report_outcome(c, io)
      return exit_code_of(c)
    }
  }
  let git_access = match
    @session.make_git_access(source, @session.RemoteSettings::none()) {
    Ok(g) => g
    Err(e) => {
      io.err("error: " + e.message())
      return exit_code_of_session_error(e)
    }
  }
  let session = @session.Session::open(
    @session.SessionConfig::make("", "openai-compatible", "zh"),
    git_access,
    @session.make_offline_model(),
    @session.make_offline_embedding(),
  ).with_git_cli_snapshot_metadata(git_access)
  let outcome = run_mcp(
    config,
    real_file_system(),
    real_line_reader(),
    session,
    io,
  )
  close_session(session)
  exit_code_of(outcome)
}

///|
pub fn[G : @spi.GitAccess, M, E] run_mcp_fake(
  config : McpConfig,
  lines : Array[McpLine],
  fs : FakeFileSystem,
  session : @session.Session[G, M, E],
  io : Stdio,
) -> CliOutcome {
  let reader = fake_line_reader(lines)
  run_mcp(config, fs, reader, session, io)
}
