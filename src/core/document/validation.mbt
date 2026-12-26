///|
#derive(Eq, Debug)
pub(all) enum ValidationSeverity {
  Blocking
  Warning
}

///|
pub fn ValidationSeverity::to_string(self : ValidationSeverity) -> String {
  match self {
    Blocking => "blocking"
    Warning => "warning"
  }
}

///|
#derive(Eq, Debug)
pub(all) enum ValidationCode {
  FactWithoutEvidence
  UnknownEvidenceId
  EvidenceRejected
  InsufficientSources
  SourcesWaived
  FrontmatterMissingField
  FrontmatterTypeMismatch
  FrontmatterInvalidValue
  FrontmatterSourcesNotCanonical
  FrontmatterSystemOverride
  FrontmatterUnknownField
  UnsafeLink
  MermaidInvalid
  MermaidUnterminated
  FrontmatterMalformed
  ContractMissingSection
  ContractMissingDiagram
  ContractMissingSystemDiagram
  ContractDiagramWithoutEvidence
  ContractInsufficientSources
  ContractTooShort
  ContractMissingToc
  ContractTocMismatch
  ContractPlaceholderSections
  ContractSectionOrder
  ContractUnexpectedSection
  ContractAppendixMisplaced
  ContractSectionTooShort
  ContractPlaceholderRatio
  CitationMissing
  CitationLineMissing
  CitationMismatch
  CitationIdLeaked
}

///|
pub fn ValidationCode::to_string(self : ValidationCode) -> String {
  match self {
    FactWithoutEvidence => "fact_without_evidence"
    UnknownEvidenceId => "unknown_evidence_id"
    EvidenceRejected => "evidence_rejected"
    InsufficientSources => "insufficient_sources"
    SourcesWaived => "sources_waived"
    FrontmatterMissingField => "frontmatter_missing_field"
    FrontmatterTypeMismatch => "frontmatter_type_mismatch"
    FrontmatterInvalidValue => "frontmatter_invalid_value"
    FrontmatterSourcesNotCanonical => "frontmatter_sources_not_canonical"
    FrontmatterSystemOverride => "frontmatter_system_override"
    FrontmatterUnknownField => "frontmatter_unknown_field"
    UnsafeLink => "unsafe_link"
    MermaidInvalid => "mermaid_invalid"
    MermaidUnterminated => "mermaid_unterminated"
    FrontmatterMalformed => "frontmatter_malformed"
    ContractMissingSection => "contract_missing_section"
    ContractMissingDiagram => "contract_missing_diagram"
    ContractMissingSystemDiagram => "contract_missing_system_diagram"
    ContractDiagramWithoutEvidence => "contract_diagram_without_evidence"
    ContractInsufficientSources => "contract_insufficient_sources"
    ContractTooShort => "contract_too_short"
    ContractMissingToc => "contract_missing_toc"
    ContractTocMismatch => "contract_toc_mismatch"
    ContractPlaceholderSections => "contract_placeholder_sections"
    ContractSectionOrder => "contract_section_order"
    ContractUnexpectedSection => "contract_unexpected_section"
    ContractAppendixMisplaced => "contract_appendix_misplaced"
    ContractSectionTooShort => "contract_section_too_short"
    ContractPlaceholderRatio => "contract_placeholder_ratio"
    CitationMissing => "citation_missing"
    CitationLineMissing => "citation_line_missing"
    CitationMismatch => "citation_mismatch"
    CitationIdLeaked => "citation_id_leaked"
  }
}

///|
pub fn ValidationCode::is_completeness_advisory(self : ValidationCode) -> Bool {
  match self {
    ContractTooShort
    | ContractSectionTooShort
    | ContractInsufficientSources
    | ContractMissingDiagram
    | ContractPlaceholderSections => true
    _ => false
  }
}

///|
pub fn ValidationCode::severity(self : ValidationCode) -> ValidationSeverity {
  match self {
    SourcesWaived | ContractPlaceholderSections => Warning
    _ => Blocking
  }
}

