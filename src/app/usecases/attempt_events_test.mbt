// L1 tests for ADR-028 model-attempt attribution events.

///|
test "ADR-028 model attempt events attribute per-call tokens" {
  let model = CompactArchModel::make(caps_with_output_tokens(0), 1500)
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(
    compact_arch_git(),
    model,
    gen_embedding(),
    progress,
  )
  let _ = must(
    @usecases.generate(
      services,
      compact_options("zh", 8_192, false),
      @spi.FakeCancellationToken::make(),
    ),
    "generate records attempt events",
  )
  let mut starts = 0
  let mut attempts = 0
  let mut saw_usage = false
  for event in progress.events() {
    if event.kind() == "model.attempt.start" {
      starts = starts + 1
    } else if event.kind() == "model.attempt" {
      attempts = attempts + 1
      match event.payload() {
        @spi.RunEventPayload::Text(text) =>
          if text.contains("page=widget") &&
            text.contains("attempt=1") &&
            text.contains("input_tokens=100") &&
            text.contains("output_tokens=50") &&
            text.contains("total_tokens=150") &&
            text.contains("finish=stop") &&
            text.contains("cache=miss") {
            saw_usage = true
          }
        _ => ()
      }
    }
  }
  assert_true(
    starts >= 1,
    msg="attempt start events emitted: " + starts.to_string(),
  )
  assert_true(
    attempts >= 1,
    msg="attempt completion events emitted: " + attempts.to_string(),
  )
  assert_true(
    saw_usage,
    msg="attempt event carries token usage and fixed finish",
  )
}

///|
test "ADR-028 model cache hit emits a zero-token attempt event" {
  let cache = McMemoryCache::make()
  let hooks = cache.hooks()
  let git1 = must_spi(@spi.FakeGitAccess::default(), "git")
  let model1 = CompatModel::make(model_caps(), [
    model_resp("# Page A\n\nbody a"),
    model_resp("# Page B\n\nbody b"),
  ])
  let services1 = @usecases.Services::make(
    git1,
    model1,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  ).with_model_cache(hooks)
  let _ = must(
    @usecases.generate(
      services1,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "first run populates cache",
  )
  let git2 = must_spi(@spi.FakeGitAccess::default(), "git2")
  let model2 = CompatModel::make(model_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services2 = @usecases.Services::make(
    git2,
    model2,
    gen_embedding(),
    progress,
  ).with_model_cache(hooks)
  let _ = must(
    @usecases.generate(
      services2,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "second run hits cache",
  )
  let mut hits = 0
  let mut zero_usage = false
  for event in progress.events() {
    if event.kind() == "model.attempt" {
      match event.payload() {
        @spi.RunEventPayload::Text(text) =>
          if text.contains("cache=hit") {
            hits = hits + 1
            if text.contains("attempt=0") &&
              text.contains("input_tokens=0") &&
              text.contains("output_tokens=0") &&
              text.contains("total_tokens=0") {
              zero_usage = true
            }
          }
        _ => ()
      }
    }
  }
  assert_true(
    hits == 2,
    msg="two cache hits emit two attempt events: " + hits.to_string(),
  )
  assert_true(zero_usage, msg="cache hit attempt event has zero token usage")
}
