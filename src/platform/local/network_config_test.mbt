///|
fn config_or_fail(url : String) -> @local.NetworkConfig raise {
  match @local.NetworkConfig::new(url) {
    Ok(config) => config
    Err(error) => fail("unexpected error: " + error.message())
  }
}

///|
test "valid https base URL is accepted with deterministic defaults" {
  let config = config_or_fail("https://api.example.com/v1")
  inspect(config.base_url(), content="https://api.example.com/v1")
  debug_inspect(config.proxy(), content="None")
  debug_inspect(config.ca_bundle(), content="None")
  debug_inspect(config.api_key_env(), content="None")
  inspect(config.timeout_ms(), content="300000")
  inspect(config.connect_timeout_ms(), content="15000")
  assert_false(config.has_proxy_password())
}

///|
test "plain http base URL is accepted" {
  let config = config_or_fail("http://localhost:8080/v1")
  inspect(config.base_url(), content="http://localhost:8080/v1")
}

///|
test "base URL without scheme is rejected" {
  match @local.NetworkConfig::new("api.example.com/v1") {
    Ok(_) => fail("scheme is required")
    Err(error) =>
      assert_true(error is @local.InvalidBaseUrl(_), msg=error.message())
  }
}

///|
test "unsupported scheme is rejected" {
  match @local.NetworkConfig::new("ftp://api.example.com") {
    Ok(_) => fail("ftp is not supported")
    Err(error) =>
      assert_true(error is @local.InvalidBaseUrl(_), msg=error.message())
  }
}

///|
test "base URL with embedded credentials is rejected without echoing them" {
  match @local.NetworkConfig::new("https://user:s3cret@api.example.com") {
    Ok(_) => fail("credentials in URL must be rejected")
    Err(error) => {
      assert_true(error is @local.CredentialsInUrl, msg=error.message())
      assert_false(error.message().contains("s3cret"), msg=error.message())
    }
  }
}

///|
test "base URL without a host is rejected" {
  match @local.NetworkConfig::new("https:///v1") {
    Ok(_) => fail("host is required")
    Err(error) =>
      assert_true(error is @local.InvalidBaseUrl(_), msg=error.message())
  }
}

///|
test "base URL with a fragment is rejected" {
  match @local.NetworkConfig::new("https://api.example.com/v1#frag") {
    Ok(_) => fail("base URL must not carry a fragment")
    Err(error) =>
      assert_true(error is @local.InvalidBaseUrl(_), msg=error.message())
  }
}

///|
test "base URL with a query is rejected to keep describe log-safe" {
  match @local.NetworkConfig::new("https://api.example.com/v1?api_key=s3cret") {
    Ok(_) => fail("query strings may carry credentials and must be rejected")
    Err(e) => {
      assert_true(e is @local.InvalidBaseUrl(_), msg=e.message())
      assert_false(e.message().contains("s3cret"), msg=e.message())
    }
  }
}

///|
test "proxy URL is validated and stored" {
  let config = match
    config_or_fail("https://api.example.com").with_proxy(
      "http://proxy.corp:8080",
    ) {
    Ok(config) => config
    Err(error) => fail("unexpected error: " + error.message())
  }
  debug_inspect(config.proxy(), content="Some(\"http://proxy.corp:8080\")")
  match config.with_proxy("https://user:pass@proxy.corp:8080") {
    Ok(_) => fail("proxy credentials in URL must be rejected")
    Err(error) =>
      assert_true(error is @local.CredentialsInUrl, msg=error.message())
  }
}

///|
test "CA bundle paths are validated and stored" {
  let config = match
    config_or_fail("https://api.example.com").with_ca_bundle(
      "C:/certs/corp-ca.pem",
    ) {
    Ok(config) => config
    Err(error) => fail("unexpected error: " + error.message())
  }
  debug_inspect(config.ca_bundle(), content="Some(\"C:/certs/corp-ca.pem\")")
  match config.with_ca_bundle("") {
    Ok(_) => fail("empty CA path must be rejected")
    Err(error) =>
      assert_true(error is @local.InvalidCaBundle(_), msg=error.message())
  }
}

///|
test "timeout must be positive and bounded" {
  let config = config_or_fail("https://api.example.com")
  match config.with_timeout_ms(0) {
    Ok(_) => fail("zero timeout must be rejected")
    Err(error) =>
      assert_true(error is @local.InvalidTimeout(0), msg=error.message())
  }
  match config.with_timeout_ms(600001) {
    Ok(_) => fail("timeout above the cap must be rejected")
    Err(error) =>
      assert_true(error is @local.InvalidTimeout(600001), msg=error.message())
  }
  let updated = match config.with_timeout_ms(5000) {
    Ok(config) => config
    Err(error) => fail("unexpected error: " + error.message())
  }
  inspect(updated.timeout_ms(), content="5000")
}

///|
test "connect timeout is validated independently and defaults to 15 seconds" {
  let config = config_or_fail("https://api.example.com")
  inspect(config.connect_timeout_ms(), content="15000")
  match config.with_connect_timeout_ms(0) {
    Ok(_) => fail("zero connect timeout must be rejected")
    Err(error) =>
      assert_true(error is @local.InvalidConnectTimeout(0), msg=error.message())
  }
  match config.with_connect_timeout_ms(600001) {
    Ok(_) => fail("connect timeout above the cap must be rejected")
    Err(error) =>
      assert_true(
        error is @local.InvalidConnectTimeout(600001),
        msg=error.message(),
      )
  }
  let updated = match config.with_connect_timeout_ms(7500) {
    Ok(config) => config
    Err(error) => fail("unexpected error: " + error.message())
  }
  inspect(updated.connect_timeout_ms(), content="7500")
}

