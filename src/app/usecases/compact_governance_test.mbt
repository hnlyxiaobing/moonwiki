// L1 offline regression tests for ADR-050 compact same-budget blind retry
// governance and monotonic per-page `attempt` numbering across adaptive rounds.
// All models are scripted fakes; no network or clock access.

///|
priv enum CgAction {
  CgLengthUnknown
  CgLengthReasoning
  CgLengthBody
  CgRateLimit
  CgStopClean
}

///|
priv struct CgModel {
  caps : @spi.ModelCapabilities
  tracker : @usecases.ReasoningTracker?
  actions : Array[CgAction]
  requests : Array[@spi.ModelRequest]
  calls : Array[Int32]
}

///|
fn CgModel::make(
  caps : @spi.ModelCapabilities,
  tracker : @usecases.ReasoningTracker?,
  actions : Array[CgAction],
) -> CgModel {
  CgModel::{ caps, tracker, actions, requests: [], calls: [0], }
}

///|
impl @spi.ModelProvider for CgModel with fn capabilities(self : CgModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CgModel with fn[T : @spi.CancellationToken] complete(
  self : CgModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let idx = self.calls[0]
  self.calls[0] = idx + 1
  self.requests.push(request)
  let action = if idx < self.actions.length() {
    self.actions[idx]
  } else {
    CgStopClean
  }
  let budget = match request.max_output_tokens() {
    Some(value) => value
    None => 8_192
  }
  match action {
    CgRateLimit => provider_fail("retryable_rate_limit", 429, 0, "rate limited")
    CgLengthUnknown => {
      let usage = match @spi.Usage::make(100, budget, 100 + budget) {
        Ok(value) => value
        Err(e) => return Err(e)
      }
      Ok(
        @spi.ModelResponse::make(
          "{\"schema_version\":1,\"page_id\":\"overview\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"half",
          @spi.FinishReason::Length,
          usage,
          false,
        ),
      )
    }
    CgLengthReasoning => {
      if self.tracker is Some(t) {
        t.note_callback(budget * 3 / 4)
      }
      let usage = match @spi.Usage::make(100, budget, 100 + budget) {
        Ok(value) => value
        Err(e) => return Err(e)
      }
      Ok(
        @spi.ModelResponse::make(
          "{\"schema_version\":1,\"page_id\":\"overview\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"half",
          @spi.FinishReason::Length,
          usage,
          false,
        ),
      )
    }
    CgLengthBody => {
      if self.tracker is Some(t) {
        t.note_callback(100)
      }
      let usage = match @spi.Usage::make(100, budget, 100 + budget) {
        Ok(value) => value
        Err(e) => return Err(e)
      }
      Ok(
        @spi.ModelResponse::make(
          "{\"schema_version\":1,\"page_id\":\"overview\",\"blocks\":[{\"type\":\"paragraph\",\"text\":\"half",
          @spi.FinishReason::Length,
          usage,
          false,
        ),
      )
    }
    CgStopClean => {
      let user = if request.messages().length() >= 2 {
        request.messages()[1].content()
      } else {
        ""
      }
      let usage = match @spi.Usage::make(100, 1000, 1100) {
        Ok(value) => value
        Err(e) => return Err(e)
      }
      Ok(
        @spi.ModelResponse::make(
          protocol_json_page(user),
          @spi.FinishReason::Stop,
          usage,
          false,
        ),
      )
    }
  }
}

///|
fn cg_attempt_values(
  events : ArrayView[@spi.RunEvent],
  kind : String,
  page_id : String,
) -> Array[Int32] {
  let out : Array[Int32] = []
  let marker = "page=" + page_id + " attempt="
  for event in events {
    if event.kind() != kind {
      continue
    }
    match event.payload() {
      @spi.RunEventPayload::Text(text) =>
        match text.find(marker) {
          Some(pos) => {
            let view = text[pos + marker.length():]
            let mut value = 0
            for ch in view {
              if ch >= '0' && ch <= '9' {
                value = value * 10 + (ch.to_int() - 48)
              } else {
                break
              }
            }
            out.push(value)
          }
          None => ()
        }
      _ => ()
    }
  }
  out
}

///|
test "ADR-050 full budget with unknown reasoning and no headroom skips blind same-budget compact retry" {
  let model = CgModel::make(caps_with_output_tokens(32_768), None, [
    CgLengthUnknown,
    CgStopClean,
  ])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    progress,
  )
  let report = must(
    @usecases.generate(
      services,
      with_output_tokens(base_options(), 16_384),
      @spi.FakeCancellationToken::make(),
    ),
    "generate with blind same-budget guard",
  )
  assert_true(report.pages.length() >= 1, msg="fixture plans pages")
  assert_true(
    !report.pages[0].success &&
    report.pages[0].markdown.contains("output withheld: truncated-output"),
    msg="blind same-budget compact retry must not publish a short page: " +
      report.pages[0].page_id,
  )
  assert_eq(
    model.requests.length(),
    report.pages.length(),
    msg="first page must not burn a second same-budget attempt: requests=" +
      model.requests.length().to_string() +
      " pages=" +
      report.pages.length().to_string(),
  )
  assert_true(
    rt_warnings_contain(
      report.warnings,
      "skipping blind same-budget compact retry",
    ),
    msg="warning explains skipped blind compact retry: " +
      report.warnings.join(" | "),
  )
  let attempts = cg_attempt_values(
    progress.events(),
    "model.attempt",
    report.pages[0].page_id,
  )
  assert_eq(attempts, [1])
}

