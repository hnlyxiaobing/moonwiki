// Blackbox L0 tests for model-response cache behavior at the app boundary:
// hits bypass provider calls and budget billing; warning misses and store
// conflicts stay warnings without failing the run (architecture §7.3).

///|
struct McMemoryCache {
  keys : Array[String]
  values : Array[@spi.ModelResponse]
  hits : Array[Int32]
  misses : Array[Int32]
  saves : Array[Int32]
}

///|
fn McMemoryCache::make() -> McMemoryCache {
  McMemoryCache::{ keys: [], values: [], hits: [0], misses: [0], saves: [0], }
}

///|
fn McMemoryCache::hooks(self : McMemoryCache) -> @usecases.ModelCacheHooks {
  @usecases.ModelCacheHooks::make(
    fn(request) {
      let key = request.fingerprint()
      let mut i = 0
      while i < self.keys.length() {
        if self.keys[i] == key {
          self.hits[0] = self.hits[0] + 1
          return @usecases.ModelCacheLookup::Hit(self.values[i])
        }
        i = i + 1
      }
      self.misses[0] = self.misses[0] + 1
      @usecases.ModelCacheLookup::Miss
    },
    fn(request, response) {
      let key = request.fingerprint()
      let mut i = 0
      while i < self.keys.length() {
        if self.keys[i] == key {
          self.saves[0] = self.saves[0] + 1
          return @usecases.ModelCacheStore::Conflict(
            "test cache: existing entry kept",
          )
        }
        i = i + 1
      }
      self.keys.push(key)
      self.values.push(response)
      self.saves[0] = self.saves[0] + 1
      @usecases.ModelCacheStore::Stored
    },
  )
}

///|
fn mc_run_generate_with_model(
  model : CompatModel,
  hooks : @usecases.ModelCacheHooks,
) -> @usecases.GenerateReport {
  let git = must_spi(@spi.FakeGitAccess::default(), "fake git")
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress).with_model_cache(
    hooks,
  )
  must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "generate with cache",
  )
}

///|
test "model cache hit skips provider calls and never bills cached responses twice" {
  let cache = McMemoryCache::make()
  let hooks = cache.hooks()
  let model1 = CompatModel::make(model_caps(), [
    model_resp("# Page A\n\nbody a"),
    model_resp("# Page B\n\nbody b"),
  ])
  let first = mc_run_generate_with_model(model1, hooks)
  assert_true(first.accepted_count() == 2, msg="first run accepted both pages")
  assert_true(
    model1.recorded_count() == 2,
    msg="first run called the model twice",
  )
  assert_true(
    first.committed_tokens == 300L,
    msg="first run bills both provider responses: " +
      first.committed_tokens.to_string(),
  )
  assert_true(cache.saves[0] == 2, msg="both responses were stored")
  // Second identical run: the cache is populated, so the provider must not be
  // called and no tokens may be settled/counted again.
  let model2 = CompatModel::make(model_caps(), [])
  let second = mc_run_generate_with_model(model2, hooks)
  assert_true(
    second.accepted_count() == 2,
    msg="cached responses produce both pages",
  )
  assert_true(
    model2.recorded_count() == 0,
    msg="cache hits must not call the provider, got " +
      model2.recorded_count().to_string(),
  )
  assert_true(
    second.committed_tokens == 0L,
    msg="cache hits must not be billed twice: " +
      second.committed_tokens.to_string(),
  )
  assert_true(cache.hits[0] == 2, msg="both page requests hit the cache")
}

///|
fn mc_has_warning(warnings : Array[String], prefix : String) -> Bool {
  for warning in warnings {
    if warning.has_prefix(prefix) {
      return true
    }
  }
  false
}

///|
test "cache warning miss and store conflict stay warnings and the provider still runs" {
  let hooks = @usecases.ModelCacheHooks::make(
    fn(_request) {
      @usecases.ModelCacheLookup::WarningMiss(
        "model cache: corrupt test entry ignored (miss)",
      )
    },
    fn(_request, _response) {
      @usecases.ModelCacheStore::Conflict(
        "model cache: existing entry kept (put-if-absent conflict)",
      )
    },
  )
  let model = CompatModel::make(model_caps(), [
    model_resp("# Page A\n\nbody a"),
    model_resp("# Page B\n\nbody b"),
  ])
  let report = mc_run_generate_with_model(model, hooks)
  assert_true(
    report.accepted_count() == 2,
    msg="warning miss still calls the provider",
  )
  assert_true(
    model.recorded_count() == 2,
    msg="provider called after warning miss",
  )
  assert_true(
    report.committed_tokens == 300L,
    msg="warning miss still bills the real calls: " +
      report.committed_tokens.to_string(),
  )
  assert_true(
    mc_has_warning(report.warnings, "model cache: corrupt test entry ignored"),
    msg="corrupt cache warning must be surfaced",
  )
  assert_true(
    mc_has_warning(report.warnings, "model cache: existing entry kept"),
    msg="put-if-absent conflict warning must be surfaced",
  )
}
