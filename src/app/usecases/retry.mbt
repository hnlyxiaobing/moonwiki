///|
fn retry_class_of(err : UseCaseError) -> @runner.RetryClass {
  match err {
    Spi(spi_err) =>
      match spi_err {
        @spi.SpiError::Provider(encoded) =>
          @runner.parse_provider_failure(encoded)
        _ => @runner.RetryClass::FatalUnknown
      }
    _ => @runner.RetryClass::FatalUnknown
  }
}

///|
fn retry_after_ms_of(err : UseCaseError) -> Int64 {
  match err {
    Spi(spi_err) =>
      match spi_err {
        @spi.SpiError::Provider(encoded) =>
          @runner.parse_provider_retry_after_ms(encoded)
        _ => 0L
      }
    _ => 0L
  }
}

///|
fn failure_class_label(err : UseCaseError) -> String {
  match err {
    Spi(spi_err) =>
      match spi_err {
        @spi.SpiError::Provider(_) => retry_class_of(err).token()
        _ => err.kind()
      }
    BudgetExhausted(_) => "budget_exhausted"
    Cancelled => "cancelled"
    _ => err.kind()
  }
}

///|
fn retry_event_text(
  page_id : String,
  attempt : Int32,
  delay_ms : Int64,
  class_label : String,
) -> String {
  "page=" +
  page_id +
  " attempt=" +
  attempt.to_string() +
  " delay_ms=" +
  delay_ms.to_string() +
  " class=" +
  class_label
}

///|
fn failed_event_text(
  page_id : String,
  attempt : Int32,
  class_label : String,
) -> String {
  "page=" +
  page_id +
  " attempt=" +
  attempt.to_string() +
  " class=" +
  class_label
}

///|
fn model_failure_category(err : UseCaseError) -> String {
  match err {
    Spi(spi_err) =>
      match spi_err {
        @spi.SpiError::Provider(encoded) =>
          match @runner.provider_failure_local_timeout_kind(encoded) {
            Some(_) => "local-timeout"
            None =>
              match @runner.parse_provider_failure(encoded) {
                @runner.RetryClass::FatalProtocol => "provider-protocol"
                @runner.RetryClass::FatalTransport => "transport"
                _ => "other"
              }
          }
        _ => "other"
      }
    _ => "other"
  }
}

///|
fn circuit_breaker_warning(
  model : String,
  response_timeout_ms : Int32,
  connect_timeout_ms : Int32,
  category : String,
  failures : Int32,
  skipped_pages : Int32,
) -> String {
  let suggestion = match category {
    "local-timeout" =>
      "Increase --timeout-ms or model.response_timeout_ms only if the model is genuinely slow; otherwise verify base_url reachability, proxy/CA settings and model availability before retrying."
    "provider-protocol" =>
      "The provider closed long responses; reduce --max-output-tokens, use a faster/more reliable model, or retry later."
    "transport" =>
      "Check base_url, proxy/CA and network reachability before retrying."
    _ =>
      "Check the provider endpoint, model id and network/proxy configuration before retrying."
  }
  "model circuit breaker open: " +
  failures.to_string() +
  " consecutive " +
  category +
  " failures with no successful model page; skipped " +
  skipped_pages.to_string() +
  " remaining page(s) without model calls (model=" +
  model +
  ", response_timeout_ms=" +
  response_timeout_ms.to_string() +
  ", connect_timeout_ms=" +
  connect_timeout_ms.to_string() +
  "). " +
  suggestion
}

///|
fn finish_reason_label(finish : @spi.FinishReason) -> String {
  match finish {
    @spi.FinishReason::Stop => "stop"
    @spi.FinishReason::Length => "length"
    _ => "other"
  }
}

///|
fn attempt_event_text(
  page_id : String,
  attempt : Int32,
  input_tokens : Int64,
  output_tokens : Int64,
  total_tokens : Int64,
  finish : String,
  cache : String,
  error : String?,
  slot_id? : String,
  reasoning_tokens? : Int32,
  elapsed_ms? : Int64,
) -> String {
  let base = "page=" +
    page_id +
    " attempt=" +
    attempt.to_string() +
    " input_tokens=" +
    input_tokens.to_string() +
    " output_tokens=" +
    output_tokens.to_string() +
    " total_tokens=" +
    total_tokens.to_string() +
    " finish=" +
    finish +
    " cache=" +
    cache
  let base = match error {
    Some(label) => base + " error=" + label
    None => base
  }
  let base = match slot_id {
    Some(slot) => if slot.length() > 0 { base + " slot=" + slot } else { base }
    None => base
  }
  let base = match reasoning_tokens {
    Some(rt) =>
      if rt >= 0 {
        base + " reasoning_tokens=" + rt.to_string()
      } else {
        base
      }
    None => base
  }
  match elapsed_ms {
    Some(ms) =>
      if ms >= 0L {
        base + " elapsed_ms=" + ms.to_string()
      } else {
        base
      }
    None => base
  }
}

