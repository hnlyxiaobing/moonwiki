// Quality metrics added additively to `report.json` (L3-4, L3-5).
//
// All values are deterministic aggregates over caller-supplied observations:
// no clock, no filesystem, no network and no floating-point formatting in the
// serialized output (ratios use integer basis points, 10000 = 100%).

///|
/// Package visibility summary (L3-4, ADR-015):
/// `(deep + thin + listed) / recognized`.
#derive(Eq, Debug)
pub struct PackageVisibilitySummary {
  recognized : Int32
  deep : Int32
  thin : Int32
  listed : Int32
  visible : Int32
  percent_bps : Int32
  complete : Bool
}

///|
/// Construct a validated package-visibility summary with no listed packages
/// (the historical three-argument shape keeps its meaning; ADR-015 adds the
/// additive `listed` member through [PackageVisibilitySummary::make_with_listed]).
pub fn PackageVisibilitySummary::make(
  recognized : Int32,
  deep : Int32,
  thin : Int32,
) -> Result[PackageVisibilitySummary, ReportingError] {
  PackageVisibilitySummary::make_with_listed(recognized, deep, thin, 0)
}

///|
/// Construct a validated package-visibility summary including the excluded
/// product packages kept visible by the other-modules index page (ADR-015).
pub fn PackageVisibilitySummary::make_with_listed(
  recognized : Int32,
  deep : Int32,
  thin : Int32,
  listed : Int32,
) -> Result[PackageVisibilitySummary, ReportingError] {
  if recognized < 0 {
    return Err(NegativeValue("package_visibility.recognized"))
  }
  if deep < 0 {
    return Err(NegativeValue("package_visibility.deep"))
  }
  if thin < 0 {
    return Err(NegativeValue("package_visibility.thin"))
  }
  if listed < 0 {
    return Err(NegativeValue("package_visibility.listed"))
  }
  let visible = deep + thin + listed
  if visible > recognized {
    return Err(InvalidText("package_visibility.visible exceeds recognized"))
  }
  let percent_bps = if recognized == 0 {
    10_000
  } else {
    visible * 10_000 / recognized
  }
  Ok(PackageVisibilitySummary::{
    recognized,
    deep,
    thin,
    listed,
    visible,
    percent_bps,
    complete: recognized == 0 || visible == recognized,
  })
}

///|
pub fn PackageVisibilitySummary::recognized(
  self : PackageVisibilitySummary,
) -> Int32 {
  self.recognized
}

///|
pub fn PackageVisibilitySummary::deep(self : PackageVisibilitySummary) -> Int32 {
  self.deep
}

///|
pub fn PackageVisibilitySummary::thin(self : PackageVisibilitySummary) -> Int32 {
  self.thin
}

///|
/// Number of excluded product packages kept visible by the other-modules index
/// page (ADR-015; 0 when none / no index page).
pub fn PackageVisibilitySummary::listed(
  self : PackageVisibilitySummary,
) -> Int32 {
  self.listed
}

///|
pub fn PackageVisibilitySummary::visible(
  self : PackageVisibilitySummary,
) -> Int32 {
  self.visible
}

///|
pub fn PackageVisibilitySummary::percent_bps(
  self : PackageVisibilitySummary,
) -> Int32 {
  self.percent_bps
}

///|
pub fn PackageVisibilitySummary::is_complete(
  self : PackageVisibilitySummary,
) -> Bool {
  self.complete
}

///|
/// Serialize package visibility; `null` when the caller did not attach one.
fn package_visibility_json(summary : PackageVisibilitySummary?) -> String {
  match summary {
    None => "null"
    Some(value) =>
      "{\"recognized\":" +
      value.recognized.to_string() +
      ",\"deep\":" +
      value.deep.to_string() +
      ",\"thin\":" +
      value.thin.to_string() +
      ",\"listed\":" +
      value.listed.to_string() +
      ",\"visible\":" +
      value.visible.to_string() +
      ",\"percent_bps\":" +
      value.percent_bps.to_string() +
      ",\"complete\":" +
      value.complete.to_string() +
      "}"
  }
}

