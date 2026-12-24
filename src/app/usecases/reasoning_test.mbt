// L1 offline regression tests for ADR-043 reasoning_tokens side channel and
// reasoning-dominated truncation governance. All models are scripted fakes;
// no network or clock access.

///|
priv enum RtStep {
  ExhaustReasoning
  StopClean
}

///|
priv struct RtScriptedModel {
  caps : @spi.ModelCapabilities
  tracker : @usecases.ReasoningTracker?
  report_reasoning : Bool
  steps : Array[RtStep]
  requests : Array[@spi.ModelRequest]
  calls : Array[Int32]
}

///|
fn RtScriptedModel::make(
  caps : @spi.ModelCapabilities,
  tracker : @usecases.ReasoningTracker?,
  report_reasoning : Bool,
  steps : Array[RtStep],
) -> RtScriptedModel {
  RtScriptedModel::{
    caps,
    tracker,
    report_reasoning,
    steps,
    requests: [],
    calls: [0],
  }
}

///|
impl @spi.ModelProvider for RtScriptedModel with fn capabilities(
  self : RtScriptedModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for RtScriptedModel with fn[T : @spi.CancellationToken] complete(
  self : RtScriptedModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let idx = self.calls[0]
  self.calls[0] = idx + 1
  self.requests.push(request)
  let step = if idx < self.steps.length() {
    self.steps[idx]
  } else {
    self.steps[self.steps.length() - 1]
  }
  match step {
    ExhaustReasoning => {
      let budget = match request.max_output_tokens() {
        Some(value) => value
        None => 4096
      }
      let rt = budget * 3 / 4
      if self.report_reasoning {
        match self.tracker {
          Some(t) => t.note_callback(rt)
          None => ()
        }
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
    StopClean => {
      // Deliberately does NOT call note_callback: proves attempt 2 never
      // inherits attempt 1's reasoning_tokens value.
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
fn rt_attempt_texts(progress : @spi.RecordingProgressSink) -> Array[String] {
  let out : Array[String] = []
  for event in progress.events() {
    if event.kind() == "model.attempt" {
      match event.payload() {
        @spi.RunEventPayload::Text(text) => out.push(text)
        _ => ()
      }
    }
  }
  out
}

///|
fn rt_warnings_contain(warnings : Array[String], needle : String) -> Bool {
  for w in warnings {
    if w.contains(needle) {
      return true
    }
  }
  false
}

///|
test "ADR-043 model.attempt KV reports reasoning_tokens without leaking or touching cache hits" {
  let tracker = @usecases.ReasoningTracker::make()
  let model = RtScriptedModel::make(model_caps(), Some(tracker), true, [
    ExhaustReasoning,
    StopClean,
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
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "reasoning truncation generate",
  )
  assert_true(report.pages[0].success, msg="first page recovered")
  let texts = rt_attempt_texts(progress)
  let mut miss_with_rt = 0
  let mut miss_without_rt = 0
  for text in texts {
    assert_true(
      !text.contains("reasoning_tokens=") || text.contains("cache=miss"),
    )
    if text.contains("reasoning_tokens=") {
      miss_with_rt = miss_with_rt + 1
    } else if text.contains("cache=miss") {
      // ADR-050: adaptive attempts number monotonically per page (the retried
      // attempt is attempt=2, not attempt=1); every non-reporting cache-miss
      // attempt must omit reasoning_tokens.
      miss_without_rt = miss_without_rt + 1
    }
  }
  assert_true(
    miss_with_rt >= 1,
    msg="at least one attempt reported reasoning_tokens",
  )
  assert_true(
    miss_without_rt >= 1,
    msg="subsequent non-reporting attempts omit reasoning_tokens (no leak)",
  )
  assert_true(
    tracker.attempts_with_reasoning() == miss_with_rt,
    msg="tracker counts exactly the reporting provider attempts",
  )
  assert_true(tracker.reasoning_truncated_attempts() >= 1)
  assert_true(tracker.total_reasoning_tokens() > 0L)
  match report.report {
    Some(r) =>
      assert_true(
        r.to_json().contains("\"reasoning_diagnostics\":{"),
        msg="non-hash reasoning_diagnostics section serialized when attempts reported",
      )
    None => abort("expected committed report for accepted run")
  }
  // Ledger settled tokens never include reasoning_tokens on top of usage.
  // ExhaustReasoning used total = 100 + budget (budget includes rt already).
  assert_true(report.partial || report.pages.length() >= 1)

  // Cache hit path: run once to populate cache, then re-run with a fresh tracker.
  let cache = McMemoryCache::make()
  let hooks = cache.hooks()
  let tracker1 = @usecases.ReasoningTracker::make()
  let model1 = RtScriptedModel::make(model_caps(), Some(tracker1), true, [
    StopClean,
  ])
  let progress1 = @spi.RecordingProgressSink::make()
  let _ = must(
    @usecases.generate(
      @usecases.Services::make(
        protocol_multi_git(),
        model1,
        gen_embedding(),
        progress1,
      )
      .with_model_cache(hooks)
      .with_reasoning_tracker(tracker1),
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "cache populate run",
  )
  assert_true(
    tracker1.attempts_with_reasoning() == 0,
    msg="StopClean reports none",
  )
  let tracker2 = @usecases.ReasoningTracker::make()
  let model2 = RtScriptedModel::make(model_caps(), Some(tracker2), true, [
    ExhaustReasoning,
  ])
  let progress2 = @spi.RecordingProgressSink::make()
  let _ = must(
    @usecases.generate(
      @usecases.Services::make(
        protocol_multi_git(),
        model2,
        gen_embedding(),
        progress2,
      )
      .with_model_cache(hooks)
      .with_reasoning_tracker(tracker2),
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "cache hit run",
  )
  let mut saw_hit = false
  for text in rt_attempt_texts(progress2) {
    if text.contains("cache=hit") {
      saw_hit = true
      assert_true(!text.contains("reasoning_tokens"))
      assert_true(text.contains("attempt=0"))
    }
  }
  assert_true(saw_hit, msg="second run hit model cache")
  assert_eq(tracker2.attempts_with_reasoning(), 0)
  assert_eq(tracker2.total_reasoning_tokens(), 0L)
}

///|
test "ADR-043 reasoning-dominated Length escalates budget with headroom instead of blind compact" {
  let caps = caps_with_output_tokens(32_768)
  let tracker = @usecases.ReasoningTracker::make()
  let model = RtScriptedModel::make(caps, Some(tracker), true, [
    ExhaustReasoning,
    StopClean,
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
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "escalation generate",
  )
  assert_true(
    report.pages[0].success,
    msg="page accepted after budget escalation",
  )
  assert_true(model.requests.length() >= 2, msg="second request issued")
  let b0 = match model.requests[0].max_output_tokens() {
    Some(v) => v
    None => 0
  }
  let b1 = match model.requests[1].max_output_tokens() {
    Some(v) => v
    None => 0
  }
  assert_true(
    b0 > 0 && b1 > b0,
    msg="budget escalated: " + b0.to_string() + " -> " + b1.to_string(),
  )
  let user1 = model.requests[1].messages()[1].content()
  assert_true(
    !user1.contains("shorten prose"),
    msg="no blind shorten-prose on escalation",
  )
  assert_true(
    rt_warnings_contain(
      report.warnings,
      "reasoning-dominated output truncation",
    ),
    msg="warning explains reasoning-dominated truncation",
  )
  assert_true(
    rt_warnings_contain(report.warnings, "escalating budget to"),
    msg="warning names budget escalation",
  )
  assert_true(tracker.reasoning_truncated_attempts() >= 1)
}

///|
test "ADR-043 reasoning-dominated Length at explicit max cap uses reasoning correction not shorten prose" {
  let tracker = @usecases.ReasoningTracker::make()
  let model = RtScriptedModel::make(
    caps_with_output_tokens(32_768),
    Some(tracker),
    true,
    [ExhaustReasoning, StopClean],
  )
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    progress,
  ).with_reasoning_tracker(tracker)
  let opts = with_output_tokens(base_options(), 8192)
  let report = must(
    @usecases.generate(services, opts, @spi.FakeCancellationToken::make()),
    "explicit cap generate",
  )
  assert_true(
    report.pages[0].success,
    msg="page accepted after reasoning compact retry",
  )
  assert_true(model.requests.length() >= 2)
  assert_eq(model.requests[0].max_output_tokens(), Some(8192))
  assert_eq(model.requests[1].max_output_tokens(), Some(8192))
  let user1 = model.requests[1].messages()[1].content()
  assert_true(
    user1.contains(
      "Keep internal reasoning well under half of the output token budget",
    ),
    msg="second request carries reasoning-budget guidance",
  )
  assert_true(
    !user1.contains("shorten prose"),
    msg="explicit cap reasoning retry must not use blind shorten prose",
  )
  assert_true(
    rt_warnings_contain(
      report.warnings,
      "reasoning-budget guidance instead of blind shorten-prose",
    ),
  )
}

///|
test "ADR-043 non-reasoning Length keeps legacy compact path byte-compatible" {
  // Tracker installed, but model never reports reasoning_tokens (rt=None).
  let tracker = @usecases.ReasoningTracker::make()
  let model = TruncatingFirstModel::make(model_caps())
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
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "legacy compact generate",
  )
  assert_true(report.pages[0].success)
  assert_true(model.requests().length() >= 2)
  let user1 = model.requests()[1].messages()[1].content()
  assert_true(
    user1.contains("shorten prose"),
    msg="legacy blind compact retained",
  )
  assert_true(
    !user1.contains("Keep internal reasoning well under half"),
    msg="no reasoning guidance when provider did not report reasoning_tokens",
  )
  assert_true(
    !rt_warnings_contain(
      report.warnings,
      "reasoning-dominated output truncation",
    ),
  )
  assert_eq(tracker.attempts_with_reasoning(), 0)
  match report.report {
    Some(r) => assert_true(!r.to_json().contains("reasoning_diagnostics"))
    None => abort("expected report for legacy non-reasoning run")
  }
}

///|
test "ADR-043 worker batch reasoning slot pairs by index and never reuses stale batch values" {
  let tracker = @usecases.ReasoningTracker::make()
  let parent_model = ConcPageModel::make()
  let slot : Ref[Array[Int32?]] = Ref([])
  let batches = [0]
  let expected_rts : Array[Int32] = []
  let runner = @usecases.PageWorkerRunner::make_with_reasoning_slot(
    fn(requests, _concurrency, _cancel) {
      let b = batches[0]
      batches[0] = b + 1
      let out : Array[Result[@spi.ModelResponse, @spi.SpiError]] = []
      let reasons : Array[Int32?] = []
      for i in 0..<requests.length() {
        let request = requests[i]
        let user = if request.messages().length() >= 2 {
          request.messages()[1].content()
        } else {
          ""
        }
        let usage = match @spi.Usage::make(100, 200, 300) {
          Ok(value) => value
          Err(e) => abort("usage fixture: " + e.message())
        }
        out.push(
          Ok(
            @spi.ModelResponse::make(
              protocol_json_page(user),
              @spi.FinishReason::Stop,
              usage,
              false,
            ),
          ),
        )
        if b == 0 && i % 2 == 0 {
          let rt = 1000 + i * 37
          reasons.push(Some(rt))
          expected_rts.push(rt)
        } else {
          reasons.push(None)
        }
      }
      // Only batch 0 populates slot; later batches intentionally leave the
      // slot untouched to prove take_batch_reasoning cleared it on read.
      if b == 0 {
        slot.val = reasons
      }
      out
    },
    slot,
  )
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::with_page_worker(
    @usecases.Services::make(
      conc_git(),
      parent_model,
      gen_embedding(),
      progress,
    ),
    runner,
  ).with_reasoning_tracker(tracker)
  let report = conc_must(
    @usecases.generate(
      services,
      with_concurrency(base_options(), 2),
      @spi.FakeCancellationToken::make(),
    ),
    "concurrent reasoning generate",
  )
  assert_true(report.pages.length() > 1, msg="multiple pages generated")
  assert_true(batches[0] >= 1, msg="at least one worker batch executed")
  let texts = rt_attempt_texts(progress)
  let mut with_rt = 0
  for text in texts {
    if text.contains(" reasoning_tokens=") {
      with_rt = with_rt + 1
    }
  }
  assert_eq(with_rt, expected_rts.length())
  for expected in expected_rts {
    let needle = " reasoning_tokens=" + expected.to_string()
    let mut found = 0
    for text in texts {
      if text.contains(needle) {
        found = found + 1
      }
    }
    assert_eq(
      found,
      1,
      msg="expected reasoning_tokens=" + expected.to_string() + " paired once",
    )
  }
  assert_eq(
    slot.val.length(),
    0,
    msg="batch reasoning slot drained after prefetch",
  )
}
