// Whitebox L0 loopback fixtures for the synchronous HTTP client.
//
// Why whitebox: the bundled async runtime owns exactly one event loop per
// process, so a live loopback responder and the synchronous bridge cannot run
// concurrently. The only in-process way to exercise a real HTTP exchange is to
// run a loopback server and the client's private async core inside ONE event
// loop. These fixtures therefore call the private `send_http_async` (the same
// single code path `send_http` wraps) from a plain `test` block whose body is
// wrapped in one `@async.run_async_main`.
//
// Rules honoured here: only `127.0.0.1` loopback, ephemeral port 0 plus
// `local_addr()`, no external network/DNS, no runtime-internal APIs, and the
// synchronous `send_http` is never called from an async context.

///|
fn run_fixture(f : async () -> Unit) -> Unit {
  @async.run_async_main(f)
}

///|
fn loopback_url(port : UInt16) -> String {
  "http://127.0.0.1:\{port}"
}

///|
fn loopback_config(port : UInt16) -> NetworkConfig? {
  match NetworkConfig::new(loopback_url(port)) {
    Ok(config) => Some(config)
    Err(_) => None
  }
}

///|
fn loopback_request(url : String) -> HttpRequest? {
  match HttpRequest::make(Get, url) {
    Ok(request) => Some(request)
    Err(_) => None
  }
}

///|
fn loopback_post(url : String, body : String) -> HttpRequest? {
  match HttpRequest::make(Post, url, body~) {
    Ok(request) => Some(request)
    Err(_) => None
  }
}

///|
async fn with_loopback_server(
  handler : async (@http.RequestHeader, @http.ServerConnection) -> Unit,
  body : async (UInt16) -> Unit,
) -> Unit {
  @async.with_task_group(async fn(group) {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.local_addr().port
    group.spawn_bg(no_wait=true, async fn() { server.run_forever(handler) })
    body(port)
  })
}

// ---------------------------------------------------------------------------
// 200 + body + request/response header plumbing
// ---------------------------------------------------------------------------

///|
test "loopback GET returns status, headers and body" {
  let status : Ref[Int32] = Ref(-1)
  let body : Ref[String] = Ref("")
  let answer : Ref[String] = Ref("")
  let success : Ref[Bool] = Ref(false)
  let seen_path : Ref[String] = Ref("")
  let seen_header : Ref[String] = Ref("")
  run_fixture(async fn() {
    with_loopback_server(
      async fn(request, conn) {
        seen_path.val = request.path
        seen_header.val = request.headers.get("x-test").unwrap_or("missing")
        conn.send_response(200, "OK", extra_headers={ "x-answer": "42" })
        conn.write(b"hello world")
        conn.end_response()
      },
      async fn(port) {
        let config = match loopback_config(port) {
          Some(config) => config
          None => return
        }
        let url = loopback_url(port) + "/v1/chat?x=1"
        let request = match
          HttpRequest::make(Get, url, headers=[("x-test", "1")]) {
          Ok(request) => request
          Err(error) => {
            body.val = error.message()
            return
          }
        }
        match send_http_async(config, request, None) {
          Ok(response) => {
            status.val = response.status()
            body.val = response.body()
            answer.val = response.header("x-answer").unwrap_or("")
            success.val = response.is_success()
          }
          Err(error) => body.val = error.message()
        }
      },
    )
  })
  inspect(status.val, content="200")
  inspect(body.val, content="hello world")
  inspect(answer.val, content="42")
  inspect(success.val, content="true")
  inspect(seen_path.val, content="/v1/chat?x=1")
  inspect(seen_header.val, content="1")
}

///|
test "loopback POST body reaches the server" {
  let status : Ref[Int32] = Ref(-1)
  let body : Ref[String] = Ref("")
  let seen_body : Ref[String] = Ref("")
  let seen_method : Ref[String] = Ref("")
  run_fixture(async fn() {
    with_loopback_server(
      async fn(request, conn) {
        seen_method.val = request.meth.to_string()
        try {
          seen_body.val = @utf8.decode_lossy(conn.read_exactly(4))
        } catch {
          _ => seen_body.val = "<read-error>"
        }
        conn.send_response(200, "OK")
        conn.write(b"pong")
        conn.end_response()
      },
      async fn(port) {
        let config = match loopback_config(port) {
          Some(config) => config
          None => return
        }
        let request = match
          loopback_post(loopback_url(port) + "/v1/chat", "ping") {
          Some(request) => request
          None => return
        }
        match send_http_async(config, request, None) {
          Ok(response) => {
            status.val = response.status()
            body.val = response.body()
          }
          Err(error) => body.val = error.message()
        }
      },
    )
  })
  inspect(status.val, content="200")
  inspect(body.val, content="pong")
  inspect(seen_body.val, content="ping")
  inspect(seen_method.val, content="POST")
}