///|
/// Per-page citation-quality metrics (L3-5).
///
/// `citations` counts every evidence reference occurrence across all
/// evidence-carrying blocks; `valid_citations` are those whose id resolves to
/// an accepted, snapshot-valid evidence item; `dangling_evidence_ids` is the
/// remainder. `source_citations` counts valid citations to source-code files
/// (`src/**` or a product-code extension). `diagrams` is the number of Mermaid
/// blocks and `sourced_diagrams` how many of them carry at least one evidence
/// id.
#derive(Eq, Debug)
pub struct CitationPageMetrics {
  page_id : String
  distinct_sources : Int32
  citations : Int32
  valid_citations : Int32
  dangling_evidence_ids : Int32
  source_citations : Int32
  diagrams : Int32
  sourced_diagrams : Int32
}

///|
/// Construct validated per-page citation metrics.
pub fn CitationPageMetrics::make(
  page_id : String,
  distinct_sources : Int32,
  citations : Int32,
  valid_citations : Int32,
  dangling_evidence_ids : Int32,
  source_citations : Int32,
  diagrams : Int32,
  sourced_diagrams : Int32,
) -> Result[CitationPageMetrics, ReportingError] {
  match require_text(page_id, "citation_quality.page_id") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if distinct_sources < 0 ||
    citations < 0 ||
    valid_citations < 0 ||
    dangling_evidence_ids < 0 ||
    source_citations < 0 ||
    diagrams < 0 ||
    sourced_diagrams < 0 {
    return Err(NegativeValue("citation_quality.page"))
  }
  if valid_citations + dangling_evidence_ids != citations {
    return Err(
      InvalidText("citation_quality.page citation counts inconsistent"),
    )
  }
  if source_citations > valid_citations {
    return Err(
      InvalidText("citation_quality.page source citations exceed valid"),
    )
  }
  if sourced_diagrams > diagrams {
    return Err(
      InvalidText("citation_quality.page sourced diagrams exceed total"),
    )
  }
  Ok(CitationPageMetrics::{
    page_id,
    distinct_sources,
    citations,
    valid_citations,
    dangling_evidence_ids,
    source_citations,
    diagrams,
    sourced_diagrams,
  })
}

///|
pub fn CitationPageMetrics::page_id(self : CitationPageMetrics) -> String {
  self.page_id
}

///|
pub fn CitationPageMetrics::distinct_sources(
  self : CitationPageMetrics,
) -> Int32 {
  self.distinct_sources
}

///|
pub fn CitationPageMetrics::citations(self : CitationPageMetrics) -> Int32 {
  self.citations
}

///|
pub fn CitationPageMetrics::valid_citations(
  self : CitationPageMetrics,
) -> Int32 {
  self.valid_citations
}

///|
pub fn CitationPageMetrics::dangling_evidence_ids(
  self : CitationPageMetrics,
) -> Int32 {
  self.dangling_evidence_ids
}

///|
pub fn CitationPageMetrics::source_citations(
  self : CitationPageMetrics,
) -> Int32 {
  self.source_citations
}

///|
pub fn CitationPageMetrics::diagrams(self : CitationPageMetrics) -> Int32 {
  self.diagrams
}

///|
pub fn CitationPageMetrics::sourced_diagrams(
  self : CitationPageMetrics,
) -> Int32 {
  self.sourced_diagrams
}

///|
/// Default source-citation-ratio threshold in basis points (ADR-017: 60%).
pub const DEFAULT_MIN_SOURCE_CITATION_RATIO_BPS : Int32 = 6_000

///|
/// Aggregate valid-citation denominator below which the source-ratio gate is
/// waived as insufficient sample (ADR-017).
pub const MIN_CITATION_GATE_DENOMINATOR : Int32 = 10

