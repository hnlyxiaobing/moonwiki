///|
pub const REPORT_SCHEMA_VERSION : Int32 = 1

///|
#derive(Eq, Debug)
pub struct PhaseTiming {
  phase : String
  millis : Int64
}

///|
pub fn PhaseTiming::make(
  phase : String,
  millis : Int64,
) -> Result[PhaseTiming, ReportingError] {
  match require_text(phase, "phase") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if millis < 0L {
    return Err(NegativeValue("phase.millis"))
  }
  Ok(PhaseTiming::{ phase, millis, })
}

///|
pub fn PhaseTiming::phase(self : PhaseTiming) -> String {
  self.phase
}

///|
pub fn PhaseTiming::millis(self : PhaseTiming) -> Int64 {
  self.millis
}

///|
#derive(Eq, Debug)
pub struct Usage {
  input_tokens : Int64
  output_tokens : Int64
  estimated_cost_micros : Int64
}

///|
pub fn Usage::make(
  input_tokens : Int64,
  output_tokens : Int64,
  estimated_cost_micros : Int64,
) -> Result[Usage, ReportingError] {
  if input_tokens < 0L {
    return Err(NegativeValue("usage.input_tokens"))
  }
  if output_tokens < 0L {
    return Err(NegativeValue("usage.output_tokens"))
  }
  if estimated_cost_micros < 0L {
    return Err(NegativeValue("usage.estimated_cost_micros"))
  }
  Ok(Usage::{ input_tokens, output_tokens, estimated_cost_micros, })
}

///|
pub fn Usage::zero() -> Usage {
  Usage::{ input_tokens: 0L, output_tokens: 0L, estimated_cost_micros: 0L, }
}

///|
pub fn Usage::input_tokens(self : Usage) -> Int64 {
  self.input_tokens
}

///|
pub fn Usage::output_tokens(self : Usage) -> Int64 {
  self.output_tokens
}

///|
pub fn Usage::estimated_cost_micros(self : Usage) -> Int64 {
  self.estimated_cost_micros
}

///|
#derive(Eq, Debug)
pub struct UsageAccounting {
  committed_tokens : Int64
  committed_cost_cents : Int64
  estimated_cost_micros : Int64
  unknown_attempts : Int64
  unknown_reserved_tokens : Int64
  unknown_reserved_cost_cents : Int64
  complete : Bool
  cost_status : String
}

///|
pub fn UsageAccounting::make(
  committed_tokens : Int64,
  committed_cost_cents : Int64,
  estimated_cost_micros : Int64,
  unknown_attempts : Int64,
  unknown_reserved_tokens : Int64,
  unknown_reserved_cost_cents : Int64,
  price_table_applied : Bool,
) -> Result[UsageAccounting, ReportingError] {
  if committed_tokens < 0L {
    return Err(NegativeValue("usage_accounting.committed_tokens"))
  }
  if committed_cost_cents < 0L {
    return Err(NegativeValue("usage_accounting.committed_cost_cents"))
  }
  if estimated_cost_micros < 0L {
    return Err(NegativeValue("usage_accounting.estimated_cost_micros"))
  }
  if unknown_attempts < 0L {
    return Err(NegativeValue("usage_accounting.unknown_attempts"))
  }
  if unknown_reserved_tokens < 0L {
    return Err(NegativeValue("usage_accounting.unknown_reserved_tokens"))
  }
  if unknown_reserved_cost_cents < 0L {
    return Err(NegativeValue("usage_accounting.unknown_reserved_cost_cents"))
  }
  let complete = unknown_attempts == 0L
  let cost_status = if unknown_attempts > 0L {
    "unknown"
  } else if price_table_applied {
    "estimated"
  } else {
    "committed"
  }
  Ok(UsageAccounting::{
    committed_tokens,
    committed_cost_cents,
    estimated_cost_micros,
    unknown_attempts,
    unknown_reserved_tokens,
    unknown_reserved_cost_cents,
    complete,
    cost_status,
  })
}

///|
pub fn UsageAccounting::zero() -> UsageAccounting {
  UsageAccounting::{
    committed_tokens: 0L,
    committed_cost_cents: 0L,
    estimated_cost_micros: 0L,
    unknown_attempts: 0L,
    unknown_reserved_tokens: 0L,
    unknown_reserved_cost_cents: 0L,
    complete: true,
    cost_status: "committed",
  }
}

///|
pub fn UsageAccounting::committed_tokens(self : UsageAccounting) -> Int64 {
  self.committed_tokens
}

///|
pub fn UsageAccounting::committed_cost_cents(self : UsageAccounting) -> Int64 {
  self.committed_cost_cents
}

///|
pub fn UsageAccounting::estimated_cost_micros(self : UsageAccounting) -> Int64 {
  self.estimated_cost_micros
}

///|
pub fn UsageAccounting::unknown_attempts(self : UsageAccounting) -> Int64 {
  self.unknown_attempts
}

///|
pub fn UsageAccounting::unknown_reserved_tokens(
  self : UsageAccounting,
) -> Int64 {
  self.unknown_reserved_tokens
}

///|
pub fn UsageAccounting::unknown_reserved_cost_cents(
  self : UsageAccounting,
) -> Int64 {
  self.unknown_reserved_cost_cents
}

///|
pub fn UsageAccounting::complete(self : UsageAccounting) -> Bool {
  self.complete
}

///|
pub fn UsageAccounting::cost_status(self : UsageAccounting) -> String {
  self.cost_status
}

///|
pub const SENSITIVE_SCAN_POLICY : String = "redact_except_private_key_skip"

///|
#derive(Eq, Debug)
pub struct SensitiveScanSummary {
  total : Int32
  by_kind : Array[(String, Int32)]
  info : Int32
  warn : Int32
  files : Array[SensitiveFileAggregate]
}

///|
pub fn sensitive_kind_severity_label(kind_label : String) -> String {
  if kind_label == "private_key_block" || kind_label == "access_token" {
    "warn"
  } else {
    "info"
  }
}

///|
#derive(Eq, Debug)
pub struct SensitiveFileAggregate {
  path_label : String
  count : Int32
  severity : String
  kinds : Array[(String, Int32)]
}

///|
pub fn SensitiveFileAggregate::make(
  path_label : String,
  count : Int32,
  severity : String,
  kinds : Array[(String, Int32)],
) -> Result[SensitiveFileAggregate, ReportingError] {
  match require_optional_line(path_label, "sensitive_scan.files.path") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if count < 0 {
    return Err(NegativeValue("sensitive_scan.files.count"))
  }
  if severity != "info" && severity != "warn" {
    return Err(InvalidText("sensitive_scan.files.severity"))
  }
  let normalized : Array[(String, Int32)] = []
  for pair in kinds {
    let (label, kind_count) = pair
    match require_text(label, "sensitive_scan.files.kinds") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    if kind_count < 0 {
      return Err(NegativeValue("sensitive_scan.files.kinds count"))
    }
    let last = normalized.length() - 1
    if last >= 0 && normalized[last].0 == label {
      return Err(InvalidText("sensitive_scan.files.kinds duplicate label"))
    }
    normalized.push((label, kind_count))
  }
  normalized.sort_by(fn(a, b) { a.0.lexical_compare(b.0) })
  let mut sum : Int32 = 0
  for pair in normalized {
    sum = sum + pair.1
  }
  if sum != count {
    return Err(InvalidText("sensitive_scan.files kinds do not sum to count"))
  }
  Ok(SensitiveFileAggregate::{ path_label, count, severity, kinds: normalized, })
}

