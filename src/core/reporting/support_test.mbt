// Shared L0 fixtures for the blackbox reporting tests.
//
// Every fixture is built through the package's validated public constructors
// from in-memory literals. No file, network, clock, environment or random
// source is consulted. `abort` is used only on fixture branches that cannot be
// reached unless the package's own validation regresses.

///|
fn sample_snapshot() -> @model.Snapshot {
  match @model.sample_snapshot() {
    Ok(value) => value
    Err(e) => abort("fixture snapshot rejected: " + e.message())
  }
}

///|
fn local_snapshot() -> @model.Snapshot {
  match @model.sample_snapshot_local() {
    Ok(value) => value
    Err(e) => abort("fixture local snapshot rejected: " + e.message())
  }
}

///|
fn path(text : String) -> @model.RepoPath {
  match @model.RepoPath::parse(text) {
    Ok(value) => value
    Err(e) => abort("fixture path rejected: " + e.message())
  }
}

///|
fn skip(text : String, reason : String) -> @reporting.CoverageSkip {
  match @reporting.CoverageSkip::make(path(text), reason) {
    Ok(value) => value
    Err(e) => abort("fixture skip rejected: " + e.message())
  }
}

///|
fn item(
  category : @reporting.ValidationCategory,
  severity : @reporting.ValidationSeverity,
  code : String,
  count : Int32,
) -> @reporting.ValidationItem {
  match @reporting.ValidationItem::make(category, severity, code, count) {
    Ok(value) => value
    Err(e) => abort("fixture validation item rejected: " + e.message())
  }
}

///|
fn phase(name : String, millis : Int64) -> @reporting.PhaseTiming {
  match @reporting.PhaseTiming::make(name, millis) {
    Ok(value) => value
    Err(e) => abort("fixture phase rejected: " + e.message())
  }
}

///|
fn default_pages() -> @reporting.PageReport {
  match
    @reporting.PageReport::make(
      ["modules/auth", "00-overview"],
      ["modules/auth"],
      [],
    ) {
    Ok(value) => value
    Err(e) => abort("fixture pages rejected: " + e.message())
  }
}

///|
fn empty_usage() -> @reporting.Usage {
  @reporting.Usage::zero()
}

///|
fn input_with(
  generated_at? : String,
  run_id? : String,
  pages? : @reporting.PageReport,
  phases? : Array[@reporting.PhaseTiming],
  usage? : @reporting.Usage,
  validation? : @reporting.ValidationSummary,
  coverage? : @reporting.CoverageInput,
  warnings? : Array[String],
  errors? : Array[String],
  cost_capped? : Bool,
  partial? : Bool,
) -> @reporting.ReportInput {
  let generated_at = match generated_at {
    Some(value) => value
    None => "2026-01-01T00:00:00Z"
  }
  let run_id = match run_id {
    Some(value) => value
    None => "run-1"
  }
  let pages = match pages {
    Some(value) => value
    None => default_pages()
  }
  let phases = match phases {
    Some(value) => value
    None => []
  }
  let usage = match usage {
    Some(value) => value
    None => empty_usage()
  }
  let validation = match validation {
    Some(value) => value
    None => @reporting.ValidationSummary::empty()
  }
  let coverage = match coverage {
    Some(value) => value
    None => @reporting.CoverageInput::empty()
  }
  let warnings = match warnings {
    Some(value) => value
    None => []
  }
  let errors = match errors {
    Some(value) => value
    None => []
  }
  let cost_capped = match cost_capped {
    Some(value) => value
    None => false
  }
  let partial = match partial {
    Some(value) => value
    None => false
  }
  match
    @reporting.ReportInput::make(
      "moonwiki 0.1.0", "gpt-test", "fake-provider", "zh", generated_at, run_id,
      pages, phases, usage, validation, coverage, warnings, errors, cost_capped,
      partial,
    ) {
    Ok(value) => value
    Err(e) => abort("fixture report input rejected: " + e.message())
  }
}

///|
fn base_input() -> @reporting.ReportInput {
  input_with()
}

///|
fn report_of(input : @reporting.ReportInput) -> @reporting.Report {
  match @reporting.Report::make(input, sample_snapshot()) {
    Ok(value) => value
    Err(e) => abort("fixture report rejected: " + e.message())
  }
}

///|
fn report_on(
  input : @reporting.ReportInput,
  snapshot : @model.Snapshot,
) -> @reporting.Report {
  match @reporting.Report::make(input, snapshot) {
    Ok(value) => value
    Err(e) => abort("fixture report rejected: " + e.message())
  }
}

///|
fn base_report() -> @reporting.Report {
  report_of(base_input())
}

///|
/// Byte offset of `needle` in `text`, or `-1`.
fn index_of(text : String, needle : String) -> Int32 {
  match text.find(needle) {
    Some(value) => value
    None => -1
  }
}