///|
test "API-key environment name is validated but the value is never read" {
  let config = config_or_fail("https://api.example.com")
  let updated = match config.with_api_key_env("MOONWIKI_API_KEY") {
    Ok(config) => config
    Err(error) => fail("unexpected error: " + error.message())
  }
  debug_inspect(updated.api_key_env(), content="Some(\"MOONWIKI_API_KEY\")")
  match config.with_api_key_env("1-BAD NAME") {
    Ok(_) => fail("invalid env name must be rejected")
    Err(error) =>
      assert_true(error is @local.InvalidApiKeyEnv(_), msg=error.message())
  }
}

///|
test "canonical endpoint normalizes scheme host default port and base path" {
  let upper = config_or_fail("HTTPS://Example.COM:443/v1///")
  inspect(upper.canonical_endpoint(), content="https://example.com/v1")
  let root = config_or_fail("http://Example.com:80/")
  inspect(root.canonical_endpoint(), content="http://example.com")
  let custom = config_or_fail("http://127.0.0.1:8080/api/")
  inspect(custom.canonical_endpoint(), content="http://127.0.0.1:8080/api")
  let ipv6 = config_or_fail("http://[::1]:11434/api/v1/")
  inspect(ipv6.canonical_endpoint(), content="http://[::1]:11434/api/v1")
  let default_https_port = config_or_fail("https://api.example.com:443")
  inspect(
    default_https_port.canonical_endpoint(),
    content="https://api.example.com",
  )
  let non_default = config_or_fail("https://api.example.com:8443/v1")
  inspect(
    non_default.canonical_endpoint(),
    content="https://api.example.com:8443/v1",
  )
}

///|
test "describe redacts the proxy password and never echoes secrets" {
  let base = config_or_fail("https://api.example.com")
  let proxied = match base.with_proxy("http://proxy.corp:8080") {
    Ok(config) => config
    Err(error) => fail("unexpected error: " + error.message())
  }
  let config = proxied.with_proxy_password("s3cret-proxy-password")
  let description = config.describe()
  assert_true(description.contains("proxy=on"), msg=description)
  assert_true(description.contains("proxy_auth=memory"), msg=description)
  assert_false(description.contains("s3cret-proxy-password"), msg=description)
  debug_inspect(
    config.proxy_password(),
    content="Some(\"s3cret-proxy-password\")",
  )
}

///|
test "no_proxy validates input and proxy_for_url matches host rules" {
  let config = config_or_fail("https://api.example.com/v1")
  match config.with_no_proxy("") {
    Ok(_) => fail("empty no_proxy must be rejected")
    Err(e) => assert_true(e is @local.InvalidNoProxy(_), msg=e.message())
  }
  match config.with_no_proxy("a\u{0}b") {
    Ok(_) => fail("NUL no_proxy must be rejected")
    Err(e) => assert_true(e is @local.InvalidNoProxy(_), msg=e.message())
  }
  match config.with_no_proxy("a\nb") {
    Ok(_) => fail("control no_proxy must be rejected")
    Err(e) => assert_true(e is @local.InvalidNoProxy(_), msg=e.message())
  }
  let long = StringBuilder()
  let mut i = 0
  while i < 2049 {
    long.write_char('a')
    i = i + 1
  }
  match config.with_no_proxy(long.to_string()) {
    Ok(_) => fail("over-long no_proxy must be rejected")
    Err(e) => assert_true(e is @local.InvalidNoProxy(_), msg=e.message())
  }
  let proxied = match config.with_proxy("http://proxy.corp:3128") {
    Ok(c) => c
    Err(e) => fail("proxy fixture: " + e.message())
  }
  assert_eq(
    proxied.proxy_for_url("https://api.example.com/v1"),
    Some("http://proxy.corp:3128"),
  )
  assert_eq(proxied.proxy_for_url("http://127.0.0.1:8080/v1"), None)
  assert_eq(proxied.proxy_for_url("http://localhost/v1"), None)
  assert_eq(proxied.proxy_for_url("http://[::1]:8080/v1"), None)
  let bypassed = match
    proxied.with_no_proxy(
      "example.org, .corp.example, intranet:8080, [2001:db8::1]",
    ) {
    Ok(c) => c
    Err(e) => fail("no_proxy fixture: " + e.message())
  }
  assert_eq(bypassed.proxy_for_url("https://example.org/x"), None)
  assert_eq(bypassed.proxy_for_url("https://api.corp.example/x"), None)
  assert_eq(
    bypassed.proxy_for_url("https://corp.example.evil/x"),
    Some("http://proxy.corp:3128"),
  )
  assert_eq(bypassed.proxy_for_url("http://intranet:8080/x"), None)
  assert_eq(bypassed.proxy_for_url("https://[2001:db8::1]:443/x"), None)
  assert_eq(
    bypassed.proxy_for_url("https://api.example.com/v1"),
    Some("http://proxy.corp:3128"),
  )
  let wildcard = match proxied.with_no_proxy("*") {
    Ok(c) => c
    Err(e) => fail("wildcard fixture: " + e.message())
  }
  assert_eq(wildcard.proxy_for_url("https://api.example.com/v1"), None)
}