///|
/// Stable machine-readable code of the aggregate source-citation gate failure
/// (ADR-017).
pub const CITATION_SOURCE_RATIO_LOW_CODE : String = "citation_source_ratio_low"

///|
/// Per-page input of the aggregate source-citation-ratio gate (ADR-017).
///
/// `package_identity` is true only for package-identity DocKinds
/// (Overview/Architecture/Layer/Module/Flow/Api); documentation-signal pages
/// pass false and never enter the numerator/denominator. `has_source_evidence`
/// is true when the page's evidence pool contains at least one source-code path
/// (`src/**` or a product-code extension); a page without any source evidence
/// is exempt as a whole. A page with source evidence but no citations is still
/// eligible (its empty/unsourced state is handled by the existing contract and
/// audit gates, not by exempting it here).
#derive(Eq, Debug)
pub struct CitationGatePage {
  page_id : String
  package_identity : Bool
  has_source_evidence : Bool
  valid_citations : Int32
  source_citations : Int32
}

///|
/// Construct a validated gate page input.
pub fn CitationGatePage::make(
  page_id : String,
  package_identity : Bool,
  has_source_evidence : Bool,
  valid_citations : Int32,
  source_citations : Int32,
) -> Result[CitationGatePage, ReportingError] {
  match require_text(page_id, "citation_gate.page_id") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if valid_citations < 0 || source_citations < 0 {
    return Err(NegativeValue("citation_gate.page"))
  }
  if source_citations > valid_citations {
    return Err(InvalidText("citation_gate.page source citations exceed valid"))
  }
  Ok(CitationGatePage::{
    page_id,
    package_identity,
    has_source_evidence,
    valid_citations,
    source_citations,
  })
}

///|
pub fn CitationGatePage::page_id(self : CitationGatePage) -> String {
  self.page_id
}

///|
pub fn CitationGatePage::package_identity(self : CitationGatePage) -> Bool {
  self.package_identity
}

///|
pub fn CitationGatePage::has_source_evidence(self : CitationGatePage) -> Bool {
  self.has_source_evidence
}

///|
pub fn CitationGatePage::valid_citations(self : CitationGatePage) -> Int32 {
  self.valid_citations
}

///|
pub fn CitationGatePage::source_citations(self : CitationGatePage) -> Int32 {
  self.source_citations
}

///|
/// Aggregate verdict of the source-citation-ratio gate (ADR-017).
///
/// `ratio_bps` is the floor of `numerator * 10000 / denominator` (0 when the
/// denominator is 0). `waived` is true when the aggregate valid-citation
/// denominator is below [MIN_CITATION_GATE_DENOMINATOR]; a waived gate never
/// blocks. `threshold_bps` 0 explicitly disables the gate (ratio >= 0 always
/// passes) while still recording the aggregate numbers. `code` is the stable
/// `citation_source_ratio_low` token on failure and empty otherwise.
#derive(Eq, Debug)
pub struct CitationSourceGate {
  threshold_bps : Int32
  eligible_pages : Int32
  exempt_pages : Int32
  numerator : Int32
  denominator : Int32
  ratio_bps : Int32
  waived : Bool
  passed : Bool
  code : String
}

