// Human progress status channel (§6.1 channel split, generate-status-feedback
// plan SF-01/SF-03). This is presentation-layer only:
//
//   * the app/core layers stay clock-free and deterministic; every elapsed /
//     ETA value here is computed from an injected `RunClock`;
//   * the human channel is a milestone-line renderer on `Stdio.status`
//     (stderr in production): no ANSI, no cursor control, single lines,
//     bounded output (phase + page + retry + rate-limited index metrics);
//   * `--json` keeps the machine channel (`JsonProgressSink`) and never
//     renders these lines; `--no-progress` suppresses the human renderer;
//   * ETA follows the plan §7.2 honesty rules: no completed-page sample means
//     `remaining: estimating`, never a fabricated number; clock fallbacks
//     render `unknown`, never negative values.
//
// The sink re-derives nothing from the event payloads except the stable
// `key=value` retry text produced by app:usecases/retry.mbt; a malformed text
// degrades to an unparsed display, never a crash.

// ---------------------------------------------------------------------------
// Clock
// ---------------------------------------------------------------------------

///|
/// Native monotonic-ish elapsed read (stub.c). Only the entry layer reads a
/// clock; nothing derived from it is ever persisted.
extern "c" fn mw_cli_now_ms() -> Int64 = "moonwiki_cli_now_ms"

///|
/// Injectable clock for the presentation layer: production wires the native
/// read, tests wire a deterministic fake.
pub struct RunClock {
  now_ms : () -> Int64
}

///|
/// The production clock (native stub).
pub fn RunClock::real() -> RunClock {
  RunClock::{ now_ms: fn() { mw_cli_now_ms() }, }
}

///|
/// A deterministic test clock starting at `start` ms, plus an advance closure
/// (delta in ms). Tests assert elapsed/ETA formatting against advanced values
/// instead of sleeping.
pub fn fake_clock(start : Int64) -> (RunClock, (Int64) -> Unit) {
  let t : Array[Int64] = [start]
  let clock = RunClock::{ now_ms: fn() { t[0] }, }
  let advance = fn(delta : Int64) { t[0] = t[0] + delta }
  (clock, advance)
}

// ---------------------------------------------------------------------------
// Formatting helpers
// ---------------------------------------------------------------------------

///|
/// `m:ss` for durations under an hour, `h:mm:ss` above. Never negative.
fn format_elapsed(ms : Int64) -> String {
  let total = if ms < 0L { 0L } else { ms / 1000L }
  let s = total % 60L
  let m = total / 60L % 60L
  let h = total / 3600L
  let mm = if m < 10L { "0" + m.to_string() } else { m.to_string() }
  let ss = if s < 10L { "0" + s.to_string() } else { s.to_string() }
  if h > 0L {
    h.to_string() + ":" + mm + ":" + ss
  } else {
    m.to_string() + ":" + ss
  }
}

///|
/// Approximate remaining duration: integer seconds under a minute, `XmYYs`
/// above (plan §6.3 examples: `remaining ~1m48s`). Never negative.
fn format_remaining(ms : Int64) -> String {
  let total = if ms < 0L { 0L } else { (ms + 999L) / 1000L }
  if total < 60L {
    total.to_string() + "s"
  } else {
    let m = total / 60L
    let s = total % 60L
    let ss = if s < 10L { "0" + s.to_string() } else { s.to_string() }
    m.to_string() + "m" + ss + "s"
  }
}

///|
/// A page/step duration shown as seconds with one decimal (`12.4s`).
fn format_seconds(ms : Int64) -> String {
  let tenth = if ms < 0L { 0L } else { (ms + 50L) / 100L }
  let whole = tenth / 10L
  let frac = tenth % 10L
  whole.to_string() + "." + frac.to_string() + "s"
}

///|
/// Truncate an over-long page id for display only: middle ellipsis keeps the
/// head and tail recognizable without flooding one line.
fn truncate_label(id : String, max : Int32) -> String {
  if max < 8 || id.length() <= max {
    return id
  }
  let head = max / 2 - 2
  let tail = max - head - 3
  let mut out = ""
  let mut i = 0
  for c in id {
    if i < head || i >= id.length() - tail {
      out = out + c.to_string()
    }
    i = i + 1
  }
  out + "..."
}

