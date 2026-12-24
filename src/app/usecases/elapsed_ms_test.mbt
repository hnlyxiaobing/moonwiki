// Offline L0 regression for prefetched attempt `elapsed_ms` telemetry:
// worker-measured durations ride the diagnostic slot into `model.attempt`
// payloads as `elapsed_ms=<n>` even though the batch finished before
// `model.attempt.start` was emitted, and slots never leak across batches.

///|
test "prefetched worker elapsed_ms lands on model.attempt once and slot drains across batches" {
  let slot : Ref[Array[Int64?]] = Ref([])
  let batches = [0]
  let expected : Array[Int64] = []
  let runner = @usecases.PageWorkerRunner::make_with_diagnostic_slots(
    fn(requests, _concurrency, _cancel) {
      let b = batches[0]
      batches[0] = b + 1
      let out : Array[Result[@spi.ModelResponse, @spi.SpiError]] = []
      let elapseds : Array[Int64?] = []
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
        if b == 0 {
          let ms = 1370L + i.to_int64() * 113L
          elapseds.push(Some(ms))
          expected.push(ms)
        } else {
          elapseds.push(None)
        }
      }
      // Only batch 0 populates the slot; batch 1 leaves it untouched to prove
      // prefetch consumed batch 0's slot on read (no stale carry-over).
      if b == 0 {
        slot.val = elapseds
      }
      out
    },
    Ref([]),
    slot,
  )
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::with_page_worker(
    @usecases.Services::make(
      conc_git(),
      ConcPageModel::make(),
      gen_embedding(),
      progress,
    ),
    runner,
  )
  let report = conc_must(
    @usecases.generate(
      services,
      with_concurrency(base_options(), 2),
      @spi.FakeCancellationToken::make(),
    ),
    "concurrent elapsed_ms generate",
  )
  assert_true(report.pages.length() > 1)
  assert_true(!report.partial)
  assert_true(expected.length() > 0)
  assert_true(batches[0] >= 1, msg="expected at least one prefetched batch")
  assert_eq(slot.val.length(), 0, msg="elapsed slot drained by prefetch")
  let texts = rt_attempt_texts(progress)
  let mut with_elapsed = 0
  for text in texts {
    if text.contains(" elapsed_ms=") {
      with_elapsed = with_elapsed + 1
    }
    if text.contains("cache=hit") {
      assert_true(!text.contains("elapsed_ms="))
    }
  }
  assert_eq(
    with_elapsed,
    expected.length(),
    msg="only prefetched worker attempts carry elapsed_ms KV",
  )
  for ms in expected {
    let needle = " elapsed_ms=" + ms.to_string()
    let mut found = 0
    for text in texts {
      if text.contains(needle) {
        found = found + 1
      }
    }
    assert_eq(found, 1, msg="expected " + needle + " exactly once")
  }
}

///|
test "prefetched failed attempt keeps worker elapsed_ms and fatal class" {
  let slot : Ref[Array[Int64?]] = Ref([])
  let failed_once = [false]
  let runner = @usecases.PageWorkerRunner::make_with_diagnostic_slots(
    fn(requests, _concurrency, _cancel) {
      let out : Array[Result[@spi.ModelResponse, @spi.SpiError]] = []
      let elapseds : Array[Int64?] = []
      for i in 0..<requests.length() {
        if i == 0 && !failed_once[0] {
          failed_once[0] = true
          out.push(
            Err(@spi.SpiError::Provider("fatal_auth|401|0|unauthorized")),
          )
          elapseds.push(Some(77L))
        } else {
          let user = if requests[i].messages().length() >= 2 {
            requests[i].messages()[1].content()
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
          elapseds.push(Some(55L))
        }
      }
      slot.val = elapseds
      out
    },
    Ref([]),
    slot,
  )
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::with_page_worker(
    @usecases.Services::make(
      conc_git(),
      ConcPageModel::make(),
      gen_embedding(),
      progress,
    ),
    runner,
  )
  let report = conc_must(
    @usecases.generate(
      services,
      with_concurrency(base_options(), 2),
      @spi.FakeCancellationToken::make(),
    ),
    "concurrent failed attempt elapsed_ms generate",
  )
  assert_true(report.pages.length() > 0)
  let mut saw_failure_with_ms = 0
  for text in rt_attempt_texts(progress) {
    if text.contains("elapsed_ms=77") {
      assert_true(text.contains(" error=fatal_auth "))
      saw_failure_with_ms = saw_failure_with_ms + 1
    }
  }
  assert_eq(saw_failure_with_ms, 1)
}
