// Run-level infrastructure circuit breaker (ADR-037).
//
// When N consecutive same-category infrastructure failures happen before any
// successful model page, continuing through the remaining planned pages only
// multiplies wall-clock time and unknown reservations. The breaker marks the
// run open so callers skip further model calls and emit one aggregate root
// cause warning. Pure state machine: no clock, no I/O, no global singleton.

///|
const CIRCUIT_BREAKER_THRESHOLD : Int32 = 3

///|
priv struct ModelCircuitBreaker {
  mut category : String
  mut count : Int32
  mut successful_model_pages : Int32
  mut is_open : Bool
  mut open_category : String
  mut open_failures : Int32
  mut skipped_pages : Int32
}

///|
fn ModelCircuitBreaker::make() -> ModelCircuitBreaker {
  ModelCircuitBreaker::{
    category: "",
    count: 0,
    successful_model_pages: 0,
    is_open: false,
    open_category: "",
    open_failures: 0,
    skipped_pages: 0,
  }
}

///|
fn ModelCircuitBreaker::is_open(self : ModelCircuitBreaker) -> Bool {
  self.is_open
}

///|
fn ModelCircuitBreaker::on_accepted_page(self : ModelCircuitBreaker) -> Unit {
  self.successful_model_pages = self.successful_model_pages + 1
  self.category = ""
  self.count = 0
}

///|
fn ModelCircuitBreaker::on_non_infrastructure(
  self : ModelCircuitBreaker,
) -> Unit {
  self.category = ""
  self.count = 0
}

///|
fn ModelCircuitBreaker::on_model_failure(
  self : ModelCircuitBreaker,
  category : String,
) -> Unit {
  let infrastructure = category == "local-timeout" ||
    category == "provider-protocol" ||
    category == "transport"
  if !infrastructure {
    self.on_non_infrastructure()
    return
  }
  if self.category == category {
    self.count = self.count + 1
  } else {
    self.category = category
    self.count = 1
  }
  if self.count >= CIRCUIT_BREAKER_THRESHOLD &&
    self.successful_model_pages == 0 &&
    !self.is_open {
    self.is_open = true
    self.open_category = category
    self.open_failures = self.count
  }
}

///|
fn ModelCircuitBreaker::on_skipped_page(self : ModelCircuitBreaker) -> Unit {
  self.skipped_pages = self.skipped_pages + 1
}

///|
/// Resolve the effective response/connect timeouts displayed in diagnostics
/// from the run options (both default cleanly when unset).
fn circuit_breaker_display_timeouts(
  options : GenerateOptions,
) -> (Int32, Int32) {
  let response = if options.response_timeout_ms > 0 {
    options.response_timeout_ms
  } else {
    300_000
  }
  let connect = if response < 15_000 { response } else { 15_000 }
  (response, connect)
}

///|
fn ModelCircuitBreaker::aggregate_warning(
  self : ModelCircuitBreaker,
  model : String,
  response_timeout_ms : Int32,
  connect_timeout_ms : Int32,
) -> String? {
  if !self.is_open {
    None
  } else {
    Some(
      circuit_breaker_warning(
        model,
        response_timeout_ms,
        connect_timeout_ms,
        self.open_category,
        self.open_failures,
        self.skipped_pages,
      ),
    )
  }
}