///|
/// Evaluate the aggregate source-citation-ratio gate over per-page inputs.
///
/// Pure and deterministic: pages are sorted by page id, duplicate ids are
/// rejected, documentation-signal pages are ignored, pages whose evidence pool
/// has no source-code path are counted as `exempt_pages`, and the remaining
/// pages aggregate `valid_citations` (denominator) and `source_citations`
/// (numerator). A denominator below 10 waives the gate. Passing uses the exact
/// integer inequality `numerator * 10000 >= threshold_bps * denominator`, so a
/// ratio exactly equal to the threshold passes.
pub fn CitationSourceGate::evaluate(
  threshold_bps : Int32,
  pages : Array[CitationGatePage],
) -> Result[CitationSourceGate, ReportingError] {
  if threshold_bps < 0 || threshold_bps > 10_000 {
    return Err(InvalidText("citation_gate.threshold_bps must be in [0, 10000]"))
  }
  let sorted = pages.copy()
  sorted.sort_by(fn(a, b) { a.page_id.lexical_compare(b.page_id) })
  let mut eligible_pages : Int32 = 0
  let mut exempt_pages : Int32 = 0
  let mut numerator : Int32 = 0
  let mut denominator : Int32 = 0
  let mut last_id = ""
  let mut first = true
  for page in sorted {
    if !first && page.page_id == last_id {
      return Err(InvalidText("citation_gate duplicate page id"))
    }
    first = false
    last_id = page.page_id
    if !page.package_identity {
      continue
    }
    if !page.has_source_evidence {
      exempt_pages = exempt_pages + 1
      continue
    }
    eligible_pages = eligible_pages + 1
    numerator = numerator + page.source_citations
    denominator = denominator + page.valid_citations
  }
  let ratio_bps = if denominator <= 0 {
    0
  } else {
    (numerator.to_int64() * 10_000L / denominator.to_int64()).to_int()
  }
  let waived = denominator < MIN_CITATION_GATE_DENOMINATOR
  let passed = waived ||
    numerator.to_int64() * 10_000L >=
    threshold_bps.to_int64() * denominator.to_int64()
  let code = if passed { "" } else { CITATION_SOURCE_RATIO_LOW_CODE }
  Ok(CitationSourceGate::{
    threshold_bps,
    eligible_pages,
    exempt_pages,
    numerator,
    denominator,
    ratio_bps,
    waived,
    passed,
    code,
  })
}

///|
pub fn CitationSourceGate::threshold_bps(self : CitationSourceGate) -> Int32 {
  self.threshold_bps
}

///|
pub fn CitationSourceGate::eligible_pages(self : CitationSourceGate) -> Int32 {
  self.eligible_pages
}

///|
pub fn CitationSourceGate::exempt_pages(self : CitationSourceGate) -> Int32 {
  self.exempt_pages
}

///|
pub fn CitationSourceGate::numerator(self : CitationSourceGate) -> Int32 {
  self.numerator
}

///|
pub fn CitationSourceGate::denominator(self : CitationSourceGate) -> Int32 {
  self.denominator
}

///|
pub fn CitationSourceGate::ratio_bps(self : CitationSourceGate) -> Int32 {
  self.ratio_bps
}

///|
pub fn CitationSourceGate::waived(self : CitationSourceGate) -> Bool {
  self.waived
}

///|
pub fn CitationSourceGate::passed(self : CitationSourceGate) -> Bool {
  self.passed
}

///|
pub fn CitationSourceGate::code(self : CitationSourceGate) -> String {
  self.code
}

///|
/// Stable aggregate failure detail: `citation_source_ratio_low at aggregate:
/// threshold_bps=... eligible_pages=... exempt_pages=... numerator=...
/// denominator=... ratio_bps=...`. Contains aggregate numbers only, never page
/// text, paths or credentials.
pub fn CitationSourceGate::failure_detail(self : CitationSourceGate) -> String {
  CITATION_SOURCE_RATIO_LOW_CODE +
  " at aggregate: threshold_bps=" +
  self.threshold_bps.to_string() +
  " eligible_pages=" +
  self.eligible_pages.to_string() +
  " exempt_pages=" +
  self.exempt_pages.to_string() +
  " numerator=" +
  self.numerator.to_string() +
  " denominator=" +
  self.denominator.to_string() +
  " ratio_bps=" +
  self.ratio_bps.to_string()
}

