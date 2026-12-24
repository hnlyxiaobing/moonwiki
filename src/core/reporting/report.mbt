// `report.json` contract and deterministic serialization (core:reporting@v1).
//
// The report is assembled from caller-injected observations: identity fields,
// the page plan and its outcome, phase timings, token/cost usage, the four
// validation tallies, coverage and the warning/error lists. This package never
// reads a clock, environment variable, file or network; timestamps, run
// identifiers and costs are supplied by the caller.
//
// Determinism rules:
// - every array is sorted by a documented stable key before serialization;
// - field order in the JSON is fixed;
// - `report_hash` covers only semantic fields: timestamps, the run id, phase
//   timings, estimated cost and the price-table provenance are excluded, and
//   warnings/errors are sorted so event order cannot change the hash.

///|
/// The `report.json` schema version emitted by this package.
pub const REPORT_SCHEMA_VERSION : Int32 = 1

///|
/// The duration of one pipeline phase.
///
/// `millis` is a caller-measured duration, not a timestamp; it is serialized in
/// the report but deliberately excluded from `report_hash`.
#derive(Eq, Debug)
pub struct PhaseTiming {
  phase : String
  millis : Int64
}

///|
/// Construct a validated phase timing. The phase name must be non-blank and
/// free of control characters; the duration must be non-negative.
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
/// The phase name.
pub fn PhaseTiming::phase(self : PhaseTiming) -> String {
  self.phase
}

///|
/// The measured duration in milliseconds.
pub fn PhaseTiming::millis(self : PhaseTiming) -> Int64 {
  self.millis
}

///|
/// Token usage and estimated cost of one run.
///
/// Costs are integer micro-units so the serialized value never depends on
/// floating-point formatting. The cost is excluded from `report_hash`; token
/// totals are included.
#derive(Eq, Debug)
pub struct Usage {
  input_tokens : Int64
  output_tokens : Int64
  estimated_cost_micros : Int64
}

///|
/// Construct validated usage totals. All values must be non-negative.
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
/// Zero usage with zero estimated cost.
pub fn Usage::zero() -> Usage {
  Usage::{ input_tokens: 0L, output_tokens: 0L, estimated_cost_micros: 0L, }
}

///|
/// The number of input tokens.
pub fn Usage::input_tokens(self : Usage) -> Int64 {
  self.input_tokens
}

///|
/// The number of output tokens.
pub fn Usage::output_tokens(self : Usage) -> Int64 {
  self.output_tokens
}

///|
/// The estimated cost in micro-units of the configured currency.
pub fn Usage::estimated_cost_micros(self : Usage) -> Int64 {
  self.estimated_cost_micros
}

///|
/// Additive cost/usage accounting breakdown for `report.json` (ADR-019).
///
/// The pre-existing `usage` object keeps its exact meaning (input/output tokens
/// and estimated cost micros). `usage_accounting` makes the accounting basis
/// explicit instead of letting failed model attempts look like zero-cost
/// successes:
/// - `committed_tokens` / `committed_cost_cents`: actual usage settled from
///   provider responses (`BudgetLedger::settle`), never estimated;
/// - `estimated_cost_micros`: the price-table-derived estimate of the settled
///   cost (`committed_cost_cents * 10000`, same conversion as `Usage`);
/// - `unknown_attempts`: number of model attempts whose usage could not be
///   observed (provider error or cancellation after the reserve was taken);
/// - `unknown_reserved_tokens` / `unknown_reserved_cost_cents`: the reserved
///   worst-case tokens/cost of those unknown attempts. The pending reserve is
///   still released (the ledger returns to idle and cap checks are unchanged),
///   but the nature of that spend is explicitly `unknown` instead of reported
///   as a silent zero;
/// - `complete`: true exactly when there were no unknown attempts;
/// - `cost_status`: the documented accounting basis:
///   * `"unknown"` when `unknown_attempts > 0` (cost cannot be fully known);
///   * `"estimated"` when `unknown_attempts == 0` and a price table / non-zero
///     price was applied (cost is a price-table estimate of settled usage);
///   * `"committed"` when `unknown_attempts == 0` and no price table applied
///     (only settled actual usage is recorded; the estimated cost is 0).
///
/// Costs are integer micro-units / cents and the member is excluded from
/// `report_hash` (like `usage.estimated_cost_micros`), so accounting metadata
/// never changes a report's semantic identity. No credential is ever carried.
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
/// Construct validated usage accounting from per-run ledger observations.
///
/// All counts must be non-negative. `price_table_applied` selects between
/// `"estimated"` (a price table / non-zero price priced the run) and
/// `"committed"` (settled actuals only) when no unknown attempt occurred; any
/// unknown attempt always yields `"unknown"` and `complete = false`.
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
/// Zero accounting: no committed usage, no unknown attempts, complete.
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
/// Settled actual tokens across successful model attempts.
pub fn UsageAccounting::committed_tokens(self : UsageAccounting) -> Int64 {
  self.committed_tokens
}

///|
/// Settled actual cost cents across successful model attempts.
pub fn UsageAccounting::committed_cost_cents(self : UsageAccounting) -> Int64 {
  self.committed_cost_cents
}