// ---------------------------------------------------------------------------
// 429 / 503 -> retry classification with Retry-After
// ---------------------------------------------------------------------------

///|
test "loopback 429 is classified as a rate limit and honours Retry-After" {
  let status : Ref[Int32] = Ref(-1)
  let retry_after : Ref[Int32] = Ref(-1)
  let encoded : Ref[String] = Ref("")
  run_fixture(async fn() {
    with_loopback_server(
      async fn(_request, conn) {
        conn.send_response(429, "Too Many Requests", extra_headers={
          "Retry-After": "2",
        })
        conn.write(b"slow down")
        conn.end_response()
      },
      async fn(port) {
        let config = match loopback_config(port) {
          Some(config) => config
          None => return
        }
        let request = match loopback_request(loopback_url(port) + "/v1/chat") {
          Some(request) => request
          None => return
        }
        match send_http_async(config, request, None) {
          Ok(response) => {
            status.val = response.status()
            retry_after.val = response.retry_after_ms()
            encoded.val = encode_provider_failure(
              classify_status(response.status()),
              response.status(),
              response.retry_after_ms(),
              "rate limited",
            )
          }
          Err(_) => ()
        }
      },
    )
  })
  inspect(status.val, content="429")
  inspect(retry_after.val, content="2000")
  inspect(encoded.val, content="retryable_rate_limit|429|2000|rate limited")
}

///|
test "loopback 503 is classified as a retryable server failure" {
  let status : Ref[Int32] = Ref(-1)
  let class_token : Ref[String] = Ref("")
  let retry_after : Ref[Int32] = Ref(-1)
  run_fixture(async fn() {
    with_loopback_server(
      async fn(_request, conn) {
        conn.send_response(503, "Service Unavailable")
        conn.end_response()
      },
      async fn(port) {
        let config = match loopback_config(port) {
          Some(config) => config
          None => return
        }
        let request = match loopback_request(loopback_url(port) + "/v1/chat") {
          Some(request) => request
          None => return
        }
        match send_http_async(config, request, None) {
          Ok(response) => {
            status.val = response.status()
            class_token.val = classify_status(response.status()).token()
            retry_after.val = response.retry_after_ms()
          }
          Err(_) => ()
        }
      },
    )
  })
  inspect(status.val, content="503")
  inspect(class_token.val, content="retryable_server")
  inspect(retry_after.val, content="0")
}

// ---------------------------------------------------------------------------
// Timeout and mid-flight cancellation
// ---------------------------------------------------------------------------

///|
test "loopback without a response times out as a retryable timeout" {
  let kind : Ref[String] = Ref("none")
  let retry_class : Ref[String] = Ref("")
  let timeout_ms : Ref[Int32] = Ref(-1)
  run_fixture(async fn() {
    with_loopback_server(
      async fn(_request, _conn) {
        // Never respond: force the client-side timeout.
        @async.sleep(5000)
      },
      async fn(port) {
        let base = match loopback_config(port) {
          Some(config) => config
          None => return
        }
        let config = match base.with_timeout_ms(200) {
          Ok(config) => config
          Err(_) => return
        }
        let request = match loopback_request(loopback_url(port) + "/v1/chat") {
          Some(request) => request
          None => return
        }
        match send_http_async(config, request, None) {
          Ok(response) => kind.val = "unexpected success " + response.describe()
          Err(Timeout(ms)) => {
            kind.val = "timeout"
            timeout_ms.val = ms
            retry_class.val = Timeout(ms).retry_class().token()
          }
          Err(error) => kind.val = "unexpected: " + error.message()
        }
      },
    )
  })
  inspect(kind.val, content="timeout")
  inspect(timeout_ms.val, content="200")
  inspect(retry_class.val, content="retryable_timeout")
}

///|
test "connect timeout does not bound a response that arrives within the response timeout" {
  let kind : Ref[String] = Ref("none")
  run_fixture(async fn() {
    with_loopback_server(
      async fn(_request, _conn) {
        @async.sleep(250)
        // The server never gets to answer in this split-deadline probe.
      },
      async fn(port) {
        let base = match loopback_config(port) {
          Some(config) => config
          None => return
        }
        let config = match base.with_timeout_ms(1000) {
          Ok(config) => config
          Err(_) => return
        }
        let config = match config.with_connect_timeout_ms(50) {
          Ok(config) => config
          Err(_) => return
        }
        let request = match loopback_request(loopback_url(port) + "/v1/chat") {
          Some(request) => request
          None => return
        }
        match send_http_async(config, request, None) {
          Ok(_) => kind.val = "unexpected success"
          Err(Timeout(ms)) => kind.val = "response-timeout:" + ms.to_string()
          Err(ConnectTimeout(ms)) =>
            kind.val = "connect-timeout:" + ms.to_string()
          Err(error) => kind.val = "unexpected: " + error.message()
        }
      },
    )
  })
  // The quick connect succeeds; the long server delay hits the response
  // timeout, not the shorter connect deadline.
  inspect(kind.val, content="response-timeout:1000")
}