///|
/// Serialize the gate object with a fixed key order; `null` when absent.
fn citation_gate_json(gate : CitationSourceGate?) -> String {
  match gate {
    None => "null"
    Some(value) =>
      "{\"threshold_bps\":" +
      value.threshold_bps.to_string() +
      ",\"eligible_pages\":" +
      value.eligible_pages.to_string() +
      ",\"exempt_pages\":" +
      value.exempt_pages.to_string() +
      ",\"numerator\":" +
      value.numerator.to_string() +
      ",\"denominator\":" +
      value.denominator.to_string() +
      ",\"ratio_bps\":" +
      value.ratio_bps.to_string() +
      ",\"waived\":" +
      value.waived.to_string() +
      ",\"passed\":" +
      value.passed.to_string() +
      ",\"code\":" +
      json_string(value.code) +
      "}"
  }
}

///|
/// Aggregated citation-quality metrics across accepted pages (L3-5).
#derive(Eq, Debug)
pub struct CitationQualitySummary {
  pages : Array[CitationPageMetrics]
  total_citations : Int32
  valid_citations : Int32
  dangling_evidence_ids : Int32
  source_citations : Int32
  valid_rate_bps : Int32
  source_ratio_bps : Int32
  diagrams : Int32
  sourced_diagrams : Int32
  diagram_source_coverage_bps : Int32
  /// Aggregate source-citation-ratio gate verdict (ADR-017), attached
  /// additively with [CitationQualitySummary::with_gate]. Serialized as
  /// `"gate":null` when absent.
  gate : CitationSourceGate?
}

///|
fn rate_bps(numerator : Int32, denominator : Int32) -> Int32 {
  if denominator <= 0 {
    0
  } else {
    numerator * 10_000 / denominator
  }
}

///|
/// Aggregate per-page citation metrics deterministically (sorted by page id).
pub fn CitationQualitySummary::from_pages(
  pages : Array[CitationPageMetrics],
) -> Result[CitationQualitySummary, ReportingError] {
  let sorted = pages.copy()
  sorted.sort_by(fn(a, b) { a.page_id.lexical_compare(b.page_id) })
  let mut total_citations : Int32 = 0
  let mut valid_citations : Int32 = 0
  let mut dangling : Int32 = 0
  let mut source_citations : Int32 = 0
  let mut diagrams : Int32 = 0
  let mut sourced_diagrams : Int32 = 0
  let unique : Array[CitationPageMetrics] = []
  for entry in sorted {
    let last = unique.length() - 1
    if last >= 0 && unique[last].page_id == entry.page_id {
      return Err(InvalidText("citation_quality duplicate page id"))
    }
    unique.push(entry)
    total_citations = total_citations + entry.citations
    valid_citations = valid_citations + entry.valid_citations
    dangling = dangling + entry.dangling_evidence_ids
    source_citations = source_citations + entry.source_citations
    diagrams = diagrams + entry.diagrams
    sourced_diagrams = sourced_diagrams + entry.sourced_diagrams
  }
  let diagram_coverage = if diagrams == 0 {
    10_000
  } else {
    rate_bps(sourced_diagrams, diagrams)
  }
  Ok(CitationQualitySummary::{
    pages: unique,
    total_citations,
    valid_citations,
    dangling_evidence_ids: dangling,
    source_citations,
    valid_rate_bps: rate_bps(valid_citations, total_citations),
    source_ratio_bps: rate_bps(source_citations, total_citations),
    diagrams,
    sourced_diagrams,
    diagram_source_coverage_bps: diagram_coverage,
    gate: None,
  })
}

///|
/// Attach the aggregate source-citation-ratio gate verdict (ADR-017).
/// Additive and pure: without it the summary serializes `"gate":null` and
/// every pre-existing field/hash relationship is unchanged.
pub fn CitationQualitySummary::with_gate(
  self : CitationQualitySummary,
  gate : CitationSourceGate,
) -> CitationQualitySummary {
  { ..self, gate: Some(gate), }
}