///|
#derive(Eq, Debug)
pub struct ValidationIssue {
  code : ValidationCode
  location : String
  detail : String
}

///|
pub fn ValidationIssue::make(
  code : ValidationCode,
  location : String,
  detail : String,
) -> ValidationIssue {
  ValidationIssue::{ code, location, detail, }
}

///|
pub fn ValidationIssue::code(self : ValidationIssue) -> ValidationCode {
  self.code
}

///|
pub fn ValidationIssue::location(self : ValidationIssue) -> String {
  self.location
}

///|
pub fn ValidationIssue::detail(self : ValidationIssue) -> String {
  self.detail
}

///|
pub fn ValidationIssue::severity(self : ValidationIssue) -> ValidationSeverity {
  self.code.severity()
}

///|
pub fn ValidationIssue::render(self : ValidationIssue) -> String {
  self.severity().to_string() +
  "[" +
  self.code.to_string() +
  "] " +
  self.location +
  ": " +
  self.detail
}

///|
#derive(Eq, Debug)
pub struct SourceExemption {
  cited : Int32
  required : Int32
  available : Int32
}

///|
pub fn SourceExemption::make(
  cited : Int32,
  required : Int32,
  available : Int32,
) -> SourceExemption {
  SourceExemption::{ cited, required, available, }
}

///|
pub fn SourceExemption::cited(self : SourceExemption) -> Int32 {
  self.cited
}

///|
pub fn SourceExemption::required(self : SourceExemption) -> Int32 {
  self.required
}

///|
pub fn SourceExemption::available(self : SourceExemption) -> Int32 {
  self.available
}

///|
#derive(Eq, Debug)
pub struct ValidationReport {
  errors : Array[ValidationIssue]
  warnings : Array[ValidationIssue]
  source_exemption : SourceExemption?
}

///|
pub fn ValidationReport::empty() -> ValidationReport {
  ValidationReport::{ errors: [], warnings: [], source_exemption: None, }
}

///|
pub fn ValidationReport::make(
  errors : Array[ValidationIssue],
  warnings : Array[ValidationIssue],
  source_exemption? : SourceExemption,
) -> ValidationReport {
  ValidationReport::{ errors, warnings, source_exemption, }
}

///|
pub fn ValidationReport::errors(
  self : ValidationReport,
) -> ArrayView[ValidationIssue] {
  self.errors[:]
}

///|
pub fn ValidationReport::warnings(
  self : ValidationReport,
) -> ArrayView[ValidationIssue] {
  self.warnings[:]
}

///|
pub fn ValidationReport::source_exemption(
  self : ValidationReport,
) -> SourceExemption? {
  self.source_exemption
}

///|
pub fn ValidationReport::is_ok(self : ValidationReport) -> Bool {
  self.errors.length() == 0
}

///|
pub fn ValidationReport::merge(
  self : ValidationReport,
  other : ValidationReport,
) -> ValidationReport {
  let errors : Array[ValidationIssue] = []
  for issue in self.errors {
    errors.push(issue)
  }
  for issue in other.errors {
    errors.push(issue)
  }
  let warnings : Array[ValidationIssue] = []
  for issue in self.warnings {
    warnings.push(issue)
  }
  for issue in other.warnings {
    warnings.push(issue)
  }
  let exemption = match self.source_exemption {
    Some(e) => Some(e)
    None => other.source_exemption
  }
  ValidationReport::{ errors, warnings, source_exemption: exemption, }
}

///|
pub fn ValidationReport::render(self : ValidationReport) -> String {
  let mut out = ""
  for issue in self.errors {
    out = out + issue.render() + "\n"
  }
  for issue in self.warnings {
    out = out + issue.render() + "\n"
  }
  match self.source_exemption {
    Some(e) =>
      out = out +
        "exemption[sources] cited=" +
        e.cited.to_string() +
        " required=" +
        e.required.to_string() +
        " available=" +
        e.available.to_string() +
        "\n"
    None => ()
  }
  out
}