///|
test "loopback request is cancelled when the token flips mid-flight" {
  let kind : Ref[String] = Ref("none")
  run_fixture(async fn() {
    with_loopback_server(async fn(_request, _conn) { @async.sleep(5000) }, async fn(
      port,
    ) {
      let config = match loopback_config(port) {
        Some(config) => config
        None => return
      }
      let request = match loopback_request(loopback_url(port) + "/v1/chat") {
        Some(request) => request
        None => return
      }
      let cancelled : Ref[Bool] = Ref(false)
      @async.with_task_group(async fn(inner) {
        inner.spawn_bg(no_wait=true, async fn() {
          @async.sleep(150)
          cancelled.val = true
        })
        match send_http_async(config, request, Some(fn() { cancelled.val })) {
          Ok(response) => kind.val = "unexpected success " + response.describe()
          Err(Cancelled) => kind.val = "cancelled"
          Err(error) => kind.val = "unexpected: " + error.message()
        }
      })
    })
  })
  inspect(kind.val, content="cancelled")
}

// ---------------------------------------------------------------------------
// Transport failure and TLS trust-root plumbing
// ---------------------------------------------------------------------------

///|
test "loopback closed port is a transport failure" {
  let kind : Ref[String] = Ref("none")
  run_fixture(async fn() {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.local_addr().port
    server.close()
    let config = match loopback_config(port) {
      Some(config) => config
      None => return
    }
    let request = match loopback_request(loopback_url(port) + "/v1/chat") {
      Some(request) => request
      None => return
    }
    match send_http_async(config, request, None) {
      Ok(_) => kind.val = "unexpected success"
      Err(error) =>
        match error {
          Transport(_) => kind.val = "transport"
          _ => kind.val = "unexpected: " + error.message()
        }
    }
  })
  inspect(kind.val, content="transport")
}

///|
test "loopback closed port over HTTPS is a transport failure" {
  let kind : Ref[String] = Ref("none")
  run_fixture(async fn() {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.local_addr().port
    server.close()
    let config = match NetworkConfig::new("https://127.0.0.1:\{port}") {
      Ok(config) => config
      Err(_) => return
    }
    let request = match
      HttpRequest::make(Get, "https://127.0.0.1:\{port}/v1/chat") {
      Ok(request) => request
      Err(_) => return
    }
    match send_http_async(config, request, None) {
      Ok(_) => kind.val = "unexpected success"
      Err(error) =>
        match error {
          // The TCP connection is refused before the TLS handshake begins.
          Transport(_) => kind.val = "transport"
          _ => kind.val = "unexpected: " + error.message()
        }
    }
  })
  inspect(kind.val, content="transport")
}

///|
test "a custom CA bundle is wired into TLS trust and never disables verification" {
  let kind : Ref[String] = Ref("none")
  run_fixture(async fn() {
    let dir = @fs.tmpdir(prefix="moonwiki-http-ca-") catch { _ => return }
    defer @fs.remove(dir, recursive=true, allow_missing=true)
    let pem_path = dir + "/ca.pem"
    @fs.write_text(pem_path, "not a pem certificate") catch {
      _ => return
    }
    with_loopback_server(async fn(_request, _conn) { @async.sleep(5000) }, async fn(
      port,
    ) {
      let base = match NetworkConfig::new("https://127.0.0.1:\{port}") {
        Ok(config) => config
        Err(_) => return
      }
      let config = match base.with_ca_bundle(pem_path) {
        Ok(config) => config
        Err(_) => return
      }
      let request = match
        HttpRequest::make(Get, "https://127.0.0.1:\{port}/v1/chat") {
        Ok(request) => request
        Err(_) => return
      }
      match send_http_async(config, request, None) {
        Ok(_) => kind.val = "unexpected success"
        Err(error) =>
          match error {
            // The unreadable custom trust root fails the TLS stage. What
            // matters is that it fails closed instead of silently falling
            // back to `NoVerification`.
            Tls(_) => kind.val = "tls"
            _ => kind.val = "unexpected: " + error.message()
          }
      }
    })
  })
  inspect(kind.val, content="tls")
}