///|
pub fn SensitiveFileAggregate::path_label(
  self : SensitiveFileAggregate,
) -> String {
  self.path_label
}

///|
pub fn SensitiveFileAggregate::count(self : SensitiveFileAggregate) -> Int32 {
  self.count
}

///|
pub fn SensitiveFileAggregate::severity(
  self : SensitiveFileAggregate,
) -> String {
  self.severity
}

///|
pub fn SensitiveFileAggregate::kinds(
  self : SensitiveFileAggregate,
) -> Array[(String, Int32)] {
  self.kinds.copy()
}

///|
pub fn SensitiveScanSummary::make(
  total : Int32,
  by_kind : Array[(String, Int32)],
) -> Result[SensitiveScanSummary, ReportingError] {
  if total < 0 {
    return Err(NegativeValue("sensitive_scan.findings"))
  }
  let normalized : Array[(String, Int32)] = []
  for pair in by_kind {
    let (label, count) = pair
    match require_text(label, "sensitive_scan.by_kind") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    if count < 0 {
      return Err(NegativeValue("sensitive_scan.by_kind count"))
    }
    let last = normalized.length() - 1
    if last >= 0 && normalized[last].0 == label {
      return Err(InvalidText("sensitive_scan.by_kind duplicate label"))
    }
    normalized.push((label, count))
  }
  normalized.sort_by(fn(a, b) { a.0.lexical_compare(b.0) })
  let mut sum : Int32 = 0
  let mut info_count : Int32 = 0
  let mut warn_count : Int32 = 0
  for pair in normalized {
    sum = sum + pair.1
    if sensitive_kind_severity_label(pair.0) == "warn" {
      warn_count = warn_count + pair.1
    } else {
      info_count = info_count + pair.1
    }
  }
  if sum != total {
    return Err(InvalidText("sensitive_scan counts do not sum to findings"))
  }
  Ok(SensitiveScanSummary::{
    total,
    by_kind: normalized,
    info: info_count,
    warn: warn_count,
    files: [],
  })
}

///|
pub fn SensitiveScanSummary::with_files(
  self : SensitiveScanSummary,
  files : Array[SensitiveFileAggregate],
) -> Result[SensitiveScanSummary, ReportingError] {
  let sorted = files.copy()
  sorted.sort_by(fn(a, b) { a.path_label.lexical_compare(b.path_label) })
  let unique : Array[SensitiveFileAggregate] = []
  let mut sum : Int32 = 0
  for entry in sorted {
    let last = unique.length() - 1
    if last >= 0 && unique[last].path_label == entry.path_label {
      return Err(InvalidText("sensitive_scan.files duplicate path"))
    }
    unique.push(entry)
    sum = sum + entry.count
  }
  if sum != self.total {
    return Err(
      InvalidText("sensitive_scan.files counts do not sum to findings"),
    )
  }
  Ok({ ..self, files: unique, })
}

///|
pub fn SensitiveScanSummary::zero() -> SensitiveScanSummary {
  SensitiveScanSummary::{ total: 0, by_kind: [], info: 0, warn: 0, files: [], }
}

///|
pub fn SensitiveScanSummary::total(self : SensitiveScanSummary) -> Int32 {
  self.total
}

///|
pub fn SensitiveScanSummary::warn_count(self : SensitiveScanSummary) -> Int32 {
  self.warn
}

///|
pub fn SensitiveScanSummary::info_count(self : SensitiveScanSummary) -> Int32 {
  self.info
}

///|
pub fn SensitiveScanSummary::files(
  self : SensitiveScanSummary,
) -> Array[SensitiveFileAggregate] {
  self.files.copy()
}

///|
pub fn SensitiveScanSummary::by_kind(
  self : SensitiveScanSummary,
) -> ArrayView[(String, Int32)] {
  self.by_kind[:]
}

///|
fn sensitive_scan_json(summary : SensitiveScanSummary?) -> String {
  match summary {
    None => "null"
    Some(value) => {
      let mut out = "{\"policy\":" + json_string(SENSITIVE_SCAN_POLICY)
      out = out + ",\"findings\":" + value.total.to_string()
      out = out + ",\"by_kind\":{"
      let mut first = true
      for pair in value.by_kind {
        if !first {
          out = out + ","
        }
        first = false
        out = out + json_string(pair.0) + ":" + pair.1.to_string()
      }
      out = out + "},\"severity\":{\"info\":" + value.info.to_string()
      out = out + ",\"warn\":" + value.warn.to_string() + "},\"files\":["
      first = true
      for entry in value.files {
        if !first {
          out = out + ","
        }
        first = false
        out = out +
          "{\"path\":" +
          json_string(entry.path_label) +
          ",\"count\":" +
          entry.count.to_string() +
          ",\"severity\":" +
          json_string(entry.severity) +
          ",\"kinds\":{"
        let mut kfirst = true
        for pair in entry.kinds {
          if !kfirst {
            out = out + ","
          }
          kfirst = false
          out = out + json_string(pair.0) + ":" + pair.1.to_string()
        }
        out = out + "}}"
      }
      out + "]}"
    }
  }
}

///|
#derive(Eq, Debug)
pub struct PricingProvenance {
  source : String
  updated_at : String
}

///|
pub fn PricingProvenance::make(
  source : String,
  updated_at : String,
) -> Result[PricingProvenance, ReportingError] {
  match require_text(source, "pricing.source") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match require_optional_line(updated_at, "pricing.updated_at") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(PricingProvenance::{ source, updated_at, })
}

///|
pub fn PricingProvenance::source(self : PricingProvenance) -> String {
  self.source
}

///|
pub fn PricingProvenance::updated_at(self : PricingProvenance) -> String {
  self.updated_at
}

///|
#derive(Eq, Debug)
pub(all) enum PageOutcomeStatus {
  Generated
  Preserved
  Manual
  Pending
  Failed
}

///|
pub fn PageOutcomeStatus::token(self : PageOutcomeStatus) -> String {
  match self {
    Generated => "generated"
    Preserved => "preserved"
    Manual => "manual"
    Pending => "pending"
    Failed => "failed"
  }
}

///|
#derive(Eq, Debug)
pub struct PageOutcome {
  page_id : String
  status : PageOutcomeStatus
}

