// Quality metrics added additively to `report.json` (L3-4, L3-5).
//
// All values are deterministic aggregates over caller-supplied observations:
// no clock, no filesystem, no network and no floating-point formatting in the
// serialized output (ratios use integer basis points, 10000 = 100%).

///|
/// Package visibility summary (L3-4): `(deep + thin) / recognized`.
#derive(Eq, Debug)
pub struct PackageVisibilitySummary {
  recognized : Int32
  deep : Int32
  thin : Int32
  visible : Int32
  percent_bps : Int32
  complete : Bool
}

///|
/// Construct a validated package-visibility summary.
pub fn PackageVisibilitySummary::make(
  recognized : Int32,
  deep : Int32,
  thin : Int32,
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
  let visible = deep + thin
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
  })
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
      "}"
    }
  }
}
