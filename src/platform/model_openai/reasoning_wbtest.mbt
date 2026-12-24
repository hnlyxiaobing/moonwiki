// Whitebox L0 tests for OpenAI-compatible reasoning parameter builders and
// the non-SPI reasoning_tokens diagnostic callback (ADR-043). All transports
// are in-memory fakes; no socket or environment access happens here.

///|
fn body_with_reasoning(completion : Int32, details : String?) -> String {
  let base = "{\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\"{\\\"ok\\\":true}\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":11,\"completion_tokens\":" +
    completion.to_string()
  let tail = ",\"total_tokens\":" + (11 + completion).to_string()
  match details {
    Some(d) => base + ",\"completion_tokens_details\":" + d + tail + "}}"
    None => base + tail + "}}"
  }
}

///|
test "reasoning: default config omits reasoning wire keys and thinking" {
  let seen : Array[@local.HttpRequest] = []
  let fired : Array[Int32] = []
  let config = test_config(test_base_url()).with_on_reasoning_tokens(fn(rt) {
    fired.push(rt)
  })
  let provider = provider_with_response(
    config,
    seen,
    json_response(200, body_with_reasoning(10, None)),
  )
  let result = provider.complete(
    test_request(max_output_tokens=4096),
    @spi.FakeCancellationToken::make(),
  )
  assert_true(result is Ok(_), msg="default complete should succeed")
  let body = sent_body(sent_request(seen))
  assert_true(
    !has_field(body, "reasoning_effort"),
    msg="no reasoning_effort key",
  )
  assert_true(
    !has_field(body, "max_completion_tokens"),
    msg="no max_completion_tokens key",
  )
  assert_true(!has_field(body, "thinking"), msg="no thinking key by default")
  assert_true(has_field(body, "max_tokens"), msg="legacy max_tokens preserved")
  assert_true(fired.length() == 0, msg="no reasoning details means no callback")
}

///|
test "reasoning: explicit config emits effort and max_completion_tokens instead of max_tokens" {
  let seen : Array[@local.HttpRequest] = []
  let config = test_config(test_base_url())
    .with_reasoning_effort("low")
    .with_max_completion_tokens(8192)
  let provider = provider_with_response(
    config,
    seen,
    json_response(
      200,
      body_with_reasoning(100, Some("{\"reasoning_tokens\":40}")),
    ),
  )
  let result = provider.complete(
    test_request(max_output_tokens=4096),
    @spi.FakeCancellationToken::make(),
  )
  assert_true(result is Ok(_), msg="complete should succeed")
  let body = sent_body(sent_request(seen))
  match json_field(body, "reasoning_effort") {
    Some(@json.Json::String(e)) =>
      assert_true(e == "low", msg="low effort sent")
    _ => assert_true(false, msg="reasoning_effort string missing")
  }
  match json_number_field(body, "max_completion_tokens") {
    Some(n) => assert_true(n == 8192.0, msg="max_completion_tokens sent")
    None => assert_true(false, msg="max_completion_tokens missing")
  }
  assert_true(
    !has_field(body, "max_tokens"),
    msg="max_tokens omitted with max_completion_tokens",
  )
  assert_true(
    !has_field(body, "thinking"),
    msg="thinking omitted unless explicitly configured",
  )
}

///|
test "reasoning: thinking_type emits explicit type only when configured" {
  let seen : Array[@local.HttpRequest] = []
  let config = test_config(test_base_url()).with_thinking_type("enabled")
  let provider = provider_with_response(
    config,
    seen,
    json_response(200, body_with_reasoning(10, None)),
  )
  let _ = provider.complete(test_request(), @spi.FakeCancellationToken::make())
  let body = sent_body(sent_request(seen))
  match json_field(body, "thinking") {
    Some(t) =>
      match json_string_field_local(t, "type") {
        Some(ty) =>
          assert_true(ty == "enabled", msg="explicit thinking type sent")
        None => assert_true(false, msg="thinking.type missing")
      }
    None => assert_true(false, msg="thinking object missing")
  }
}

///|
fn json_string_field_local(value : @json.Json, key : String) -> String? {
  match json_field(value, key) {
    Some(@json.Json::String(s)) => Some(s)
    _ => None
  }
}

///|
test "reasoning: closed-set validation for builders and is_valid_reasoning_effort" {
  for valid in ["none", "minimal", "low", "medium", "high"] {
    assert_true(is_valid_reasoning_effort(valid), msg="valid: " + valid)
  }
  for invalid in ["", "LOW", "low ", "disabled", "ultra"] {
    assert_true(!is_valid_reasoning_effort(invalid), msg="invalid: " + invalid)
    let r = OpenAiProvider::new(
      test_config(test_base_url()).with_reasoning_effort(invalid),
    )
    match r {
      Ok(_) => assert_true(false, msg="provider must reject effort: " + invalid)
      Err(@spi.InvalidArgument(_)) => ()
      Err(e) =>
        assert_true(false, msg="expected InvalidArgument, got " + e.message())
    }
  }
  match
    OpenAiProvider::new(
      test_config(test_base_url()).with_max_completion_tokens(0),
    ) {
    Ok(_) => assert_true(false, msg="zero max_completion_tokens rejected")
    Err(@spi.InvalidArgument(_)) => ()
    Err(e) => assert_true(false, msg="expected InvalidArgument: " + e.message())
  }
  match
    OpenAiProvider::new(test_config(test_base_url()).with_thinking_type("")) {
    Ok(_) => assert_true(false, msg="empty thinking_type rejected")
    Err(@spi.InvalidArgument(_)) => ()
    Err(e) => assert_true(false, msg="expected InvalidArgument: " + e.message())
  }
}

