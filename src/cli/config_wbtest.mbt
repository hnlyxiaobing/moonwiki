///|
fn cw_lines_contain(lines : Array[String], needle : String) -> Bool {
  for line in lines {
    if line.contains(needle) {
      return true
    }
  }
  false
}

///|
fn cw_dump(lines : Array[String]) -> String {
  lines.join(" | ")
}

///|
fn cw_outcome_text(c : CliOutcome) -> String {
  match c {
    ArgError(msg) => "ArgError: " + msg
    SessionFailed(e) => "SessionFailed: " + e.message()
    Internal(msg) => "Internal: " + msg
    ScopeContracted => "ScopeContracted"
    BudgetPartial => "BudgetPartial"
    ValidationIssues => "ValidationIssues"
    Ok => "Ok"
  }
}

///|
fn cw_env_save(name : String) -> String? {
  @env.get_env_var(name)
}

///|
fn cw_env_restore(name : String, saved : String?) -> Unit {
  match saved {
    Some(value) => @env.set_env_var(name, value)
    None => @env.unset_env_var(name)
  }
}

///|
test "BUG-017: custom CA bundle merges with exported system roots instead of replacing them" {
  let (fs, files, _dirs) = fake_file_system()
  let system_pem = "-----BEGIN CERTIFICATE-----\nSYSTEMROOT\n-----END CERTIFICATE-----\n"
  let custom_pem = "-----BEGIN CERTIFICATE-----\nCORPROOT\n-----END CERTIFICATE-----\n"
  files.push(("/etc/ssl/certs/ca-certificates.crt", system_pem))
  files.push(("/certs/custom.pem", custom_pem))
  let (io, _out, err) = capturing_stdio()
  let merged = merge_ca_bundle_with_system(fs, "/certs/custom.pem", io)
  assert_true(
    merged != "/certs/custom.pem",
    msg="merged bundle must be a new temporary file: " + merged,
  )
  assert_true(
    merged.contains("moonwiki-ca-merged-") && merged.has_suffix(".pem"),
    msg="merged path carries a deterministic content hash: " + merged,
  )
  let content = match FileSystem::read_file(fs, merged) {
    Ok(text) => text
    Err(_) => abort("merged CA bundle was not written")
  }
  assert_true(content.contains("SYSTEMROOT"), msg="system root preserved")
  assert_true(content.contains("CORPROOT"), msg="custom root appended")
  assert_true(
    content.find("SYSTEMROOT") < content.find("CORPROOT"),
    msg="system roots come before the custom root",
  )
  assert_eq(err.length(), 0, msg="no warning on successful merge")
  files.push(("/certs/empty.pem", "   \n"))
  assert_eq(
    merge_ca_bundle_with_system(fs, "/certs/empty.pem", io),
    "/certs/empty.pem",
    msg="empty custom CA stays fail-closed with the original path",
  )
  assert_eq(
    merge_ca_bundle_with_system(fs, "/certs/missing.pem", io),
    "/certs/missing.pem",
    msg="missing custom CA stays fail-closed with the original path",
  )
  let (fs2, files2, _dirs2) = fake_file_system()
  files2.push(("/certs/other.pem", custom_pem))
  let (io2, _out2, err2) = capturing_stdio()
  let no_system = merge_ca_bundle_with_system(fs2, "/certs/other.pem", io2)
  assert_eq(no_system, "/certs/other.pem", msg="no system roots -> custom only")
  assert_eq(err2.length(), 0, msg="missing system roots is silent")
}

