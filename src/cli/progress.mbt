///|
extern "c" fn mw_cli_now_ms() -> Int64 = "moonwiki_cli_now_ms"

///|
pub struct RunClock {
  now_ms : () -> Int64
}

///|
pub fn RunClock::real() -> RunClock {
  RunClock::{ now_ms: fn() { mw_cli_now_ms() }, }
}

///|
pub fn fake_clock(start : Int64) -> (RunClock, (Int64) -> Unit) {
  let t : Array[Int64] = [start]
  let clock = RunClock::{ now_ms: fn() { t[0] }, }
  let advance = fn(delta : Int64) { t[0] = t[0] + delta }
  (clock, advance)
}

///|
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
fn format_seconds(ms : Int64) -> String {
  let tenth = if ms < 0L { 0L } else { (ms + 50L) / 100L }
  let whole = tenth / 10L
  let frac = tenth % 10L
  whole.to_string() + "." + frac.to_string() + "s"
}

///|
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

///|
pub struct HumanProgressSink {
  status : (String) -> Unit
  clock : RunClock
  started_ms : Int64
  mut phase : String
  mut pages_total : Int32
  mut page_index : Int32
  mut page_id : String
  mut pages_finished : Int32
  mut samples : Array[Int64]
  mut page_started_ms : Int64
  mut page_started : Bool
  mut files_total : Int32
}

///|
const ETA_SAMPLE_WINDOW : Int32 = 3

///|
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
    _ => ()
  }
}

///|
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
fn parse_ms_label(raw : String) -> String {
  match parse_int64(raw) {
    Ok(ms) => if ms >= 1000L { format_remaining(ms) } else { raw + "ms" }
    Err(_) => raw
  }
}

///|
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