///|
/// Extract one `key=value` token value from the stable retry event text
/// (`page=<id> attempt=<n> delay_ms=<d> class=<token>`). The value ends at the
/// next ` key=` boundary or end of text; `None` when the key is absent.
fn retry_kv(text : String, key : String) -> String? {
  let needle = " " + key + "="
  let start = match find_substring(text, needle) {
    Some(i) => i + needle.length()
    None =>
      if text.has_prefix(key + "=") {
        (key + "=").length()
      } else {
        return None
      }
  }
  let mut end = text.length()
  let mut j = start
  while j < text.length() {
    // The next token boundary is a space followed by `word=`.
    if text.at(j).to_int() == 32 && j + 1 < text.length() {
      let mut k = j + 1
      let mut is_key = false
      while k < text.length() {
        let c = text.at(k).to_int()
        if c == 61 {
          is_key = true
          break
        }
        if c == 32 {
          break
        }
        k = k + 1
      }
      if is_key {
        end = j
        break
      }
    }
    j = j + 1
  }
  Some(slice_string(text, start, end))
}

///|
/// Find the first occurrence of `needle` in `s` (character/code-unit index).
fn find_substring(s : String, needle : String) -> Int32? {
  if needle.length() == 0 || needle.length() > s.length() {
    return None
  }
  let mut i = 0
  while i <= s.length() - needle.length() {
    let mut matched = true
    let mut j = 0
    while j < needle.length() {
      if s.at(i + j) != needle.at(j) {
        matched = false
        break
      }
      j = j + 1
    }
    if matched {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
/// Slice `s` by code-unit range (display only; retry keys/ids are ASCII-safe
/// paths, and an over-long value degrades to a truncated label).
fn slice_string(s : String, start : Int32, end : Int32) -> String {
  let mut out = ""
  let mut i = 0
  for c in s {
    if i >= start && i < end {
      out = out + c.to_string()
    }
    i = i + 1
  }
  out
}

// ---------------------------------------------------------------------------
// HumanProgressSink
// ---------------------------------------------------------------------------

///|
/// Milestone-line renderer implementing `@spi.ProgressSink` for the human
/// status channel. Stateful across one run (current phase, page totals and
/// the last page-duration samples feeding the ETA), constructed per run.
pub struct HumanProgressSink {
  status : (String) -> Unit
  clock : RunClock
  started_ms : Int64
  /// Current phase label (last `generate.phase.start` / `update.phase.start`).
  mut phase : String
  /// Total planned pages; 0 = unknown (no numeric ETA is ever shown).
  mut pages_total : Int32
  /// 1-based index of the page currently running (from `page.start` order).
  mut page_index : Int32
  /// Label of the page currently running (display-truncated at emit time).
  mut page_id : String
  /// Pages finished (done or failed) — the ETA sample denominator.
  mut pages_finished : Int32
  /// Last page-duration samples (ms), capped at 3.
  mut samples : Array[Int64]
  /// Wall time of the current page start (for `done in X.Xs`).
  mut page_started_ms : Int64
  /// Whether a `page.start` was seen for the currently running page.
  mut page_started : Bool
  /// Total eligible files reported by the index export (for `F/T`).
  mut files_total : Int32
}

///|
/// Maximum page-duration samples kept for the ETA average (plan §7.2: last 3).
const ETA_SAMPLE_WINDOW : Int32 = 3

///|
/// Upper display bound for one status line's page label.
const STATUS_LABEL_MAX : Int32 = 48

///|
pub fn HumanProgressSink::make(
  status : (String) -> Unit,
  clock : RunClock,
) -> HumanProgressSink {
  HumanProgressSink::{
    status,
    clock,
    started_ms: (clock.now_ms)(),
    phase: "",
    pages_total: 0,
    page_index: 0,
    page_id: "",
    pages_finished: 0,
    samples: [],
    page_started_ms: 0L,
    page_started: false,
    files_total: 0,
  }
}

///|
impl @spi.ProgressSink for HumanProgressSink with fn emit(
  self : HumanProgressSink,
  event : @spi.RunEvent,
) -> Result[Unit, @spi.SpiError] {
  let now = (self.clock.now_ms)()
  let elapsed = format_elapsed(now - self.started_ms)
  match event.kind() {
    "generate.phase.start" | "update.phase.start" =>
      match event.payload() {
        @spi.RunEventPayload::Stage(p) => {
          self.phase = p
          (self.status)("[" + p + "] started (elapsed " + elapsed + ")")
        }
        _ => ()
      }
    "generate.phase.done" | "update.phase.done" =>
      match event.payload() {
        @spi.RunEventPayload::Stage(p) =>
          (self.status)("[" + p + "] done (elapsed " + elapsed + ")")
        _ => ()
      }
    "generate.metric" | "update.metric" =>
      match event.payload() {
        @spi.RunEventPayload::Metric(name, value) =>
          self.on_metric(name, value, elapsed)
        _ => ()
      }
    "index.export.progress" =>
      match event.payload() {
        @spi.RunEventPayload::Metric(name, value) =>
          self.on_metric(name, value, elapsed)
        _ => ()
      }
    "index.export.start" =>
      (self.status)("[index] exporting index chunks (elapsed " + elapsed + ")")
    "index.export.done" =>
      (self.status)("[index] index export done (elapsed " + elapsed + ")")
    "page.start" | "update.page.start" =>
      match event.payload() {
        @spi.RunEventPayload::Text(id) => {
          self.page_index = self.page_index + 1
          self.page_id = id
          self.page_started_ms = now
          self.page_started = true
          (self.status)(self.page_line(":", elapsed, self.remaining_suffix()))
        }
        _ => ()
      }
    "page.done" | "update.page.done" =>
      match event.payload() {
        @spi.RunEventPayload::Text(id) => {
          let duration = if self.page_started {
            now - self.page_started_ms
          } else {
            0L
          }
          self.record_sample(duration)
          (self.status)(
            self.page_line(
              " done in " + format_seconds(duration),
              elapsed,
              self.remaining_suffix(),
            ),
          )
          if id != self.page_id {
            self.page_id = id
          }
          self.page_started = false
        }
        _ => ()
      }
    "page.failed" | "update.page.failed" =>
      match event.payload() {
        @spi.RunEventPayload::Text(id) => {
          let duration = if self.page_started {
            now - self.page_started_ms
          } else {
            0L
          }
          self.record_sample(duration)
          (self.status)(
            self.page_line(" failed", elapsed, self.remaining_suffix()),
          )
          if id != self.page_id {
            self.page_id = id
          }
          self.page_started = false
        }
        _ => ()
      }
    "model.retry" =>
      match event.payload() {
        @spi.RunEventPayload::Text(text) => {
          let page = match retry_kv(text, "page") {
            Some(v) => truncate_label(v, STATUS_LABEL_MAX)
            None => "?"
          }
          let attempt = match retry_kv(text, "attempt") {
            Some(v) => v
            None => "?"
          }
          let delay_ms = match retry_kv(text, "delay_ms") {
            Some(v) => parse_ms_label(v)
            None => "?"
          }
          let class = match retry_kv(text, "class") {
            Some(v) => v
            None => "?"
          }
          (self.status)(
            "[" +
            self.phase_label() +
            "] retry page " +
            page +
            " (attempt " +
            attempt +
            ", wait " +
            delay_ms +
            ", class=" +
            class +
            ", elapsed " +
            elapsed +
            ")",
          )
        }
        _ => ()
      }
    "model.failed" =>
      match event.payload() {
        @spi.RunEventPayload::Text(text) => {
          let page = match retry_kv(text, "page") {
            Some(v) => truncate_label(v, STATUS_LABEL_MAX)
            None => "?"
          }
          let attempt = match retry_kv(text, "attempt") {
            Some(v) => v
            None => "?"
          }
          let class = match retry_kv(text, "class") {
            Some(v) => v
            None => "?"
          }
          (self.status)(
            "[" +
            self.phase_label() +
            "] page failed: " +
            page +
            " (attempt " +
            attempt +
            ", class=" +
            class +
            ", elapsed " +
            elapsed +
            ")",
          )
        }
        _ => ()
      }
    // generate.start / update.start are covered by the CLI startup line;
    // sensitive.findings metrics are verbose/JSON-only and stay silent here.
    _ => ()
  }
  Ok(())
}

///|
fn HumanProgressSink::phase_label(self : HumanProgressSink) -> String {
  if self.phase.length() == 0 {
    "run"
  } else {
    self.phase
  }
}

///|
fn HumanProgressSink::on_metric(
  self : HumanProgressSink,
  name : String,
  value : Double,
  elapsed : String,
) -> Unit {
  let n : Int32 = if value >= 0.0 && value <= 2147483647.0 {
    value.to_int64().to_int()
  } else {
    0
  }
  match name {
    "pages_total" => {
      self.pages_total = n
      if n > 0 {
        (self.status)(
          "[plan] " + n.to_string() + " pages planned (elapsed " + elapsed + ")",
        )
      }
    }
    "eligible_files" =>
      (self.status)(
        "[snapshot] eligible files: " +
        n.to_string() +
        " (elapsed " +
        elapsed +
        ")",
      )
    "chunks_total" =>
      (self.status)(
        "[context] " + n.to_string() + " chunks ready (elapsed " + elapsed + ")",
      )
    "files_total" => self.files_total = n
    "files_done" => {
      let total_part = if self.files_total > 0 {
        "/" + self.files_total.to_string()
      } else {
        ""
      }
      (self.status)(
        "[index] exporting index chunks " +
        n.to_string() +
        total_part +
        " (elapsed " +
        elapsed +
        ")",
      )
    }
    // sensitive_findings_* metrics are intentionally silent on the human
    // channel (verbose gets one aggregate line at the end).
    _ => ()
  }
}

///|
/// Record one page wall-duration sample (success or failure — both cost the
/// same wall time) and keep the window bounded.
fn HumanProgressSink::record_sample(
  self : HumanProgressSink,
  ms : Int64,
) -> Unit {
  self.pages_finished = self.pages_finished + 1
  self.samples.push(ms)
  if self.samples.length() > ETA_SAMPLE_WINDOW {
    let drop = self.samples.length() - ETA_SAMPLE_WINDOW
    let mut i = 0
    let kept : Array[Int64] = []
    for s in self.samples {
      if i >= drop {
        kept.push(s)
      }
      i = i + 1
    }
    self.samples = kept
  }
}

///|
/// The remaining-suffix for a page line, following plan §7.2: no sample yet
/// means `remaining: estimating`; all pages finished means no suffix at all.
fn HumanProgressSink::remaining_suffix(self : HumanProgressSink) -> String {
  if self.pages_total <= 0 || self.samples.length() == 0 {
    return ", remaining: estimating"
  }
  let rest = self.pages_total - self.pages_finished
  if rest <= 0 {
    return ""
  }
  let mut sum : Int64 = 0L
  for s in self.samples {
    sum = sum + s
  }
  let avg = sum / self.samples.length().to_int64()
  ", remaining ~" + format_remaining(avg * rest.to_int64())
}

///|
/// `[phase] page k/N: <id><delta> (elapsed E, remaining R)` with the unknown
/// total omitted (never a fabricated N).
fn HumanProgressSink::page_line(
  self : HumanProgressSink,
  delta : String,
  elapsed : String,
  remaining : String,
) -> String {
  let total_part = if self.pages_total > 0 {
    "/" + self.pages_total.to_string()
  } else {
    ""
  }
  "[" +
  self.phase_label() +
  "] page " +
  self.page_index.to_string() +
  total_part +
  ": " +
  truncate_label(self.page_id, STATUS_LABEL_MAX) +
  delta +
  " (elapsed " +
  elapsed +
  remaining +
  ")"
}

///|
/// Render a `delay_ms` value as a human wait duration; a malformed value
/// degrades to the raw token (never a crash).
fn parse_ms_label(raw : String) -> String {
  match parse_int64(raw) {
    Ok(ms) => if ms >= 1000L { format_remaining(ms) } else { raw + "ms" }
    Err(_) => raw
  }
}

// ---------------------------------------------------------------------------
// Control assembly
// ---------------------------------------------------------------------------

///|
/// Build a RunControl that renders every progress event as a human milestone
/// line on the status channel (stderr in production). `--no-progress` keeps
/// the old silent `RecordingProgressSink` instead; `--json` uses
/// `JsonProgressSink` and never this sink.
pub fn make_human_control(
  status : (String) -> Unit,
  clock : RunClock,
) -> @session.RunControl[HumanProgressSink, @spi.FakeCancellationToken] {
  @session.RunControl::make(
    HumanProgressSink::make(status, clock),
    @spi.FakeCancellationToken::make(),
  )
}

///|
/// Test-only deterministic renderer: for each `(advance_ms, event)` step the
/// injected advance closure moves the fake clock first and then the event is
/// rendered. Returns the milestone lines (an executable package does not
/// export its trait impls to blackbox tests, so direct `sink.emit` is not
/// reachable from them).
pub fn human_sink_render_steps(
  clock : RunClock,
  advance : (Int64) -> Unit,
  steps : Array[(Int64, @spi.RunEvent)],
) -> Array[String] {
  let status : Array[String] = []
  let sink = HumanProgressSink::make(fn(s : String) { status.push(s) }, clock)
  for step in steps {
    let (delta_ms, event) = step
    if delta_ms > 0L {
      advance(delta_ms)
    }
    let _ = @spi.ProgressSink::emit(sink, event)
  }
  status
}

///|
/// Test-only entry for the human-channel e2e shape: an executable package does
/// not export its trait impls to blackbox tests, so this wrapper builds the
/// `FakeFileSystem`-based human control internally. The milestone lines go to
/// the SAME status channel as the runner's own startup/workspace/publish
/// lines (the caller's `io.status`), so a test reads one merged stream.
pub fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] run_generate_persist_human_fake(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  fs : FakeFileSystem,
  io : Stdio,
  clock : RunClock,
) -> CliOutcome {
  run_generate_persist_at_clocked(
    f,
    session,
    fs,
    io,
    make_human_control(fn(s : String) { (io.status)(s) }, clock),
    ".",
    Some(clock),
  )
}