///|
test "ADR-050 adaptive reasoning rounds emit monotonic attempt numbers and keep full contract" {
  let tracker = @usecases.ReasoningTracker::make()
  let model = CgModel::make(caps_with_output_tokens(32_768), Some(tracker), [
    CgLengthReasoning,
    CgStopClean,
  ])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    progress,
  ).with_reasoning_tracker(tracker)
  let report = must(
    @usecases.generate(
      services,
      with_output_tokens(base_options(), 8_192),
      @spi.FakeCancellationToken::make(),
    ),
    "generate reasoning retry",
  )
  assert_true(report.pages[0].success, msg="first page recovers on round 2")
  let pid = report.pages[0].page_id
  let events = progress.events()
  assert_eq(cg_attempt_values(events, "model.attempt", pid), [1, 2])
  assert_eq(cg_attempt_values(events, "model.attempt.start", pid), [1, 2])
  assert_eq(
    cg_attempt_values(events, "model.retry", pid).filter(fn(n) { n > 0 }),
    [1],
  )
  let user1 = model.requests[1].messages()[1].content()
  assert_true(
    user1.contains(
      "Keep internal reasoning well under half of the output token budget",
    ),
    msg="round 2 carries reasoning-budget guidance",
  )
  assert_true(
    !user1.contains("shorten prose") && !user1.contains("Output budget note:"),
    msg="reasoning guidance retry on a full budget does not switch on compact contract",
  )
  assert_eq(report.pages[0].compact_min_chars, None)
}

///|
test "ADR-050 provider retry inside round and next adaptive round share one monotonic attempt sequence" {
  let tracker = @usecases.ReasoningTracker::make()
  let model = CgModel::make(caps_with_output_tokens(32_768), Some(tracker), [
    CgRateLimit,
    CgLengthReasoning,
    CgStopClean,
  ])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    progress,
  ).with_reasoning_tracker(tracker)
  let report = must(
    @usecases.generate(
      services,
      with_output_tokens(base_options(), 8_192),
      @spi.FakeCancellationToken::make(),
    ),
    "generate rate-limit then adaptive reasoning retry",
  )
  assert_true(report.pages[0].success, msg="first page recovers")
  let pid = report.pages[0].page_id
  let events = progress.events()
  assert_eq(cg_attempt_values(events, "model.attempt", pid), [1, 2, 3])
  assert_eq(cg_attempt_values(events, "model.attempt.start", pid), [1, 2, 3])
  assert_eq(cg_attempt_values(events, "model.retry", pid), [1, 2])
}

///|
test "ADR-050 confirmed visible-body overlength (low reasoning share) still gets targeted compact retry" {
  let tracker = @usecases.ReasoningTracker::make()
  let model = CgModel::make(caps_with_output_tokens(32_768), Some(tracker), [
    CgLengthBody,
    CgStopClean,
  ])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    progress,
  ).with_reasoning_tracker(tracker)
  let report = must(
    @usecases.generate(
      services,
      with_output_tokens(base_options(), 8_192),
      @spi.FakeCancellationToken::make(),
    ),
    "generate visible-body compact retry",
  )
  assert_true(report.pages[0].success, msg="body-overlength page recovers")
  assert_eq(model.requests.length(), report.pages.length() + 1)
  let user1 = model.requests[1].messages()[1].content()
  assert_true(
    user1.contains("shorten prose") && user1.contains("Output budget note:"),
    msg="confirmed visible-body overlength keeps compact shorten-prose remedy",
  )
  assert_true(
    rt_warnings_contain(report.warnings, "compact completeness"),
    msg="compact completeness warning recorded",
  )
  assert_eq(
    cg_attempt_values(
      progress.events(),
      "model.attempt",
      report.pages[0].page_id,
    ),
    [1, 2],
  )
}