///|
/// Price-table-derived cost estimate in micro-units for the settled usage.
pub fn UsageAccounting::estimated_cost_micros(self : UsageAccounting) -> Int64 {
  self.estimated_cost_micros
}

///|
/// Number of attempts whose usage was unknown (provider error / cancellation).
pub fn UsageAccounting::unknown_attempts(self : UsageAccounting) -> Int64 {
  self.unknown_attempts
}

///|
/// Reserved tokens of the unknown-usage attempts (released, not committed).
pub fn UsageAccounting::unknown_reserved_tokens(
  self : UsageAccounting,
) -> Int64 {
  self.unknown_reserved_tokens
}

///|
/// Reserved cost cents of the unknown-usage attempts (released, not committed).
pub fn UsageAccounting::unknown_reserved_cost_cents(
  self : UsageAccounting,
) -> Int64 {
  self.unknown_reserved_cost_cents
}

///|
/// True exactly when every attempt's usage was observed (`unknown_attempts == 0`).
pub fn UsageAccounting::complete(self : UsageAccounting) -> Bool {
  self.complete
}

///|
/// The documented accounting basis: `"committed"`, `"estimated"` or `"unknown"`.
pub fn UsageAccounting::cost_status(self : UsageAccounting) -> String {
  self.cost_status
}

///|
/// Fixed policy identifier recorded with every sensitive-scan aggregate
/// (product-spec §10.3: the pre-send scan redacts every detected category and
/// skips whole items for private-key blocks). The policy is a constant, never
/// caller input, so the report cannot claim a policy the code does not
/// implement.
pub const SENSITIVE_SCAN_POLICY : String = "redact_except_private_key_skip"

///|
/// Deterministic aggregate of the pre-send sensitive scan (schema-v1 additive
/// member `sensitive_scan`).
///
/// The scan itself never changes (product-spec §10.3): what changed is the
/// **granularity of the record**. Per-finding lines (evidence id + path +
/// offset) stay inside core:context for tests and audits; the report only
/// carries counts, so `report.json` proves the scan ran and how much was
/// redacted/skipped without exposing internal evidence ids, paths or offsets.
///
/// `by_kind` is normalized (sorted by kind label, de-duplicated) so two runs
/// over the same content serialize byte-identically.
#derive(Eq, Debug)
pub struct SensitiveScanSummary {
  total : Int32
  by_kind : Array[(String, Int32)]
  info : Int32
  warn : Int32
  files : Array[SensitiveFileAggregate]
}

///|
/// Severity of one sensitive finding category: credential-leak categories are
/// `"warn"`, weaker heuristic signals are `"info"` (L0-8).
pub fn sensitive_kind_severity_label(kind_label : String) -> String {
  if kind_label == "private_key_block" || kind_label == "access_token" {
    "warn"
  } else {
    "info"
  }
}

///|
/// File-level aggregation of sensitive findings (L0-8): one entry per source
/// path instead of one line per regex match. Carries the non-secret path
/// label, the total finding count, the highest severity (`"info"`/`"warn"`)
/// and deterministic per-kind counts. It never carries evidence ids, offsets or
/// matched secret text.
#derive(Eq, Debug)
pub struct SensitiveFileAggregate {
  path_label : String
  count : Int32
  severity : String
  kinds : Array[(String, Int32)]
}

///|
/// Construct a validated per-file sensitive aggregate.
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
/// Non-secret source path label of the file.
pub fn SensitiveFileAggregate::path_label(
  self : SensitiveFileAggregate,
) -> String {
  self.path_label
}

///|
/// Total findings aggregated into this file entry.
pub fn SensitiveFileAggregate::count(self : SensitiveFileAggregate) -> Int32 {
  self.count
}

///|
/// Highest severity among the file's findings (`"info"` or `"warn"`).
pub fn SensitiveFileAggregate::severity(
  self : SensitiveFileAggregate,
) -> String {
  self.severity
}

///|
/// Per-kind finding counts, sorted by kind label.
pub fn SensitiveFileAggregate::kinds(
  self : SensitiveFileAggregate,
) -> Array[(String, Int32)] {
  self.kinds.copy()
}

///|
/// Construct a validated sensitive-scan aggregate. Counts must be
/// non-negative; `by_kind` entries must have non-blank labels and the sum of
/// the per-kind counts must not contradict `total` (a mismatch is a caller
/// bug, not a data condition).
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
/// Attach per-file aggregates (L0-8). Additive: `make(total, by_kind)` keeps
/// its meaning with no file entries. The file counts must sum to `total` and
/// use unique path labels; entries are sorted by path label.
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
/// The zero aggregate (the scan ran and found nothing).
pub fn SensitiveScanSummary::zero() -> SensitiveScanSummary {
  SensitiveScanSummary::{ total: 0, by_kind: [], info: 0, warn: 0, files: [], }
}

///|
/// The total number of findings (redacted or skipped).
pub fn SensitiveScanSummary::total(self : SensitiveScanSummary) -> Int32 {
  self.total
}

///|
/// Number of `"warn"`-severity findings (credential-leak categories).
pub fn SensitiveScanSummary::warn_count(self : SensitiveScanSummary) -> Int32 {
  self.warn
}