///|
test "reasoning: reasoning_tokens subset extracted and callback fires once without changing usage" {
  let seen : Array[@local.HttpRequest] = []
  let fired : Array[Int32] = []
  let config = test_config(test_base_url()).with_on_reasoning_tokens(fn(rt) {
    fired.push(rt)
  })
  let provider = provider_with_response(
    config,
    seen,
    json_response(
      200,
      body_with_reasoning(400, Some("{\"reasoning_tokens\":320}")),
    ),
  )
  let result = provider.complete(
    test_request(max_output_tokens=400),
    @spi.FakeCancellationToken::make(),
  )
  match result {
    Ok(resp) => {
      assert_true(resp.usage().input_tokens() == 11, msg="input unchanged")
      assert_true(
        resp.usage().output_tokens() == 400,
        msg="output unchanged (reasoning is subset)",
      )
      assert_true(
        resp.usage().total_tokens() == 411,
        msg="total unchanged (reasoning not added)",
      )
      assert_true(!resp.usage_estimated(), msg="usage stays exact")
    }
    Err(e) => assert_true(false, msg="expected Ok, got " + e.message())
  }
  assert_true(fired.length() == 1, msg="callback fired exactly once")
  assert_true(fired[0] == 320, msg="callback carries exact reasoning_tokens")
}

///|
test "reasoning: malformed or absent reasoning_tokens never fails response nor fires callback" {
  let bodies : Array[String] = [
    body_with_reasoning(100, None),
    body_with_reasoning(100, Some("{}")),
    body_with_reasoning(100, Some("{\"reasoning_tokens\":-1}")),
    body_with_reasoning(100, Some("{\"reasoning_tokens\":1.5}")),
    body_with_reasoning(100, Some("{\"reasoning_tokens\":\"12\"}")),
    body_with_reasoning(100, Some("{\"reasoning_tokens\":101}")),
    body_with_reasoning(100, Some("null")),
    "{\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}",
  ]
  for body in bodies {
    let seen : Array[@local.HttpRequest] = []
    let fired : Array[Int32] = []
    let config = test_config(test_base_url()).with_on_reasoning_tokens(fn(rt) {
      fired.push(rt)
    })
    let provider = provider_with_response(
      config,
      seen,
      json_response(200, body),
    )
    let result = provider.complete(
      test_request(),
      @spi.FakeCancellationToken::make(),
    )
    assert_true(
      result is Ok(_),
      msg="response must succeed even without clean reasoning_tokens",
    )
    assert_true(
      fired.length() == 0,
      msg="no callback for absent/invalid reasoning_tokens",
    )
  }
}

///|
test "reasoning: callback never fires on http error, transport error, protocol error or cancel" {
  let bad_detail_body = "{\"error\":\"bad\",\"usage\":{\"prompt_tokens\":1,\"completion_tokens\":5,\"completion_tokens_details\":{\"reasoning_tokens\":5}}}"
  let http_seen : Array[@local.HttpRequest] = []
  let fired1 : Array[Int32] = []
  let p1 = provider_with_response(
    test_config(test_base_url()).with_on_reasoning_tokens(fn(rt) {
      fired1.push(rt)
    }),
    http_seen,
    json_response(500, bad_detail_body),
  )
  let r1 = p1.complete(test_request(), @spi.FakeCancellationToken::make())
  assert_true(r1 is Err(_), msg="http 500 is Err")
  assert_true(fired1.length() == 0, msg="no callback on http 500")

  let proto_seen : Array[@local.HttpRequest] = []
  let fired2 : Array[Int32] = []
  let p2 = provider_with_response(
    test_config(test_base_url()).with_on_reasoning_tokens(fn(rt) {
      fired2.push(rt)
    }),
    proto_seen,
    json_response(200, "{\"choices\":[]}"),
  )
  let r2 = p2.complete(test_request(), @spi.FakeCancellationToken::make())
  assert_true(r2 is Err(_), msg="empty choices is Err")
  assert_true(fired2.length() == 0, msg="no callback on protocol error")

  let err_seen : Array[@local.HttpRequest] = []
  let fired3 : Array[Int32] = []
  let p3 = provider_with_error(
    test_config(test_base_url()).with_on_reasoning_tokens(fn(rt) {
      fired3.push(rt)
    }),
    err_seen,
    @local.HttpError::Timeout(1000),
  )
  let r3 = p3.complete(test_request(), @spi.FakeCancellationToken::make())
  assert_true(r3 is Err(_), msg="transport error is Err")
  assert_true(fired3.length() == 0, msg="no callback on transport error")

  let cancel_seen : Array[@local.HttpRequest] = []
  let fired4 : Array[Int32] = []
  let p4 = provider_with_response(
    test_config(test_base_url()).with_on_reasoning_tokens(fn(rt) {
      fired4.push(rt)
    }),
    cancel_seen,
    json_response(
      200,
      body_with_reasoning(10, Some("{\"reasoning_tokens\":3}")),
    ),
  )
  let token = @spi.FakeCancellationToken::make()
  token.cancel()
  let r4 = p4.complete(test_request(), token)
  assert_true(
    r4 is Err(@spi.Cancelled),
    msg="cancelled token returns Cancelled",
  )
  assert_true(fired4.length() == 0, msg="no callback on cancellation")
  assert_true(cancel_seen.length() == 0, msg="cancelled before transport")
}