///|
test "BUG-016: lower-case proxy variables take precedence and ALL_PROXY/NO_PROXY fallbacks work" {
  let names = [
    "http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY",
    "no_proxy", "NO_PROXY",
  ]
  let saved : Array[String?] = []
  for name in names {
    saved.push(cw_env_save(name))
  }
  for name in names {
    @env.unset_env_var(name)
  }
  @env.set_env_var("http_proxy", "http://lower-http:1")
  assert_eq(
    env_proxy_for_url("http://api.example.com/v1"),
    "http://lower-http:1",
    msg="lowercase http_proxy is read",
  )
  @env.unset_env_var("http_proxy")
  @env.set_env_var("HTTP_PROXY", "http://upper-http:1")
  assert_eq(
    env_proxy_for_url("http://api.example.com/v1"),
    "http://upper-http:1",
    msg="uppercase HTTP_PROXY is read",
  )
  @env.unset_env_var("HTTP_PROXY")
  @env.set_env_var("all_proxy", "http://lower-all:2")
  assert_eq(
    env_proxy_for_url("http://api.example.com/v1"),
    "http://lower-all:2",
    msg="all_proxy fallback for http",
  )
  assert_eq(
    env_proxy_for_url("https://api.example.com/v1"),
    "http://lower-all:2",
    msg="all_proxy fallback for https",
  )
  @env.unset_env_var("all_proxy")
  @env.set_env_var("ALL_PROXY", "http://upper-all:2")
  assert_eq(
    env_proxy_for_url("http://api.example.com/v1"),
    "http://upper-all:2",
    msg="uppercase ALL_PROXY fallback",
  )
  @env.set_env_var("https_proxy", "http://lower-https:3")
  assert_eq(
    env_proxy_for_url("https://api.example.com/v1"),
    "http://lower-https:3",
    msg="https_proxy wins for https",
  )
  @env.set_env_var("no_proxy", "lower.example")
  assert_eq(
    env_no_proxy_hosts(),
    "lower.example",
    msg="lowercase no_proxy is read",
  )
  @env.unset_env_var("no_proxy")
  @env.set_env_var("NO_PROXY", "upper.example")
  assert_eq(
    env_no_proxy_hosts(),
    "upper.example",
    msg="uppercase NO_PROXY is read",
  )
  for i, name in names {
    cw_env_restore(name, saved[i])
  }
}

///|
test "RISK-03: plaintext model HTTP warning requires a credential and skips loopback/https" {
  let token_env = "MOONWIKI_PLAINTEXT_TEST_TOKEN"
  let saved = cw_env_save(token_env)
  @env.unset_env_var(token_env)
  let (io0, _out0, err0) = capturing_stdio()
  warn_plaintext_model_http("http://gateway.corp/v1", token_env, io0)
  assert_eq(err0.length(), 0, msg="no warning without a credential")
  @env.set_env_var(token_env, "test-token")
  let (io1, _out1, err1) = capturing_stdio()
  warn_plaintext_model_http("http://gateway.corp/v1", token_env, io1)
  assert_true(
    cw_lines_contain(err1, "warning: plaintext HTTP"),
    msg="warning emitted for non-loopback http + bearer: " + cw_dump(err1),
  )
  let (io2, _out2, err2) = capturing_stdio()
  warn_plaintext_model_http("http://127.0.0.1:8080/v1", token_env, io2)
  assert_eq(err2.length(), 0, msg="loopback http is exempt")
  let (io3, _out3, err3) = capturing_stdio()
  warn_plaintext_model_http("https://gateway.corp/v1", token_env, io3)
  assert_eq(err3.length(), 0, msg="https never warns")
  cw_env_restore(token_env, saved)
}

///|
test "BUG-016: model assembly reads HTTP_PROXY from the environment unless --no-proxy is passed" {
  let names = ["http_proxy", "HTTP_PROXY", "no_proxy", "NO_PROXY"]
  let saved : Array[String?] = []
  for name in names {
    saved.push(cw_env_save(name))
  }
  @env.unset_env_var("http_proxy")
  @env.unset_env_var("no_proxy")
  @env.unset_env_var("NO_PROXY")
  @env.set_env_var("HTTP_PROXY", "http://env-proxy.corp:3128")
  let base = [
    "mw", "generate", ".", "--provider", "openai-compatible", "--base-url", "http://gateway.example/v1",
    "--model", "model-x", "--allow-insecure-http",
  ]
  let flags = match parse_args(base) {
    Ok(Generate(f)) => f
    _ => abort("expected Generate flags")
  }
  match model_of_generate_flags(flags) {
    Ok(dispatcher) =>
      assert_true(
        dispatcher.describe().contains("proxy=on"),
        msg="env proxy applied: " + dispatcher.describe(),
      )
    Err(c) => abort("assembly failed: " + cw_outcome_text(c))
  }
  let no_proxy_args = base + ["--no-proxy"]
  let flags2 = match parse_args(no_proxy_args) {
    Ok(Generate(f)) => f
    _ => abort("expected Generate flags")
  }
  match model_of_generate_flags(flags2) {
    Ok(dispatcher) =>
      assert_true(
        dispatcher.describe().contains("proxy=off"),
        msg="--no-proxy ignores env proxy: " + dispatcher.describe(),
      )
    Err(c) => abort("assembly failed: " + cw_outcome_text(c))
  }
  for i, name in names {
    cw_env_restore(name, saved[i])
  }
}