///|
/// Number of `"info"`-severity findings (weaker signals).
pub fn SensitiveScanSummary::info_count(self : SensitiveScanSummary) -> Int32 {
  self.info
}

///|
/// Per-file aggregates, sorted by path label (may be empty when the caller
/// constructed the summary from counts only).
pub fn SensitiveScanSummary::files(
  self : SensitiveScanSummary,
) -> Array[SensitiveFileAggregate] {
  self.files.copy()
}

///|
/// The per-kind counts, sorted by kind label.
pub fn SensitiveScanSummary::by_kind(
  self : SensitiveScanSummary,
) -> ArrayView[(String, Int32)] {
  self.by_kind[:]
}

///|
/// Serialize the sensitive-scan aggregate. The member is always present
/// (`"sensitive_scan":null` when the caller never attached one) so a consumer
/// can distinguish "scan ran, nothing found" from a report that predates the
/// member.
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
/// Provenance of the user-maintained price table that priced the run
/// (product-spec §10.2: "报告中会注明价格表来源与更新时间").
///
/// MoonWiki ships no prices and does not guarantee their accuracy, so a report
/// must say **which** price table (and which revision of it) produced the
/// estimated cost. This is additive to `report.json` schema v1: existing
/// consumers ignore the extra object, and a run without an applicable price
/// row serializes `"pricing":null` instead of inventing a source.
///
/// `source` is the user-maintained table path (for example
/// `.moonwiki/pricing.toml`); `updated_at` is the table's own provenance
/// value, which may be empty when the user never set it. The package performs
/// no I/O and reads no clock: both strings come from the caller.
#derive(Eq, Debug)
pub struct PricingProvenance {
  source : String
  updated_at : String
}

///|
/// Construct validated price-table provenance.
///
/// The source path must be non-blank text; the update timestamp may be empty
/// but must not contain control characters (it is serialized as a JSON string,
/// never as free-form terminal output).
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
/// The user-maintained price-table path this run was priced with.
pub fn PricingProvenance::source(self : PricingProvenance) -> String {
  self.source
}

///|
/// The price table's own `updated_at` provenance value (may be empty).
pub fn PricingProvenance::updated_at(self : PricingProvenance) -> String {
  self.updated_at
}

///|
/// Structured per-page disposition, written to `pages.page_outcomes` in
/// `report.json`. This is an additive schema-v1 field: the existing
/// `planned`/`written`/`failed` arrays keep their meaning and order.
///
/// `preserved` (a carried-forward page the run did not rewrite) and `manual`
/// (a page whose manual edit was preserved and still needs review) are
/// distinct from `generated`, so downstream consumers can tell why a page was
/// not regenerated.
#derive(Eq, Debug)
pub(all) enum PageOutcomeStatus {
  /// The page was generated (or successfully rewritten) in this run.
  Generated
  /// The page was carried forward untouched from a previous run.
  Preserved
  /// The page had a manual edit that was preserved; it still needs review.
  Manual
  /// The page was planned but not produced; a later run must retry it.
  Pending
  /// The page could not be produced and a placeholder was recorded.
  Failed
}

///|
/// The canonical lowercase token used in `report.json`.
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
/// One structured per-page outcome in `pages.page_outcomes`.
#derive(Eq, Debug)
pub struct PageOutcome {
  page_id : String
  status : PageOutcomeStatus
}

///|
/// Construct a validated page outcome. The page id is held to the same
/// repository-relative path rules as `planned`/`written`/`failed`.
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
/// The repository-relative page identity.
pub fn PageOutcome::page_id(self : PageOutcome) -> String {
  self.page_id
}

///|
/// The page disposition.
pub fn PageOutcome::status(self : PageOutcome) -> PageOutcomeStatus {
  self.status
}

///|
/// Per-page evidence id selection recorded for `report.json` (additive
/// schema-v1 member `pages.evidence`). The ids are the evidence ids the page's
/// context pack actually contained; they are sorted and de-duplicated.
#derive(Eq, Debug)
pub struct PageEvidence {
  page_id : String
  evidence_ids : Array[String]
  top_k : Int32
  budget_chars : Int32
}

///|
/// Build a validated page-evidence record.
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
/// Attach the page's selector budget (top_k and max_chars). Both must be
/// positive; the values are the effective policy actually used for the page.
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
/// The per-page selector top-K cap (0 when not recorded).
pub fn PageEvidence::top_k(self : PageEvidence) -> Int32 {
  self.top_k
}

///|
/// The per-page selector character budget (0 when not recorded).
pub fn PageEvidence::budget_chars(self : PageEvidence) -> Int32 {
  self.budget_chars
}

///|
/// The page identity.
pub fn PageEvidence::page_id(self : PageEvidence) -> String {
  self.page_id
}

///|
/// The sorted, de-duplicated evidence ids.
pub fn PageEvidence::evidence_ids(self : PageEvidence) -> ArrayView[String] {
  self.evidence_ids.clamped_view()
}