///|
pub fn PageOutcome::make(
  page_id : String,
  status : PageOutcomeStatus,
) -> Result[PageOutcome, ReportingError] {
  match require_text(page_id, "pages.page_outcomes.page_id") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if !is_page_id_shape(page_id) {
    return Err(InvalidPageId(page_id))
  }
  Ok(PageOutcome::{ page_id, status, })
}

///|
pub fn PageOutcome::page_id(self : PageOutcome) -> String {
  self.page_id
}

///|
pub fn PageOutcome::status(self : PageOutcome) -> PageOutcomeStatus {
  self.status
}

///|
#derive(Eq, Debug)
pub struct PageEvidence {
  page_id : String
  evidence_ids : Array[String]
  top_k : Int32
  budget_chars : Int32
}

///|
pub fn PageEvidence::make(
  page_id : String,
  evidence_ids : Array[String],
) -> Result[PageEvidence, ReportingError] {
  match require_text(page_id, "pages.evidence.page_id") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if !is_page_id_shape(page_id) {
    return Err(InvalidPageId(page_id))
  }
  for id in evidence_ids {
    match require_text(id, "pages.evidence.evidence_ids") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(PageEvidence::{
    page_id,
    evidence_ids: sort_and_dedupe(evidence_ids),
    top_k: 0,
    budget_chars: 0,
  })
}

///|
pub fn PageEvidence::with_budget(
  self : PageEvidence,
  top_k : Int32,
  budget_chars : Int32,
) -> Result[PageEvidence, ReportingError] {
  if top_k <= 0 {
    return Err(NegativeValue("pages.evidence.top_k"))
  }
  if budget_chars <= 0 {
    return Err(NegativeValue("pages.evidence.budget_chars"))
  }
  Ok({ ..self, top_k, budget_chars, })
}

///|
pub fn PageEvidence::top_k(self : PageEvidence) -> Int32 {
  self.top_k
}

///|
pub fn PageEvidence::budget_chars(self : PageEvidence) -> Int32 {
  self.budget_chars
}

///|
pub fn PageEvidence::page_id(self : PageEvidence) -> String {
  self.page_id
}

///|
pub fn PageEvidence::evidence_ids(self : PageEvidence) -> ArrayView[String] {
  self.evidence_ids.clamped_view()
}

///|
#derive(Eq, Debug)
pub struct PageReport {
  planned : Array[String]
  written : Array[String]
  failed : Array[String]
  page_outcomes : Array[PageOutcome]
  evidence : Array[PageEvidence]
  manual_edit_preserved : Array[String]
  slot_fallback : Array[String]
}

///|
pub fn PageReport::make(
  planned : Array[String],
  written : Array[String],
  failed : Array[String],
) -> Result[PageReport, ReportingError] {
  let planned = match normalize_page_ids(planned, "pages.planned") {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  let written = match normalize_page_ids(written, "pages.written") {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  let failed = match normalize_page_ids(failed, "pages.failed") {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  for page in written {
    if contains_name(failed, page) {
      return Err(PageStatusConflict(page))
    }
  }
  Ok(PageReport::{
    planned,
    written,
    failed,
    page_outcomes: [],
    evidence: [],
    manual_edit_preserved: [],
    slot_fallback: [],
  })
}

///|
pub fn PageReport::planned(self : PageReport) -> ArrayView[String] {
  self.planned.clamped_view()
}

///|
pub fn PageReport::written(self : PageReport) -> ArrayView[String] {
  self.written.clamped_view()
}

///|
pub fn PageReport::failed(self : PageReport) -> ArrayView[String] {
  self.failed.clamped_view()
}

///|
pub fn PageReport::page_outcomes(self : PageReport) -> ArrayView[PageOutcome] {
  self.page_outcomes[:]
}

///|
pub fn PageReport::evidence(self : PageReport) -> ArrayView[PageEvidence] {
  self.evidence.clamped_view()
}

///|
pub fn PageReport::manual_edit_preserved(
  self : PageReport,
) -> ArrayView[String] {
  self.manual_edit_preserved.clamped_view()
}

///|
pub fn PageReport::slot_fallback(self : PageReport) -> ArrayView[String] {
  self.slot_fallback.clamped_view()
}

///|
pub fn PageReport::with_slot_fallback(
  self : PageReport,
  ids : Array[String],
) -> Result[PageReport, ReportingError] {
  let normalized = match normalize_page_ids(ids, "pages.slot_fallback") {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  Ok({ ..self, slot_fallback: normalized, })
}

///|
pub fn PageReport::with_manual_edit_preserved(
  self : PageReport,
  ids : Array[String],
) -> Result[PageReport, ReportingError] {
  let normalized = match
    normalize_page_ids(ids, "pages.manual_edit_preserved") {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  Ok({ ..self, manual_edit_preserved: normalized, })
}

///|
pub fn PageReport::with_page_evidence(
  self : PageReport,
  entries : Array[PageEvidence],
) -> Result[PageReport, ReportingError] {
  let sorted = entries.copy()
  sorted.sort_by(fn(a, b) { a.page_id.lexical_compare(b.page_id) })
  let unique : Array[PageEvidence] = []
  for entry in sorted {
    let last = unique.length() - 1
    if last >= 0 && unique[last].page_id == entry.page_id {
      return Err(DuplicatePageOutcome(entry.page_id))
    }
    unique.push(entry)
  }
  Ok({ ..self, evidence: unique, })
}

///|
pub fn PageReport::with_page_outcomes(
  self : PageReport,
  outcomes : Array[PageOutcome],
) -> Result[PageReport, ReportingError] {
  let normalized = match normalize_page_outcomes(outcomes) {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  Ok({ ..self, page_outcomes: normalized, })
}

///|
#derive(Eq, Debug)
pub struct EditorialPlanningSummary {
  mode : String
  outcome : String
  prompt_version : String
  structure_key : String
  proposal_hash : String
  candidate_count : Int32
  prompt_unit_count : Int32
  selected_count : Int32
  merged_count : Int32
  omitted_count : Int32
  rejected_count : Int32
  fallback_reason : String?
  suggested_page_count : Int32?
  planner_input_tokens : Int64
  planner_output_tokens : Int64
}

///|
pub fn EditorialPlanningSummary::make(
  mode : String,
  outcome : String,
  prompt_version : String,
  structure_key : String,
  proposal_hash : String,
  candidate_count : Int32,
  prompt_unit_count : Int32,
  selected_count : Int32,
  merged_count : Int32,
  omitted_count : Int32,
  rejected_count : Int32,
  fallback_reason : String?,
  suggested_page_count : Int32?,
  planner_input_tokens : Int64,
  planner_output_tokens : Int64,
) -> Result[EditorialPlanningSummary, ReportingError] {
  match require_text(mode, "editorial_planning.mode") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match
    require_optional_line(prompt_version, "editorial_planning.prompt_version") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match
    require_optional_line(structure_key, "editorial_planning.structure_key") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match
    require_optional_line(proposal_hash, "editorial_planning.proposal_hash") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if outcome != "accepted" &&
    outcome != "fallback" &&
    outcome != "reused" &&
    outcome != "skipped" {
    return Err(InvalidText("editorial_planning.outcome"))
  }
  if candidate_count < 0 {
    return Err(NegativeValue("editorial_planning.candidate_count"))
  }
  if prompt_unit_count < 0 {
    return Err(NegativeValue("editorial_planning.prompt_unit_count"))
  }
  if selected_count < 0 {
    return Err(NegativeValue("editorial_planning.selected_count"))
  }
  if merged_count < 0 {
    return Err(NegativeValue("editorial_planning.merged_count"))
  }
  if omitted_count < 0 {
    return Err(NegativeValue("editorial_planning.omitted_count"))
  }
  if rejected_count < 0 {
    return Err(NegativeValue("editorial_planning.rejected_count"))
  }
  if planner_input_tokens < 0L {
    return Err(NegativeValue("editorial_planning.planner_input_tokens"))
  }
  if planner_output_tokens < 0L {
    return Err(NegativeValue("editorial_planning.planner_output_tokens"))
  }
  match fallback_reason {
    Some(reason) =>
      match require_text(reason, "editorial_planning.fallback_reason") {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    None => ()
  }
  match suggested_page_count {
    Some(value) =>
      if value < 0 {
        return Err(NegativeValue("editorial_planning.suggested_page_count"))
      }
    None => ()
  }
  Ok(EditorialPlanningSummary::{
    mode,
    outcome,
    prompt_version,
    structure_key,
    proposal_hash,
    candidate_count,
    prompt_unit_count,
    selected_count,
    merged_count,
    omitted_count,
    rejected_count,
    fallback_reason,
    suggested_page_count,
    planner_input_tokens,
    planner_output_tokens,
  })
}

///|
pub fn EditorialPlanningSummary::mode(
  self : EditorialPlanningSummary,
) -> String {
  self.mode
}

///|
pub fn EditorialPlanningSummary::outcome(
  self : EditorialPlanningSummary,
) -> String {
  self.outcome
}

///|
pub fn EditorialPlanningSummary::prompt_version(
  self : EditorialPlanningSummary,
) -> String {
  self.prompt_version
}

///|
pub fn EditorialPlanningSummary::structure_key(
  self : EditorialPlanningSummary,
) -> String {
  self.structure_key
}

///|
pub fn EditorialPlanningSummary::proposal_hash(
  self : EditorialPlanningSummary,
) -> String {
  self.proposal_hash
}

///|
pub fn EditorialPlanningSummary::candidate_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.candidate_count
}

///|
pub fn EditorialPlanningSummary::prompt_unit_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.prompt_unit_count
}

///|
pub fn EditorialPlanningSummary::selected_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.selected_count
}

///|
pub fn EditorialPlanningSummary::merged_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.merged_count
}

///|
pub fn EditorialPlanningSummary::omitted_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.omitted_count
}

///|
pub fn EditorialPlanningSummary::rejected_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.rejected_count
}

///|
pub fn EditorialPlanningSummary::fallback_reason(
  self : EditorialPlanningSummary,
) -> String? {
  self.fallback_reason
}

///|
pub fn EditorialPlanningSummary::suggested_page_count(
  self : EditorialPlanningSummary,
) -> Int32? {
  self.suggested_page_count
}

///|
pub fn EditorialPlanningSummary::planner_input_tokens(
  self : EditorialPlanningSummary,
) -> Int64 {
  self.planner_input_tokens
}

///|
pub fn EditorialPlanningSummary::planner_output_tokens(
  self : EditorialPlanningSummary,
) -> Int64 {
  self.planner_output_tokens
}

///|
#derive(Eq, Debug)
pub struct ReportInput {
  tool_version : String
  model : String
  provider : String
  language : String
  generated_at : String
  run_id : String
  pages : PageReport
  phases : Array[PhaseTiming]
  usage : Usage
  validation : ValidationSummary
  coverage : CoverageInput
  warnings : Array[String]
  errors : Array[String]
  cost_capped : Bool
  partial : Bool
  pricing : PricingProvenance?
  sensitive_scan : SensitiveScanSummary?
  package_visibility : PackageVisibilitySummary?
  citation_quality : CitationQualitySummary?
  symbols : SymbolSummary?
  legacy_layout_detected : Bool
  scope_contracted : Bool
  deep_packages : Array[String]
  thin_packages : Array[String]
  listed_packages : Array[String]
  usage_accounting : UsageAccounting?
  editorial_planning : EditorialPlanningSummary?
  generation : GenerationSummary?
  reasoning_diagnostics : ReasoningDiagnosticsSummary?
}

///|
pub fn ReportInput::make(
  tool_version : String,
  model : String,
  provider : String,
  language : String,
  generated_at : String,
  run_id : String,
  pages : PageReport,
  phases : Array[PhaseTiming],
  usage : Usage,
  validation : ValidationSummary,
  coverage : CoverageInput,
  warnings : Array[String],
  errors : Array[String],
  cost_capped : Bool,
  partial : Bool,
) -> Result[ReportInput, ReportingError] {
  match require_text(tool_version, "tool_version") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match require_text(model, "model") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match require_text(provider, "provider") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match require_text(language, "language") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match require_optional_line(generated_at, "generated_at") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match require_optional_line(run_id, "run_id") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let phases = match normalize_phases(phases) {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  Ok(ReportInput::{
    tool_version,
    model,
    provider,
    language,
    generated_at,
    run_id,
    pages,
    phases,
    usage,
    validation,
    coverage,
    warnings: normalize_messages(warnings),
    errors: normalize_messages(errors),
    cost_capped,
    partial,
    pricing: None,
    sensitive_scan: None,
    package_visibility: None,
    citation_quality: None,
    symbols: None,
    legacy_layout_detected: false,
    scope_contracted: false,
    deep_packages: [],
    thin_packages: [],
    listed_packages: [],
    usage_accounting: None,
    editorial_planning: None,
    generation: None,
    reasoning_diagnostics: None,
  })
}

///|
pub fn ReportInput::with_pricing(
  self : ReportInput,
  provenance : PricingProvenance,
) -> ReportInput {
  { ..self, pricing: Some(provenance), }
}

///|
pub fn ReportInput::with_sensitive_scan(
  self : ReportInput,
  summary : SensitiveScanSummary,
) -> ReportInput {
  { ..self, sensitive_scan: Some(summary), }
}

///|
pub fn ReportInput::with_package_visibility(
  self : ReportInput,
  summary : PackageVisibilitySummary,
) -> ReportInput {
  { ..self, package_visibility: Some(summary), }
}

///|
pub fn ReportInput::with_citation_quality(
  self : ReportInput,
  summary : CitationQualitySummary,
) -> ReportInput {
  { ..self, citation_quality: Some(summary), }
}

///|
pub fn ReportInput::with_symbols(
  self : ReportInput,
  summary : SymbolSummary,
) -> ReportInput {
  { ..self, symbols: Some(summary), }
}

///|
pub fn ReportInput::with_legacy_layout_detected(
  self : ReportInput,
  detected : Bool,
) -> ReportInput {
  { ..self, legacy_layout_detected: detected, }
}

///|
pub fn ReportInput::with_scope_summary(
  self : ReportInput,
  scope_contracted : Bool,
  deep_packages : Array[String],
  thin_packages : Array[String],
  listed_packages : Array[String],
) -> ReportInput {
  {
    ..self,
    scope_contracted,
    deep_packages: sort_and_dedupe(deep_packages),
    thin_packages: sort_and_dedupe(thin_packages),
    listed_packages: sort_and_dedupe(listed_packages),
  }
}

///|
pub fn ReportInput::with_usage_accounting(
  self : ReportInput,
  accounting : UsageAccounting,
) -> ReportInput {
  { ..self, usage_accounting: Some(accounting), }
}

///|
pub fn ReportInput::with_editorial_planning(
  self : ReportInput,
  summary : EditorialPlanningSummary,
) -> ReportInput {
  { ..self, editorial_planning: Some(summary), }
}

///|
pub fn ReportInput::with_generation(
  self : ReportInput,
  summary : GenerationSummary,
) -> ReportInput {
  { ..self, generation: Some(summary), }
}

///|
pub fn ReportInput::with_reasoning_diagnostics(
  self : ReportInput,
  summary : ReasoningDiagnosticsSummary,
) -> ReportInput {
  { ..self, reasoning_diagnostics: Some(summary), }
}

///|
#derive(Eq, Debug)
pub struct Report {
  schema_version : Int32
  input : ReportInput
  commit : String?
  commit_reason : String?
  snapshot_id : String
  coverage : CoverageSummary
  report_hash : String
}

///|
pub fn Report::make(
  input : ReportInput,
  snapshot : @model.Snapshot,
) -> Result[Report, ReportingError] {
  let coverage = match CoverageSummary::from_input(snapshot, input.coverage) {
    Ok(summary) => summary
    Err(e) => return Err(e)
  }
  let commit = snapshot.commit()
  let commit_reason = snapshot_commit_reason(snapshot)
  let snapshot_id = snapshot.snapshot_id()
  let report_hash = stable_hash(
    hash_payload(input, commit, commit_reason, snapshot_id, coverage),
  )
  Ok(Report::{
    schema_version: REPORT_SCHEMA_VERSION,
    commit,
    commit_reason,
    snapshot_id,
    input,
    coverage,
    report_hash,
  })
}

///|
pub fn Report::with_legacy_layout_detected(
  self : Report,
  detected : Bool,
) -> Report {
  let input = { ..self.input, legacy_layout_detected: detected, }
  let report_hash = stable_hash(
    hash_payload(
      input,
      self.commit,
      self.commit_reason,
      self.snapshot_id,
      self.coverage,
    ),
  )
  { ..self, input, report_hash, }
}

///|
pub fn Report::legacy_layout_detected(self : Report) -> Bool {
  self.input.legacy_layout_detected
}

///|
pub fn Report::scope_contracted(self : Report) -> Bool {
  self.input.scope_contracted
}

///|
pub fn Report::deep_packages(self : Report) -> Array[String] {
  self.input.deep_packages.copy()
}

///|
pub fn Report::thin_packages(self : Report) -> Array[String] {
  self.input.thin_packages.copy()
}

///|
pub fn Report::listed_packages(self : Report) -> Array[String] {
  self.input.listed_packages.copy()
}

///|
pub fn Report::schema_version(self : Report) -> Int32 {
  self.schema_version
}

///|
pub fn Report::tool_version(self : Report) -> String {
  self.input.tool_version
}

///|
pub fn Report::model(self : Report) -> String {
  self.input.model
}

///|
pub fn Report::provider(self : Report) -> String {
  self.input.provider
}

///|
pub fn Report::language(self : Report) -> String {
  self.input.language
}

///|
pub fn Report::generated_at(self : Report) -> String {
  self.input.generated_at
}

///|
pub fn Report::run_id(self : Report) -> String {
  self.input.run_id
}

///|
pub fn Report::commit(self : Report) -> String? {
  self.commit
}

///|
pub fn Report::commit_reason(self : Report) -> String? {
  self.commit_reason
}

///|
pub fn Report::snapshot_id(self : Report) -> String {
  self.snapshot_id
}

///|
pub fn Report::pages(self : Report) -> PageReport {
  self.input.pages
}

///|
pub fn Report::phases(self : Report) -> ArrayView[PhaseTiming] {
  self.input.phases.clamped_view()
}

///|
pub fn Report::usage(self : Report) -> Usage {
  self.input.usage
}

///|
pub fn Report::validation(self : Report) -> ValidationSummary {
  self.input.validation
}

///|
pub fn Report::coverage(self : Report) -> CoverageSummary {
  self.coverage
}

///|
pub fn Report::pricing(self : Report) -> PricingProvenance? {
  self.input.pricing
}

///|
pub fn Report::sensitive_scan(self : Report) -> SensitiveScanSummary? {
  self.input.sensitive_scan
}

///|
pub fn Report::package_visibility(self : Report) -> PackageVisibilitySummary? {
  self.input.package_visibility
}

///|
pub fn Report::citation_quality(self : Report) -> CitationQualitySummary? {
  self.input.citation_quality
}

///|
pub fn Report::symbols(self : Report) -> SymbolSummary? {
  self.input.symbols
}

///|
pub fn Report::usage_accounting(self : Report) -> UsageAccounting? {
  self.input.usage_accounting
}

///|
pub fn Report::editorial_planning(self : Report) -> EditorialPlanningSummary? {
  self.input.editorial_planning
}

///|
pub fn Report::generation(self : Report) -> GenerationSummary? {
  self.input.generation
}

///|
pub fn Report::reasoning_diagnostics(
  self : Report,
) -> ReasoningDiagnosticsSummary? {
  self.input.reasoning_diagnostics
}

///|
pub fn Report::warnings(self : Report) -> ArrayView[String] {
  self.input.warnings.clamped_view()
}

///|
pub fn Report::warning_groups(self : Report) -> Array[WarningGroup] {
  group_warnings(self.input.warnings)
}

///|
pub fn Report::errors(self : Report) -> ArrayView[String] {
  self.input.errors.clamped_view()
}

///|
pub fn Report::cost_capped(self : Report) -> Bool {
  self.input.cost_capped
}

///|
pub fn Report::partial(self : Report) -> Bool {
  self.input.partial
}

///|
pub fn Report::report_hash(self : Report) -> String {
  self.report_hash
}

///|
pub fn Report::to_json(self : Report) -> String {
  let input = self.input
  let mut out = "{"
  out = out + "\"schema_version\":" + self.schema_version.to_string()
  out = out + ",\"report_hash\":" + json_string(self.report_hash)
  out = out + ",\"tool_version\":" + json_string(input.tool_version)
  out = out + ",\"model\":" + json_string(input.model)
  out = out + ",\"provider\":" + json_string(input.provider)
  out = out + ",\"language\":" + json_string(input.language)
  out = out + ",\"commit\":" + json_optional_string(self.commit)
  out = out + ",\"snapshot_id\":" + json_string(self.snapshot_id)
  out = out + ",\"run_id\":" + json_string(input.run_id)
  out = out + ",\"generated_at\":" + json_string(input.generated_at)
  out = out + ",\"pages\":" + pages_json(input.pages)
  out = out + ",\"phases\":" + phases_json(input.phases)
  out = out + ",\"usage\":" + usage_json(input.usage)
  out = out + ",\"validation\":" + validation_json(input.validation)
  out = out + ",\"coverage\":" + coverage_json(self.coverage)
  out = out + ",\"warnings\":" + json_string_array(input.warnings)
  out = out + ",\"warning_groups\":" + warning_groups_json(input.warnings)
  out = out + ",\"errors\":" + json_string_array(input.errors)
  out = out + ",\"cost_capped\":" + input.cost_capped.to_string()
  out = out + ",\"partial\":" + input.partial.to_string()
  out = out + ",\"pricing\":" + pricing_json(input.pricing)
  out = out + ",\"sensitive_scan\":" + sensitive_scan_json(input.sensitive_scan)
  out = out +
    ",\"package_visibility\":" +
    package_visibility_json(input.package_visibility)
  out = out +
    ",\"citation_quality\":" +
    citation_quality_json(input.citation_quality)
  out = out + ",\"symbols\":" + symbols_json(input.symbols)
  out = out +
    ",\"legacy_layout_detected\":" +
    input.legacy_layout_detected.to_string()
  out = out + ",\"commit_reason\":" + json_optional_string(self.commit_reason)
  out = out + ",\"scope_contracted\":" + input.scope_contracted.to_string()
  out = out + ",\"deep_packages\":" + json_string_array(input.deep_packages)
  out = out + ",\"thin_packages\":" + json_string_array(input.thin_packages)
  out = out + ",\"listed_packages\":" + json_string_array(input.listed_packages)
  out = out +
    ",\"usage_accounting\":" +
    usage_accounting_json(input.usage_accounting)
  match input.editorial_planning {
    Some(summary) =>
      out = out + ",\"editorial_planning\":" + editorial_planning_json(summary)
    None => ()
  }
  match input.generation {
    Some(summary) =>
      out = out + ",\"generation\":" + generation_summary_json(summary)
    None => ()
  }
  match input.reasoning_diagnostics {
    Some(summary) =>
      out = out +
        ",\"reasoning_diagnostics\":" +
        reasoning_diagnostics_json(summary)
    None => ()
  }
  out + "}"
}

///|
fn snapshot_commit_reason(snapshot : @model.Snapshot) -> String? {
  snapshot.commit_reason()
}

///|
pub fn warning_category(message : String) -> String {
  if message.contains("output withheld") ||
    message.contains("validation-failed") {
    "output_withheld"
  } else if message.contains("sensitive content in") {
    "sensitive"
  } else if message.contains("mermaid") {
    "mermaid"
  } else if message.contains("budget") {
    "budget"
  } else if message.contains("markdown fallback") {
    "protocol_fallback"
  } else if message.contains("below configured threshold") {
    "coverage_threshold"
  } else if message.contains("package visibility") {
    "package_visibility"
  } else if message.contains("scope contracted") ||
    message.contains("other modules index omitted") {
    "plan"
  } else if message.contains("page contract incomplete") ||
    message.contains("contract incomplete") {
    "page_contract"
  } else if message.contains("plan includes") ||
    message.contains("missing required") ||
    message.contains("package depth exceeds") ||
    message.contains("required DocKind") ||
    message.contains("thin package") {
    "plan"
  } else if message.contains("sanitized") {
    "sanitization"
  } else if message.contains("publish:") {
    "publish"
  } else {
    "other"
  }
}

///|
#derive(Eq, Debug)
pub struct WarningGroup {
  category : String
  count : Int32
  samples : Array[String]
}

///|
pub fn WarningGroup::category(self : WarningGroup) -> String {
  self.category
}

///|
pub fn WarningGroup::count(self : WarningGroup) -> Int32 {
  self.count
}

///|
pub fn WarningGroup::samples(self : WarningGroup) -> Array[String] {
  self.samples.copy()
}

///|
pub fn group_warnings(warnings : Array[String]) -> Array[WarningGroup] {
  let categories : Array[String] = []
  let counts : Array[Int32] = []
  let samples : Array[Array[String]] = []
  for message in warnings {
    let category = warning_category(message)
    let mut idx = -1
    let mut i = 0
    while i < categories.length() {
      if categories[i] == category {
        idx = i
        break
      }
      i = i + 1
    }
    if idx < 0 {
      categories.push(category)
      counts.push(0)
      samples.push([])
      idx = categories.length() - 1
    }
    counts[idx] = counts[idx] + 1
    if samples[idx].length() < 3 {
      samples[idx].push(message)
    }
  }
  let groups : Array[WarningGroup] = []
  for i in 0..<categories.length() {
    groups.push(WarningGroup::{
      category: categories[i],
      count: counts[i],
      samples: samples[i],
    })
  }
  groups.sort_by(fn(a, b) { a.category.lexical_compare(b.category) })
  groups
}

///|
fn warning_groups_json(warnings : Array[String]) -> String {
  let groups = group_warnings(warnings)
  let mut out = "["
  let mut first = true
  for group in groups {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"category\":" +
      json_string(group.category) +
      ",\"count\":" +
      group.count.to_string() +
      ",\"samples\":" +
      json_string_array(group.samples) +
      "}"
  }
  out + "]"
}

///|
fn hash_payload(
  input : ReportInput,
  commit : String?,
  commit_reason : String?,
  snapshot_id : String,
  coverage : CoverageSummary,
) -> String {
  let mut out = "{"
  out = out + "\"schema_version\":" + REPORT_SCHEMA_VERSION.to_string()
  out = out + ",\"tool_version\":" + json_string(input.tool_version)
  out = out + ",\"model\":" + json_string(input.model)
  out = out + ",\"provider\":" + json_string(input.provider)
  out = out + ",\"language\":" + json_string(input.language)
  out = out + ",\"commit\":" + json_optional_string(commit)
  out = out + ",\"snapshot_id\":" + json_string(snapshot_id)
  out = out + ",\"commit_reason\":" + json_optional_string(commit_reason)
  out = out + ",\"pages\":" + pages_json(input.pages)
  out = out +
    ",\"usage\":{\"input_tokens\":" +
    input.usage.input_tokens.to_string() +
    ",\"output_tokens\":" +
    input.usage.output_tokens.to_string() +
    "}"
  out = out + ",\"validation\":" + validation_json(input.validation)
  out = out + ",\"coverage\":" + coverage_json(coverage)
  out = out + ",\"coverage_paths\":" + coverage_paths_json(coverage)
  out = out + ",\"warnings\":" + json_string_array(input.warnings)
  out = out + ",\"warning_groups\":" + warning_groups_json(input.warnings)
  out = out + ",\"errors\":" + json_string_array(input.errors)
  out = out + ",\"cost_capped\":" + input.cost_capped.to_string()
  out = out + ",\"partial\":" + input.partial.to_string()
  out = out + ",\"sensitive_scan\":" + sensitive_scan_json(input.sensitive_scan)
  out = out +
    ",\"package_visibility\":" +
    package_visibility_json(input.package_visibility)
  out = out +
    ",\"citation_quality\":" +
    citation_quality_json(input.citation_quality)
  out = out + ",\"symbols\":" + symbols_json(input.symbols)
  out = out +
    ",\"legacy_layout_detected\":" +
    input.legacy_layout_detected.to_string()
  out = out + ",\"scope_contracted\":" + input.scope_contracted.to_string()
  out = out + ",\"deep_packages\":" + json_string_array(input.deep_packages)
  out = out + ",\"thin_packages\":" + json_string_array(input.thin_packages)
  out = out + ",\"listed_packages\":" + json_string_array(input.listed_packages)
  out + "}"
}

///|
fn editorial_planning_json(summary : EditorialPlanningSummary) -> String {
  let mut out = "{\"mode\":" + json_string(summary.mode)
  out = out + ",\"outcome\":" + json_string(summary.outcome)
  out = out + ",\"prompt_version\":" + json_string(summary.prompt_version)
  out = out + ",\"structure_key\":" + json_string(summary.structure_key)
  out = out + ",\"proposal_hash\":" + json_string(summary.proposal_hash)
  out = out + ",\"candidate_count\":" + summary.candidate_count.to_string()
  out = out + ",\"prompt_unit_count\":" + summary.prompt_unit_count.to_string()
  out = out + ",\"selected_count\":" + summary.selected_count.to_string()
  out = out + ",\"merged_count\":" + summary.merged_count.to_string()
  out = out + ",\"omitted_count\":" + summary.omitted_count.to_string()
  out = out + ",\"rejected_count\":" + summary.rejected_count.to_string()
  out = out +
    ",\"fallback_reason\":" +
    json_optional_string(summary.fallback_reason)
  let suggested = match summary.suggested_page_count {
    Some(value) => value.to_string()
    None => "null"
  }
  out = out + ",\"suggested_page_count\":" + suggested
  out = out +
    ",\"planner_input_tokens\":" +
    summary.planner_input_tokens.to_string()
  out = out +
    ",\"planner_output_tokens\":" +
    summary.planner_output_tokens.to_string()
  out + "}"
}

///|
fn pages_json(pages : PageReport) -> String {
  let mut out = "{\"planned\":" + json_string_array(pages.planned)
  out = out + ",\"written\":" + json_string_array(pages.written)
  out = out + ",\"failed\":" + json_string_array(pages.failed)
  out = out + ",\"page_outcomes\":["
  let mut first = true
  for outcome in pages.page_outcomes {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"page_id\":" +
      json_string(outcome.page_id) +
      ",\"status\":" +
      json_string(outcome.status.token()) +
      "}"
  }
  out = out + "]"
  if pages.manual_edit_preserved.length() > 0 {
    out = out +
      ",\"manual_edit_preserved\":" +
      json_string_array(pages.manual_edit_preserved)
  }
  if pages.slot_fallback.length() > 0 {
    out = out + ",\"slot_fallback\":" + json_string_array(pages.slot_fallback)
  }
  if pages.evidence.length() > 0 {
    out = out + ",\"evidence\":["
    let mut ev_first = true
    for entry in pages.evidence {
      if !ev_first {
        out = out + ","
      }
      ev_first = false
      out = out +
        "{\"page_id\":" +
        json_string(entry.page_id) +
        ",\"evidence_ids\":[" +
        json_string_array_view(entry.evidence_ids) +
        "]"
      if entry.top_k > 0 {
        out = out + ",\"top_k\":" + entry.top_k.to_string()
      }
      if entry.budget_chars > 0 {
        out = out + ",\"budget_chars\":" + entry.budget_chars.to_string()
      }
      out = out + "}"
    }
    out = out + "]"
  }
  out + "}"
}

///|
fn json_string_array_view(items : ArrayView[String]) -> String {
  let mut out = "["
  let mut first = true
  for item in items {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(item)
  }
  out + "]"
}

///|
fn phases_json(phases : Array[PhaseTiming]) -> String {
  let mut out = "["
  let mut first = true
  for phase in phases {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"phase\":" +
      json_string(phase.phase) +
      ",\"millis\":" +
      phase.millis.to_string() +
      "}"
  }
  out + "]"
}

///|
fn usage_json(usage : Usage) -> String {
  "{\"input_tokens\":" +
  usage.input_tokens.to_string() +
  ",\"output_tokens\":" +
  usage.output_tokens.to_string() +
  ",\"estimated_cost_micros\":" +
  usage.estimated_cost_micros.to_string() +
  "}"
}

///|
fn usage_accounting_json(accounting : UsageAccounting?) -> String {
  match accounting {
    None => "null"
    Some(value) =>
      "{\"committed_tokens\":" +
      value.committed_tokens.to_string() +
      ",\"committed_cost_cents\":" +
      value.committed_cost_cents.to_string() +
      ",\"estimated_cost_micros\":" +
      value.estimated_cost_micros.to_string() +
      ",\"unknown_attempts\":" +
      value.unknown_attempts.to_string() +
      ",\"unknown_reserved_tokens\":" +
      value.unknown_reserved_tokens.to_string() +
      ",\"unknown_reserved_cost_cents\":" +
      value.unknown_reserved_cost_cents.to_string() +
      ",\"complete\":" +
      (if value.complete { "true" } else { "false" }) +
      ",\"cost_status\":" +
      json_string(value.cost_status) +
      "}"
  }
}

///|
fn pricing_json(provenance : PricingProvenance?) -> String {
  match provenance {
    None => "null"
    Some(value) =>
      "{\"source\":" +
      json_string(value.source) +
      ",\"updated_at\":" +
      json_string(value.updated_at) +
      "}"
  }
}

///|
fn counts_json(counts : ValidationCounts) -> String {
  "{\"errors\":" +
  counts.errors.to_string() +
  ",\"warnings\":" +
  counts.warnings.to_string() +
  "}"
}

///|
fn validation_json(summary : ValidationSummary) -> String {
  let mut out = "{"
  out = out + "\"references\":" + counts_json(summary.references)
  out = out + ",\"links\":" + counts_json(summary.links)
  out = out + ",\"mermaid\":" + counts_json(summary.mermaid)
  out = out + ",\"frontmatter\":" + counts_json(summary.frontmatter)
  out = out + ",\"contract\":" + counts_json(summary.contract)
  out = out + ",\"items\":["
  let mut first = true
  for item in summary.items {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"category\":" +
      json_string(item.category.to_string()) +
      ",\"severity\":" +
      json_string(item.severity.to_string()) +
      ",\"code\":" +
      json_string(item.code) +
      ",\"count\":" +
      item.count.to_string() +
      "}"
  }
  out = out + "],\"not_run\":["
  let mut nr_first = true
  for category in summary.not_run {
    if !nr_first {
      out = out + ","
    }
    nr_first = false
    out = out + json_string(category.to_string())
  }
  out + "]}"
}

///|
fn coverage_json(summary : CoverageSummary) -> String {
  let mut out = "{"
  out = out + "\"eligible\":" + summary.eligible.to_string()
  out = out + ",\"analyzed\":" + summary.analyzed.to_string()
  out = out + ",\"skipped\":" + summary.skipped.to_string()
  out = out + ",\"uncovered\":" + summary.uncovered.to_string()
  out = out + ",\"indexed\":" + summary.indexed.to_string()
  out = out + ",\"documented\":" + summary.documented.to_string()
  out = out + ",\"graph_analyzed\":" + summary.graph_analyzed.to_string()
  out = out + ",\"skipped_reasons\":["
  let mut first = true
  for reason in summary.skipped_reasons {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"reason\":" +
      json_string(reason.reason) +
      ",\"count\":" +
      reason.count.to_string() +
      "}"
  }
  out = out + "],\"indexed_files\":["
  first = true
  for path in summary.indexed_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out = out + "],\"uncovered_files\":["
  first = true
  for entry in summary.uncovered_entries {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"path\":" +
      json_string(entry.path.to_string()) +
      ",\"reason\":" +
      json_string(entry.reason) +
      "}"
  }
  out = out + "],\"documented_files\":["
  first = true
  for path in summary.documented_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out = out + "],\"graph_analyzed_files\":["
  first = true
  for path in summary.graph_analyzed_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out = out +
    "],\"analyzed_ratio_bps\":" +
    summary.analyzed_ratio_bps().to_string()
  out = out +
    ",\"indexed_ratio_bps\":" +
    summary.indexed_ratio_bps().to_string()
  out = out +
    ",\"documented_ratio_bps\":" +
    summary.documented_ratio_bps().to_string()
  out = out +
    ",\"graph_analyzed_ratio_bps\":" +
    summary.graph_analyzed_ratio_bps().to_string()
  out + "}"
}

///|
fn coverage_paths_json(summary : CoverageSummary) -> String {
  let mut out = "{\"analyzed\":["
  let mut first = true
  for path in summary.analyzed_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out = out + "],\"skipped\":["
  first = true
  for skip in summary.skipped_entries {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"path\":" +
      json_string(skip.path.to_string()) +
      ",\"reason\":" +
      json_string(skip.reason) +
      "}"
  }
  out = out + "],\"indexed\":["
  first = true
  for path in summary.indexed_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out = out + "],\"uncovered\":["
  first = true
  for entry in summary.uncovered_entries {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"path\":" +
      json_string(entry.path.to_string()) +
      ",\"reason\":" +
      json_string(entry.reason) +
      "}"
  }
  out = out + "],\"documented\":["
  first = true
  for path in summary.documented_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out = out + "],\"graph_analyzed\":["
  first = true
  for path in summary.graph_analyzed_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out + "]}"
}

///|
fn normalize_page_ids(
  items : Array[String],
  field : String,
) -> Result[Array[String], ReportingError] {
  for item in items {
    match require_text(item, field) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    if !is_page_id_shape(item) {
      return Err(InvalidPageId(item))
    }
  }
  Ok(sort_and_dedupe(items))
}

///|
fn normalize_page_outcomes(
  outcomes : Array[PageOutcome],
) -> Result[Array[PageOutcome], ReportingError] {
  let items : Array[PageOutcome] = []
  for outcome in outcomes {
    match require_text(outcome.page_id, "pages.page_outcomes.page_id") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    if !is_page_id_shape(outcome.page_id) {
      return Err(InvalidPageId(outcome.page_id))
    }
    items.push(outcome)
  }
  let sorted = items.copy()
  sorted.sort_by(fn(a, b) { a.page_id.lexical_compare(b.page_id) })
  let unique : Array[PageOutcome] = []
  for item in sorted {
    let last = unique.length() - 1
    if last >= 0 && unique[last].page_id == item.page_id {
      return Err(DuplicatePageOutcome(item.page_id))
    }
    unique.push(item)
  }
  Ok(unique)
}

///|
fn is_page_id_shape(value : String) -> Bool {
  if value.contains("<") || value.contains(">") {
    return false
  }
  match @model.RepoPath::parse(value) {
    Ok(_) => true
    Err(_) => false
  }
}

///|
fn normalize_names(
  items : Array[String],
  field : String,
) -> Result[Array[String], ReportingError] {
  for item in items {
    match require_text(item, field) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(sort_and_dedupe(items))
}

///|
fn sort_and_dedupe(items : Array[String]) -> Array[String] {
  let sorted = items.copy()
  sorted.sort_by(fn(a, b) { a.lexical_compare(b) })
  let unique : Array[String] = []
  for item in sorted {
    let last = unique.length() - 1
    if last < 0 || unique[last] != item {
      unique.push(item)
    }
  }
  unique
}

///|
fn contains_name(items : Array[String], value : String) -> Bool {
  match items.search_by(fn(candidate) { candidate == value }) {
    Some(_) => true
    None => false
  }
}

///|
fn normalize_phases(
  phases : Array[PhaseTiming],
) -> Result[Array[PhaseTiming], ReportingError] {
  let sorted = phases.copy()
  sorted.sort_by(fn(a, b) { a.phase.lexical_compare(b.phase) })
  let unique : Array[PhaseTiming] = []
  for phase in sorted {
    let last = unique.length() - 1
    if last >= 0 && unique[last].phase == phase.phase {
      return Err(DuplicatePhase(phase.phase))
    }
    unique.push(phase)
  }
  Ok(unique)
}

///|
fn normalize_messages(items : Array[String]) -> Array[String] {
  let sorted = items.copy()
  sorted.sort_by(fn(a, b) { a.lexical_compare(b) })
  let unique : Array[String] = []
  for item in sorted {
    if is_blank(item) {
      continue
    }
    let last = unique.length() - 1
    if last < 0 || unique[last] != item {
      unique.push(item)
    }
  }
  unique
}

///|
fn require_optional_line(
  text : String,
  field : String,
) -> Result[Unit, ReportingError] {
  if has_control_chars(text) {
    Err(InvalidText(field))
  } else {
    Ok(())
  }
}