///|
/// The attached aggregate source-citation-ratio gate verdict, or `None`.
pub fn CitationQualitySummary::gate(
  self : CitationQualitySummary,
) -> CitationSourceGate? {
  self.gate
}

///|
pub fn CitationQualitySummary::pages(
  self : CitationQualitySummary,
) -> Array[CitationPageMetrics] {
  self.pages.copy()
}

///|
pub fn CitationQualitySummary::total_citations(
  self : CitationQualitySummary,
) -> Int32 {
  self.total_citations
}

///|
pub fn CitationQualitySummary::valid_citations(
  self : CitationQualitySummary,
) -> Int32 {
  self.valid_citations
}

///|
pub fn CitationQualitySummary::dangling_evidence_ids(
  self : CitationQualitySummary,
) -> Int32 {
  self.dangling_evidence_ids
}

///|
pub fn CitationQualitySummary::source_citations(
  self : CitationQualitySummary,
) -> Int32 {
  self.source_citations
}

///|
/// Valid citation rate in basis points (0–10000).
pub fn CitationQualitySummary::valid_rate_bps(
  self : CitationQualitySummary,
) -> Int32 {
  self.valid_rate_bps
}

///|
/// Source-code citation share in basis points (0–10000).
pub fn CitationQualitySummary::source_ratio_bps(
  self : CitationQualitySummary,
) -> Int32 {
  self.source_ratio_bps
}

///|
pub fn CitationQualitySummary::diagrams(self : CitationQualitySummary) -> Int32 {
  self.diagrams
}

///|
pub fn CitationQualitySummary::sourced_diagrams(
  self : CitationQualitySummary,
) -> Int32 {
  self.sourced_diagrams
}

///|
/// Diagram-source coverage in basis points (10000 when there are no diagrams).
pub fn CitationQualitySummary::diagram_source_coverage_bps(
  self : CitationQualitySummary,
) -> Int32 {
  self.diagram_source_coverage_bps
}

///|
/// Serialize citation metrics; `null` when the caller did not attach them.
fn citation_quality_json(summary : CitationQualitySummary?) -> String {
  match summary {
    None => "null"
    Some(value) => {
      let mut out = "{\"pages\":["
      let mut first = true
      for page in value.pages {
        if !first {
          out = out + ","
        }
        first = false
        out = out +
          "{\"page_id\":" +
          json_string(page.page_id) +
          ",\"distinct_sources\":" +
          page.distinct_sources.to_string() +
          ",\"citations\":" +
          page.citations.to_string() +
          ",\"valid_citations\":" +
          page.valid_citations.to_string() +
          ",\"dangling_evidence_ids\":" +
          page.dangling_evidence_ids.to_string() +
          ",\"source_citations\":" +
          page.source_citations.to_string() +
          ",\"diagrams\":" +
          page.diagrams.to_string() +
          ",\"sourced_diagrams\":" +
          page.sourced_diagrams.to_string() +
          "}"
      }
      out = out + "],\"total_citations\":" + value.total_citations.to_string()
      out = out + ",\"valid_citations\":" + value.valid_citations.to_string()
      out = out +
        ",\"valid_citation_rate_bps\":" +
        value.valid_rate_bps.to_string()
      out = out +
        ",\"dangling_evidence_ids\":" +
        value.dangling_evidence_ids.to_string()
      out = out + ",\"source_citations\":" + value.source_citations.to_string()
      out = out +
        ",\"source_citation_ratio_bps\":" +
        value.source_ratio_bps.to_string()
      out = out + ",\"diagrams\":" + value.diagrams.to_string()
      out = out + ",\"sourced_diagrams\":" + value.sourced_diagrams.to_string()
      out +
      ",\"diagram_source_coverage_bps\":" +
      value.diagram_source_coverage_bps.to_string() +
      ",\"gate\":" +
      citation_gate_json(value.gate) +
      "}"
    }
  }
}