///|
/// Planned pages and their actual outcome.
///
/// Each list is sorted, duplicate-free and must not contain blank page ids.
/// A page id is an opaque repository-relative path identity (for example
/// `modules/auth`), not a URL or HTML fragment: absolute paths, drive letters,
/// backslashes, empty/dot segments and raw `<`/`>` are rejected here. URL/HTML
/// escaping of the identity when rendering remains the renderer's
/// responsibility.
///
/// A page may not appear in both `written` and `failed`. Whether `written` and
/// `failed` cover the plan is a plan-reconciliation concern owned by the caller;
/// this package reports both lists verbatim.
#derive(Eq, Debug)
pub struct PageReport {
  planned : Array[String]
  written : Array[String]
  failed : Array[String]
  /// Structured per-page dispositions, sorted by page id. Empty unless the
  /// caller attaches them with [PageReport::with_page_outcomes].
  page_outcomes : Array[PageOutcome]
  /// Per-page evidence scope, sorted by page id. Empty unless attached with
  /// [PageReport::with_page_evidence].
  evidence : Array[PageEvidence]
  /// Page ids whose manual edit was preserved (ADR-032 additive member
  /// `pages.manual_edit_preserved`). Empty unless attached with
  /// [PageReport::with_manual_edit_preserved].
  manual_edit_preserved : Array[String]
  /// Page ids whose LLM narrative slots fell back to deterministic content
  /// (ADR-033 Phase 3 additive `pages.slot_fallback`). Empty unless attached
  /// with [PageReport::with_slot_fallback]; omitted from JSON when empty so the
  /// default `llm` report bytes stay unchanged.
  slot_fallback : Array[String]
}

///|
/// Construct a validated page report.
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
/// The planned page ids in stable order.
pub fn PageReport::planned(self : PageReport) -> ArrayView[String] {
  self.planned.clamped_view()
}

///|
/// The page ids that were written successfully, in stable order.
pub fn PageReport::written(self : PageReport) -> ArrayView[String] {
  self.written.clamped_view()
}

///|
/// The page ids that failed, in stable order.
pub fn PageReport::failed(self : PageReport) -> ArrayView[String] {
  self.failed.clamped_view()
}

///|
/// The structured per-page dispositions, sorted by page id.
pub fn PageReport::page_outcomes(self : PageReport) -> ArrayView[PageOutcome] {
  self.page_outcomes[:]
}

///|
/// The per-page evidence ids, sorted by page id.
pub fn PageReport::evidence(self : PageReport) -> ArrayView[PageEvidence] {
  self.evidence.clamped_view()
}

///|
/// Page ids whose manual edit was preserved, sorted by page id.
pub fn PageReport::manual_edit_preserved(
  self : PageReport,
) -> ArrayView[String] {
  self.manual_edit_preserved.clamped_view()
}

///|
/// Page ids whose slots fell back to deterministic content, sorted.
pub fn PageReport::slot_fallback(self : PageReport) -> ArrayView[String] {
  self.slot_fallback.clamped_view()
}

///|
/// Attach the slot-fallback page ids (additive `pages.slot_fallback`).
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
/// Attach the preserved-manual-edit page ids (additive schema-v1 member
/// `pages.manual_edit_preserved`). Page ids are validated like
/// `planned`/`written`/`failed` and normalized to sorted unique order so the
/// deterministic report stays stable.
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
/// Attach per-page evidence ids (additive schema-v1 member `pages.evidence`).
/// Page ids are validated like `planned`/`written`/`failed`; duplicate page
/// ids are rejected.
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
/// Attach structured per-page dispositions. Additive and pure: the returned
/// value is a copy with the outcomes set, so every existing `PageReport::make`
/// caller keeps its behaviour except for the extra `"page_outcomes"` JSON
/// member. Page ids are validated like `planned`/`written`/`failed`; a
/// duplicate page id is rejected (`DuplicatePageOutcome`).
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
/// Additive ADR-023 editorial-planning summary (`report.json`
/// `editorial_planning`).
///
/// Attached only when editorial planning was requested (`--planning llm`) and
/// omitted from the JSON when `None`, so deterministic-mode reports stay byte-
/// identical. It records only closed-set tokens, counts, hashes and token
/// usage — never model prose, raw paths supplied by the model or credentials.
/// Excluded from `report_hash` (planning/accounting metadata, like
/// `usage_accounting`).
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
/// Construct a validated editorial-planning summary. `outcome` must be one of
/// `accepted` / `fallback` / `reused` / `skipped`; counts and token totals
/// must be non-negative.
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
/// Planning mode token (`llm`).
pub fn EditorialPlanningSummary::mode(
  self : EditorialPlanningSummary,
) -> String {
  self.mode
}

///|
/// Outcome token (`accepted` / `fallback` / `reused` / `skipped`).
pub fn EditorialPlanningSummary::outcome(
  self : EditorialPlanningSummary,
) -> String {
  self.outcome
}

///|
/// Prompt/protocol version recorded with the decision.
pub fn EditorialPlanningSummary::prompt_version(
  self : EditorialPlanningSummary,
) -> String {
  self.prompt_version
}

///|
/// Structural identity of the candidate set.
pub fn EditorialPlanningSummary::structure_key(
  self : EditorialPlanningSummary,
) -> String {
  self.structure_key
}

///|
/// Proposal hash of the normalised model answer (empty on fallback/skipped).
pub fn EditorialPlanningSummary::proposal_hash(
  self : EditorialPlanningSummary,
) -> String {
  self.proposal_hash
}