///|
fn[
  G,
  M : @spi.ModelProvider,
  E,
  P : @spi.ProgressSink,
  C : @spi.CancellationToken,
] model_attempt_with_retry(
  services : Services[G, M, E, P],
  policy : @runner.RetryPolicy,
  ledger : @runner.BudgetLedger,
  request : @spi.ModelRequest,
  reserve_id_base : String,
  worst_tokens : Int64,
  worst_cost : Int64,
  price_per_1k : Double,
  run_id : String,
  page_id : String,
  seq : Array[Int32],
  warnings : Array[String],
  cancel : C,
  prefetched : PrefetchedAttempt?,
  slot_id? : String,
  attempt_counter? : Array[Int32],
) -> Result[@spi.ModelResponse, UseCaseError] {
  let max_attempts = policy.max_attempts()
  match services.reasoning_tracker {
    Some(t) => t.clear_last_completed()
    None => ()
  }
  let mut prefetched_result : Result[@spi.ModelResponse, UseCaseError]? = None
  let mut prefetched_cache_hit : @spi.ModelResponse? = None
  let mut prefetched_rt : Int32? = None
  let mut prefetched_elapsed_ms : Int64? = None
  match prefetched {
    Some(CacheHit(response)) => prefetched_cache_hit = Some(response)
    Some(FirstAttempt(result, cache_warning, rt, elapsed_ms)) => {
      match cache_warning {
        Some(warning) => warnings.push(warning)
        None => ()
      }
      prefetched_result = Some(result)
      prefetched_rt = rt
      prefetched_elapsed_ms = elapsed_ms
    }
    None => ()
  }
  if prefetched_result is None {
    match check_cancel(cancel) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  let handle_cache_hit = fn(response : @spi.ModelResponse) {
    match @spi.Usage::make(0, 0, 0) {
      Ok(zero_usage) => {
        emit_progress(
          services.progress,
          run_event(
            "model.attempt",
            run_id,
            seq[0],
            attempt_event_text(
              page_id,
              0,
              0L,
              0L,
              0L,
              finish_reason_label(response.finish_reason()),
              "hit",
              None,
              slot_id?,
            ),
          ),
        )
        seq[0] = seq[0] + 1
        Some(
          @spi.ModelResponse::make(
            response.text(),
            response.finish_reason(),
            zero_usage,
            false,
          ),
        )
      }
      Err(_) => None
    }
  }
  match prefetched_cache_hit {
    Some(response) =>
      match handle_cache_hit(response) {
        Some(value) => return Ok(value)
        None => ()
      }
    None =>
      if prefetched_result is None {
        match services.model_cache {
          Some(hooks) =>
            match hooks.load(request) {
              Hit(response) =>
                match handle_cache_hit(response) {
                  Some(value) => return Ok(value)
                  None => ()
                }
              Miss => ()
              WarningMiss(warning) => warnings.push(warning)
            }
          None => ()
        }
      } else {
        ()
      }
  }
  let mut attempt : Int32 = 1
  let mut done = false
  let mut result : Result[@spi.ModelResponse, UseCaseError] = Err(
    InvalidInput("retry loop did not execute"),
  )
  while !done && attempt <= max_attempts {
    let skip_cancel = prefetched_result is Some(_)
    let cancel_check = if skip_cancel { Ok(()) } else { check_cancel(cancel) }
    match cancel_check {
      Err(e) => {
        result = Err(e)
        done = true
      }
      Ok(_) => {
        let event_attempt = match attempt_counter {
          Some(counter) => {
            counter[0] = counter[0] + 1
            counter[0]
          }
          None => attempt
        }
        let reserve_id = reserve_id_base +
          ":attempt-" +
          event_attempt.to_string()
        emit_progress(
          services.progress,
          run_event(
            "model.attempt.start",
            run_id,
            seq[0],
            "page=" + page_id + " attempt=" + event_attempt.to_string(),
          ),
        )
        seq[0] = seq[0] + 1
        let reasoning_tracker = services.reasoning_tracker
        let pair : (Result[@spi.ModelResponse, UseCaseError], Int32?, Int64?) = match
          prefetched_result {
          Some(pre_result) => {
            prefetched_result = None
            let rt = prefetched_rt
            prefetched_rt = None
            let el = prefetched_elapsed_ms
            prefetched_elapsed_ms = None
            (pre_result, rt, el)
          }
          None => {
            let serial = model_attempt(
              services.model,
              request,
              ledger,
              reserve_id,
              worst_tokens,
              worst_cost,
              price_per_1k,
              cancel,
              reasoning_tracker?,
            )
            (serial.0, serial.1, None)
          }
        }
        let attempt_result = pair.0
        let attempt_rt = pair.1
        let elapsed_ms : Int64? = pair.2
        match attempt_result {
          Ok(resp) => {
            match services.reasoning_tracker {
              Some(t) =>
                t.record_completed(
                  attempt_rt,
                  resp.usage().output_tokens(),
                  resp.finish_reason(),
                )
              None => ()
            }
            let reasoning_tokens = attempt_rt
            emit_progress(
              services.progress,
              run_event(
                "model.attempt",
                run_id,
                seq[0],
                attempt_event_text(
                  page_id,
                  event_attempt,
                  resp.usage().input_tokens().to_int64(),
                  resp.usage().output_tokens().to_int64(),
                  resp.usage().total_tokens().to_int64(),
                  finish_reason_label(resp.finish_reason()),
                  "miss",
                  None,
                  slot_id?,
                  reasoning_tokens?,
                  elapsed_ms?,
                ),
              ),
            )
            seq[0] = seq[0] + 1
            match services.model_cache {
              Some(hooks) =>
                match hooks.save(request, resp) {
                  Stored => ()
                  Conflict(warning) => warnings.push(warning)
                  Failed(warning) => warnings.push(warning)
                }
              None => ()
            }
            result = Ok(resp)
            done = true
          }
          Err(err) =>
            match err {
              Cancelled => {
                emit_progress(
                  services.progress,
                  run_event(
                    "model.attempt",
                    run_id,
                    seq[0],
                    attempt_event_text(
                      page_id,
                      event_attempt,
                      0L,
                      0L,
                      0L,
                      "cancelled",
                      "miss",
                      Some("cancelled"),
                      slot_id?,
                      elapsed_ms?,
                    ),
                  ),
                )
                seq[0] = seq[0] + 1
                result = Err(err)
                done = true
              }
              _ => {
                emit_progress(
                  services.progress,
                  run_event(
                    "model.attempt",
                    run_id,
                    seq[0],
                    attempt_event_text(
                      page_id,
                      event_attempt,
                      0L,
                      0L,
                      0L,
                      "error",
                      "miss",
                      Some(failure_class_label(err)),
                      slot_id?,
                      elapsed_ms?,
                    ),
                  ),
                )
                seq[0] = seq[0] + 1
                let class = retry_class_of(err)
                let local_timeout = match err {
                  Spi(@spi.SpiError::Provider(encoded)) =>
                    @runner.provider_failure_is_local_timeout(encoded)
                  _ => false
                }
                if !policy.should_retry(class) ||
                  local_timeout ||
                  attempt >= max_attempts {
                  let label = failure_class_label(err)
                  emit_progress(
                    services.progress,
                    run_event(
                      "model.failed",
                      run_id,
                      seq[0],
                      failed_event_text(page_id, event_attempt, label),
                    ),
                  )
                  seq[0] = seq[0] + 1
                  result = Err(err)
                  done = true
                } else {
                  let delay = policy.delay_ms(
                    attempt,
                    retry_after_ms_of(err),
                    request.request_id(),
                  )
                  let label = failure_class_label(err)
                  emit_progress(
                    services.progress,
                    run_event(
                      "model.retry",
                      run_id,
                      seq[0],
                      retry_event_text(page_id, event_attempt, delay, label),
                    ),
                  )
                  seq[0] = seq[0] + 1
                  services.sleep(delay)
                  attempt = attempt + 1
                }
              }
            }
        }
      }
    }
  }
  result
}