///|
/// Total candidate knowledge units in the repository structure.
pub fn EditorialPlanningSummary::candidate_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.candidate_count
}

///|
/// Candidate units included in the bounded prompt.
pub fn EditorialPlanningSummary::prompt_unit_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.prompt_unit_count
}

///|
/// Units the plan selected for dedicated pages.
pub fn EditorialPlanningSummary::selected_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.selected_count
}

///|
/// Units merged into another selected unit.
pub fn EditorialPlanningSummary::merged_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.merged_count
}

///|
/// Units omitted (or unprompted) from dedicated pages.
pub fn EditorialPlanningSummary::omitted_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.omitted_count
}

///|
/// Decisions dropped/converted while validating the proposal.
pub fn EditorialPlanningSummary::rejected_count(
  self : EditorialPlanningSummary,
) -> Int32 {
  self.rejected_count
}

///|
/// Stable fallback/skip reason token, if any.
pub fn EditorialPlanningSummary::fallback_reason(
  self : EditorialPlanningSummary,
) -> String? {
  self.fallback_reason
}

///|
/// Advisory model page-count suggestion, if valid.
pub fn EditorialPlanningSummary::suggested_page_count(
  self : EditorialPlanningSummary,
) -> Int32? {
  self.suggested_page_count
}

///|
/// Input tokens billed for the planning call.
pub fn EditorialPlanningSummary::planner_input_tokens(
  self : EditorialPlanningSummary,
) -> Int64 {
  self.planner_input_tokens
}

///|
/// Output tokens billed for the planning call.
pub fn EditorialPlanningSummary::planner_output_tokens(
  self : EditorialPlanningSummary,
) -> Int64 {
  self.planner_output_tokens
}

///|
/// Everything the caller observed during a run.
///
/// `make` normalizes every list (sort, de-duplicate), rejects blank identity
/// fields, invalid page ids, duplicate phase names and negative usage, and
/// filters blank warnings/errors so an empty warning list never produces a fake
/// entry. Warnings and errors are treated as **sets**: duplicates collapse and
/// order is normalized. Callers that need occurrence counts should encode the
/// count or page context in the message text itself; the report does not
/// invent one. `generated_at` and `run_id` may be empty but never contain
/// control characters.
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
  /// Price-table provenance, attached additively with [with_pricing]. It stays
  /// `None` (serialized as `"pricing":null`) when the run used no price row.
  pricing : PricingProvenance?
  /// Pre-send sensitive-scan aggregate, attached additively with
  /// [with_sensitive_scan]. It stays `None` (serialized as
  /// `"sensitive_scan":null`) when the caller does not run the scan.
  sensitive_scan : SensitiveScanSummary?
  /// Package-visibility summary (L3-4), attached additively with
  /// [with_package_visibility]. Serialized as `"package_visibility":null` when
  /// absent.
  package_visibility : PackageVisibilitySummary?
  /// Citation-quality summary (L3-5), attached additively with
  /// [with_citation_quality]. Serialized as `"citation_quality":null` when
  /// absent.
  citation_quality : CitationQualitySummary?
  /// Symbol/reference extraction summary (ADR-014), attached additively with
  /// [with_symbols]. Serialized as `"symbols":null` when absent.
  symbols : SymbolSummary?
  /// Whether the output directory still contained legacy flat-layout content
  /// pages (ADR-016). Additive and included in `report_hash`.
  legacy_layout_detected : Bool
  /// Whether the run contracted the default coverage: excluded product
  /// packages kept visible only through the other-modules index or outcome
  /// Partial (ADR-015). Additive and included in `report_hash`.
  scope_contracted : Bool
  /// Product package roots with a dedicated included deep page (sorted).
  deep_packages : Array[String]
  /// Product package roots merged as thin pages (sorted).
  thin_packages : Array[String]
  /// Product package roots listed in the included other-modules index page
  /// (sorted; empty when no index page exists).
  listed_packages : Array[String]
  /// Additive ADR-019 cost/usage accounting breakdown, attached with
  /// [with_usage_accounting]. Serialized as `"usage_accounting":null` when
  /// absent. Excluded from `report_hash` (cost/accounting metadata, like
  /// `usage.estimated_cost_micros`).
  usage_accounting : UsageAccounting?
  /// Additive ADR-023 editorial-planning summary, attached with
  /// [with_editorial_planning]. Omitted from the JSON when `None`; excluded
  /// from `report_hash`.
  editorial_planning : EditorialPlanningSummary?
  /// Additive ADR-033 generation-mode summary (omitted when None; excluded
  /// from report_hash).
  generation : GenerationSummary?
  /// Additive ADR-043 reasoning diagnostics (omitted when None; excluded
  /// from report_hash).
  reasoning_diagnostics : ReasoningDiagnosticsSummary?
}

///|
/// Construct a validated report input. Lists are copied and normalized; the
/// caller's arrays are not mutated.
///
/// The price-table provenance is intentionally not a parameter: adding a
/// positional argument would break every existing caller. Attach it with
/// [ReportInput::with_pricing] instead (product-spec §10.2, schema v1 additive
/// field).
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
/// Attach the user price-table provenance that priced this run
/// (product-spec §10.2). Additive and pure: the returned value is a copy with
/// the provenance set, so every existing `ReportInput::make` caller keeps its
/// behaviour byte-for-byte except for the extra `"pricing"` JSON member.
pub fn ReportInput::with_pricing(
  self : ReportInput,
  provenance : PricingProvenance,
) -> ReportInput {
  { ..self, pricing: Some(provenance), }
}

///|
/// Attach the pre-send sensitive-scan aggregate (product-spec §10.3: the scan
/// result is recorded in the report as counts, never as per-finding lines).
/// Additive and pure: the returned value is a copy with the summary set, so
/// every existing `ReportInput::make` caller keeps its behaviour byte-for-byte
/// except for the extra `"sensitive_scan"` JSON member.
pub fn ReportInput::with_sensitive_scan(
  self : ReportInput,
  summary : SensitiveScanSummary,
) -> ReportInput {
  { ..self, sensitive_scan: Some(summary), }
}

///|
/// Attach the package-visibility summary (L3-4). Additive and pure.
pub fn ReportInput::with_package_visibility(
  self : ReportInput,
  summary : PackageVisibilitySummary,
) -> ReportInput {
  { ..self, package_visibility: Some(summary), }
}

///|
/// Attach the citation-quality summary (L3-5). Additive and pure.
pub fn ReportInput::with_citation_quality(
  self : ReportInput,
  summary : CitationQualitySummary,
) -> ReportInput {
  { ..self, citation_quality: Some(summary), }
}

///|
/// Attach the symbol/reference extraction summary (ADR-014). Additive and
/// pure: every existing `ReportInput::make` caller keeps its behaviour except
/// for the extra `"symbols"` JSON member (and its inclusion in the hash).
pub fn ReportInput::with_symbols(
  self : ReportInput,
  summary : SymbolSummary,
) -> ReportInput {
  { ..self, symbols: Some(summary), }
}

///|
/// Record whether a legacy flat output layout was detected (ADR-016).
/// Additive and included in `report_hash`.
pub fn ReportInput::with_legacy_layout_detected(
  self : ReportInput,
  detected : Bool,
) -> ReportInput {
  { ..self, legacy_layout_detected: detected, }
}

///|
/// Attach the ADR-015 scope-contraction summary: the contracted flag and the
/// sorted package sets (`deep_packages`, `thin_packages`, `listed_packages`).
/// Additive and pure; all three fields participate in `report_hash`.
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
/// Attach the ADR-019 cost/usage accounting breakdown (committed vs estimated
/// vs unknown). Additive and pure; excluded from `report_hash`.
pub fn ReportInput::with_usage_accounting(
  self : ReportInput,
  accounting : UsageAccounting,
) -> ReportInput {
  { ..self, usage_accounting: Some(accounting), }
}

///|
/// Attach the ADR-023 editorial-planning summary. Additive and pure; excluded
/// from `report_hash`.
pub fn ReportInput::with_editorial_planning(
  self : ReportInput,
  summary : EditorialPlanningSummary,
) -> ReportInput {
  { ..self, editorial_planning: Some(summary), }
}

///|
/// Attach the additive ADR-033 generation summary.
pub fn ReportInput::with_generation(
  self : ReportInput,
  summary : GenerationSummary,
) -> ReportInput {
  { ..self, generation: Some(summary), }
}

///|
/// Attach the additive ADR-043 reasoning diagnostics summary (non-hash).
pub fn ReportInput::with_reasoning_diagnostics(
  self : ReportInput,
  summary : ReasoningDiagnosticsSummary,
) -> ReportInput {
  { ..self, reasoning_diagnostics: Some(summary), }
}

///|
/// A complete report bound to a snapshot.
///
/// The commit and snapshot id come from the snapshot, so the report can never
/// claim a commit that the analyzed inventory did not observe.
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
/// Build the final report by aggregating coverage against `snapshot` and
/// computing the deterministic `report_hash`.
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
/// Return a copy of this report with the legacy-layout flag set (ADR-016).
/// Recomputes `report_hash` because the flag is part of the hashed semantics.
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
/// Whether a legacy flat output layout was detected in this run.
pub fn Report::legacy_layout_detected(self : Report) -> Bool {
  self.input.legacy_layout_detected
}

///|
/// Whether the run contracted the default coverage (ADR-015).
pub fn Report::scope_contracted(self : Report) -> Bool {
  self.input.scope_contracted
}

///|
/// Product package roots with a dedicated included deep page (sorted).
pub fn Report::deep_packages(self : Report) -> Array[String] {
  self.input.deep_packages.copy()
}

///|
/// Product package roots merged as thin pages (sorted).
pub fn Report::thin_packages(self : Report) -> Array[String] {
  self.input.thin_packages.copy()
}

///|
/// Product package roots listed in the included other-modules index page
/// (sorted; empty when no index page exists).
pub fn Report::listed_packages(self : Report) -> Array[String] {
  self.input.listed_packages.copy()
}

///|
/// The report schema version.
pub fn Report::schema_version(self : Report) -> Int32 {
  self.schema_version
}

///|
/// The generated tool version.
pub fn Report::tool_version(self : Report) -> String {
  self.input.tool_version
}

///|
/// The model identifier.
pub fn Report::model(self : Report) -> String {
  self.input.model
}

///|
/// The provider identifier.
pub fn Report::provider(self : Report) -> String {
  self.input.provider
}

///|
/// The output language.
pub fn Report::language(self : Report) -> String {
  self.input.language
}

///|
/// The caller-supplied generation timestamp. Serialized but excluded from
/// `report_hash`.
pub fn Report::generated_at(self : Report) -> String {
  self.input.generated_at
}

///|
/// The caller-supplied run identifier. Serialized but excluded from
/// `report_hash`.
pub fn Report::run_id(self : Report) -> String {
  self.input.run_id
}

///|
/// The analyzed commit, or `None` for a local-directory snapshot.
pub fn Report::commit(self : Report) -> String? {
  self.commit
}

///|
/// Why `commit` is absent, or `None` when a commit is present. A local
/// directory snapshot has no commit by construction and records
/// `local-directory-no-commit` instead of a bare unexplained null.
pub fn Report::commit_reason(self : Report) -> String? {
  self.commit_reason
}

///|
/// The snapshot identity the report covers.
pub fn Report::snapshot_id(self : Report) -> String {
  self.snapshot_id
}

///|
/// The page plan and outcome.
pub fn Report::pages(self : Report) -> PageReport {
  self.input.pages
}

///|
/// Phase timings in stable phase-name order.
pub fn Report::phases(self : Report) -> ArrayView[PhaseTiming] {
  self.input.phases.clamped_view()
}

///|
/// Token usage and estimated cost.
pub fn Report::usage(self : Report) -> Usage {
  self.input.usage
}

///|
/// The aggregated four-family validation summary.
pub fn Report::validation(self : Report) -> ValidationSummary {
  self.input.validation
}

///|
/// The aggregated coverage summary.
pub fn Report::coverage(self : Report) -> CoverageSummary {
  self.coverage
}

///|
/// The user price-table provenance that priced the run, or `None` when no
/// price row was applied (product-spec §10.2). Serialized as `"pricing"` and
/// excluded from `report_hash` (configuration provenance, like
/// `generated_at`).
pub fn Report::pricing(self : Report) -> PricingProvenance? {
  self.input.pricing
}

///|
/// The pre-send sensitive-scan aggregate (product-spec §10.3), or `None` when
/// the caller never ran/attached the scan. Serialized as `"sensitive_scan"`
/// and included in `report_hash` (the counts are content-derived semantics,
/// not configuration).
pub fn Report::sensitive_scan(self : Report) -> SensitiveScanSummary? {
  self.input.sensitive_scan
}

///|
/// Package-visibility summary (L3-4), or `None` when not attached.
pub fn Report::package_visibility(self : Report) -> PackageVisibilitySummary? {
  self.input.package_visibility
}

///|
/// Citation-quality summary (L3-5), or `None` when not attached.
pub fn Report::citation_quality(self : Report) -> CitationQualitySummary? {
  self.input.citation_quality
}

///|
/// Symbol/reference extraction summary (ADR-014), or `None` when not attached.
pub fn Report::symbols(self : Report) -> SymbolSummary? {
  self.input.symbols
}

///|
/// Cost/usage accounting breakdown (ADR-019), or `None` when not attached.
pub fn Report::usage_accounting(self : Report) -> UsageAccounting? {
  self.input.usage_accounting
}

///|
/// Editorial-planning summary when `--planning llm` ran, else `None`.
pub fn Report::editorial_planning(self : Report) -> EditorialPlanningSummary? {
  self.input.editorial_planning
}

///|
/// The additive ADR-033 generation summary when present.
pub fn Report::generation(self : Report) -> GenerationSummary? {
  self.input.generation
}

///|
/// The additive ADR-043 reasoning diagnostics summary when present.
pub fn Report::reasoning_diagnostics(
  self : Report,
) -> ReasoningDiagnosticsSummary? {
  self.input.reasoning_diagnostics
}

///|
/// Warnings in stable text order. Treated as a set: blanks are dropped and
/// duplicates collapse; encode occurrence counts in the message text if
/// needed.
pub fn Report::warnings(self : Report) -> ArrayView[String] {
  self.input.warnings.clamped_view()
}

///|
/// Warnings grouped by category (L3-6; category x count x samples). The
/// raw `warnings` array stays present for existing consumers.
pub fn Report::warning_groups(self : Report) -> Array[WarningGroup] {
  group_warnings(self.input.warnings)
}

///|
/// Errors in stable text order. Treated as a set: blanks are dropped and
/// duplicates collapse; encode occurrence counts in the message text if
/// needed.
pub fn Report::errors(self : Report) -> ArrayView[String] {
  self.input.errors.clamped_view()
}

///|
/// Whether the run stopped because the cost cap was reached.
pub fn Report::cost_capped(self : Report) -> Bool {
  self.input.cost_capped
}

///|
/// Whether the run produced a partial result.
pub fn Report::partial(self : Report) -> Bool {
  self.input.partial
}

///|
/// The deterministic report identity hash (`fnv1a32:` plus eight lowercase
/// hexadecimal digits).
///
/// It covers semantic fields only. Changing `generated_at`, `run_id`, phase
/// timings, warning/error order or the estimated cost never changes it. The
/// analyzed path set and the skipped path/reason set are included, so a report
/// that analyzed different files is a different report even when the coverage
/// counts coincide.
pub fn Report::report_hash(self : Report) -> String {
  self.report_hash
}

///|
/// Serialize the report to deterministic JSON (canonical field order, no
/// insignificant whitespace). The same input always yields byte-equal output.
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
  // Additive schema-v1 member (product-spec §8.4: new fields never break old
  // consumers). It is appended last so every pre-existing key keeps its offset
  // order.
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
  // ADR-015 additive scope-contraction report fields.
  out = out + ",\"scope_contracted\":" + input.scope_contracted.to_string()
  out = out + ",\"deep_packages\":" + json_string_array(input.deep_packages)
  out = out + ",\"thin_packages\":" + json_string_array(input.thin_packages)
  out = out + ",\"listed_packages\":" + json_string_array(input.listed_packages)
  // Additive ADR-019 member appended last; deliberately excluded from
  // `report_hash` (cost/accounting metadata, like estimated cost).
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
/// Derive the explicit reason a snapshot has no commit. Never fabricates a
/// commit: a local directory is commit-less by definition.
fn snapshot_commit_reason(snapshot : @model.Snapshot) -> String? {
  snapshot.commit_reason()
}

///|
/// Stable warning category for the L3-6 aggregation ("category x count x
/// samples"). Pure text classification over the already deterministic warning
/// strings; no message content is altered or dropped.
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
/// One grouped warning entry: category, occurrence count and up to three
/// deterministic samples (the first messages in sorted order).
#derive(Eq, Debug)
pub struct WarningGroup {
  category : String
  count : Int32
  samples : Array[String]
}

///|
/// The group category.
pub fn WarningGroup::category(self : WarningGroup) -> String {
  self.category
}

///|
/// Number of warnings in the group.
pub fn WarningGroup::count(self : WarningGroup) -> Int32 {
  self.count
}

///|
/// Up to three representative warning samples (sorted, deterministic).
pub fn WarningGroup::samples(self : WarningGroup) -> Array[String] {
  self.samples.copy()
}

///|
/// Aggregate warnings by category (category x count x samples), sorted by
/// category name. Deterministic for equal warning sets.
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
/// Serialize grouped warnings for `report.json` (L3-6 additive member).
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
/// The canonical payload hashed into `report_hash`.
///
/// Deliberately omitted: `generated_at`, `run_id`, `phases` (timings),
/// `estimated_cost_micros`, the `usage_accounting` breakdown (ADR-019) and the
/// `pricing` provenance. The price-table source/update time describes
/// configuration, not generated content: the same page set priced by a newer
/// table is still the same report identity, exactly like a retimestamped run.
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
/// Serialize one editorial-planning summary as a compact JSON object.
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
/// Serialize the page report object.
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
/// Serialize an array view of strings as a JSON array.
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
/// Serialize the phase timing array.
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
/// Serialize the usage object.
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
/// Serialize the additive ADR-019 usage accounting object: `null` when absent,
/// otherwise a fixed-key-order object with the committed/estimated/unknown
/// breakdown. Carries numeric counts and a fixed status string only.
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
/// Serialize the price-table provenance object. Absent provenance is an
/// explicit `null` (never a fabricated source) and the member is always
/// present, so a consumer can distinguish "no price table applied" from an
/// older report that predates the member.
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
/// Serialize one error/warning tally.
fn counts_json(counts : ValidationCounts) -> String {
  "{\"errors\":" +
  counts.errors.to_string() +
  ",\"warnings\":" +
  counts.warnings.to_string() +
  "}"
}

///|
/// Serialize the validation summary object.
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
/// Serialize the coverage summary object.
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
/// Serialize the coverage path/reason identity used by `report_hash`.
/// Counts alone are not enough: analyzing a different set of files with the
/// same eligible/analyzed/skipped totals must produce a different hash.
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
/// Normalize a list of page ids: validate repository-relative path shape, then
/// sort and de-duplicate.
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
/// Normalize structured page outcomes: validate every page id, sort by page id
/// and reject duplicate ids (ambiguous: one page cannot have two dispositions).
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
/// Whether a page id is a repository-relative path identity. Uses the shared
/// `RepoPath` grammar (rejects absolute paths, drive letters, backslashes and
/// empty/dot segments) and additionally rejects raw HTML delimiters.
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
/// Normalize a list of package/language/phase names: validate, sort and
/// de-duplicate.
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
/// Copy, sort lexicographically and de-duplicate a string list. The caller's
/// array is never mutated.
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
/// Whether a sorted string array contains `value`.
fn contains_name(items : Array[String], value : String) -> Bool {
  match items.search_by(fn(candidate) { candidate == value }) {
    Some(_) => true
    None => false
  }
}

///|
/// Sort and de-duplicate phase timings; duplicate phase names are ambiguous
/// input and rejected.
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
/// Normalize free-form messages: drop blanks, sort and de-duplicate. Sorting
/// removes the event order from the serialized report and from `report_hash`.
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
/// Validate a field that may be empty but must not contain control characters.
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
