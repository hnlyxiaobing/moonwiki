// Graded validation report shared by the reference, link, frontmatter and
// Mermaid validators (M1-core-document-002).
//
// A validation report is a deterministic value: validators append issues in a
// fixed traversal order, so validating the same input twice yields an `Eq`
// report. Errors are blocking (the page must not be published); warnings are
// advisory and may be degraded or recorded as an explicit exemption.

///|
/// Whether a validation issue blocks publication or is advisory.
#derive(Eq, Debug)
pub(all) enum ValidationSeverity {
  /// The page must not be published until the issue is resolved or repaired.
  Blocking
  /// The issue may be degraded, repaired once, or recorded as an exemption.
  Warning
}

///|
/// The canonical lowercase spelling of a severity (`blocking` / `warning`).
pub fn ValidationSeverity::to_string(self : ValidationSeverity) -> String {
  match self {
    Blocking => "blocking"
    Warning => "warning"
  }
}

///|
/// Stable machine-readable codes for validation issues.
///
/// The set is additive within `core:document@v1`; each code maps to a fixed
/// severity so a report's grading never depends on the caller.
#derive(Eq, Debug)
pub(all) enum ValidationCode {
  /// A `fact` claim carries no `evidence_id`.
  FactWithoutEvidence
  /// A claim refers to an `evidence_id` that the caller's evidence pool does
  /// not contain.
  UnknownEvidenceId
  /// The referenced evidence fails `@model.Snapshot::check_evidence` (path
  /// missing, file not eligible or content hash mismatch).
  EvidenceRejected
  /// The page cites fewer than the required number of distinct source files
  /// while the snapshot has enough eligible files.
  InsufficientSources
  /// The distinct-source rule was explicitly waived because the snapshot has
  /// fewer eligible files than required; recorded, never faked.
  SourcesWaived
  /// A required frontmatter field is absent.
  FrontmatterMissingField
  /// A frontmatter field has the wrong scalar type (for example a non-integer
  /// `order`).
  FrontmatterTypeMismatch
  /// A frontmatter field has an illegal value (slug, order range, generated_at
  /// format, confidence or single-line text).
  FrontmatterInvalidValue
  /// The frontmatter `sources` list is not in canonical (sorted, unique) order.
  FrontmatterSourcesNotCanonical
  /// A model-supplied frontmatter field disagrees with the system-injected
  /// value; the model may never override system metadata.
  FrontmatterSystemOverride
  /// The frontmatter carries a field outside the fixed schema.
  FrontmatterUnknownField
  /// A rendered Markdown fragment contains an unsafe or non-allowlisted link.
  UnsafeLink
  /// A Mermaid fenced block fails the restricted subset parser (unsupported
  /// kind, empty source, forbidden token or raw HTML).
  MermaidInvalid
  /// A Mermaid fenced block is opened but never closed.
  MermaidUnterminated
  /// The rendered frontmatter block is missing, unterminated or not in the
  /// canonical key/value shape produced by the renderer.
  FrontmatterMalformed
  /// A required section for the page's document kind is missing.
  ContractMissingSection
  /// A page kind that requires a diagram has fewer than the minimum count.
  ContractMissingDiagram
  /// An Architecture page must carry at least one evidence-bearing Mermaid
  /// diagram inside its anchored required section `架构概览` (ADR-008 C2,
  /// ADR-014).
  ContractMissingSystemDiagram
  /// A Mermaid diagram carries no evidence ids and therefore has no source.
  ContractDiagramWithoutEvidence
  /// A page contract requires more distinct source files than cited.
  ContractInsufficientSources
  /// A page body is shorter than the minimum character count for its kind.
  ContractTooShort
  /// A page that requires a table of contents has no `toc` block.
  ContractMissingToc
  /// The rendered table of contents does not match the page headings.
  ContractTocMismatch
  /// A required section is present only as a renderer placeholder paragraph
  /// (`待补充：<章节>。`) and carries no real content.
  ContractPlaceholderSections
  /// The body section sequence does not follow the fixed required order for
  /// the document kind.
  ContractSectionOrder
  /// A body heading outside the appendix is not a required section for the
  /// document kind (extra content belongs in the appendix).
  ContractUnexpectedSection
  /// The `补充说明` appendix is present more than once or is not the final H2
  /// group.
  ContractAppendixMisplaced
  /// A required section carries fewer real characters than the deterministic
  /// per-section minimum (ADR-012 §D).
  ContractSectionTooShort
  /// Placeholder paragraphs take up more than the allowed share of the
  /// required-section body (ADR-012 §D).
  ContractPlaceholderRatio
  /// A citation required by the page IR is absent from the rendered Markdown,
  /// or an evidence-bearing block has no visible source line (ADR-010 §D).
  CitationMissing
  /// A rendered citation label or href lacks its `path:Lstart-Lend` line
  /// range or `#Lstart-Lend` anchor (ADR-010 §D).
  CitationLineMissing
  /// A rendered citation contradicts the evidence (line range, anchor, label,
  /// path, resolver policy) or has no IR/evidence-pool basis (ADR-010 §D).
  CitationMismatch
  /// A bare evidence id or `#Lx-Ly` source anchor leaked into rendered text
  /// outside code fences, frontmatter and valid link targets (ADR-010 §D).
  CitationIdLeaked
}

///|
/// The canonical lowercase spelling of a validation code.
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
/// Whether a blocking contract code is an advisory completeness finding
/// (ADR-022). Hard trust/structural findings remain blocking; these codes
/// describe how complete a trust-verified page is and are accepted with a
/// warning under the default publish policy (strict mode can still enforce
/// them).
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
/// The severity that always applies to a code.
pub fn ValidationCode::severity(self : ValidationCode) -> ValidationSeverity {
  match self {
    SourcesWaived | ContractPlaceholderSections => Warning
    _ => Blocking
  }
}

///|
/// One validation finding.
///
/// `location` is a stable, machine-readable path such as `blocks[2].kind`,
/// `frontmatter.sources` or `links[0]`, so callers can locate the offending
/// content without parsing the prose `detail`.
#derive(Eq, Debug)
pub struct ValidationIssue {
  code : ValidationCode
  location : String
  detail : String
}

///|
/// Build an issue from a code, a stable location and a human-readable detail.
pub fn ValidationIssue::make(
  code : ValidationCode,
  location : String,
  detail : String,
) -> ValidationIssue {
  ValidationIssue::{ code, location, detail, }
}

///|
/// The machine-readable code of the issue.
pub fn ValidationIssue::code(self : ValidationIssue) -> ValidationCode {
  self.code
}

///|
/// The stable location of the issue.
pub fn ValidationIssue::location(self : ValidationIssue) -> String {
  self.location
}

///|
/// The human-readable diagnostic detail.
pub fn ValidationIssue::detail(self : ValidationIssue) -> String {
  self.detail
}

///|
/// The severity derived from the code.
pub fn ValidationIssue::severity(self : ValidationIssue) -> ValidationSeverity {
  self.code.severity()
}

///|
/// Render the issue as a single stable line:
/// `blocking[code] location: detail`.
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
/// An explicit record that the distinct-source requirement was waived.
///
/// This is recorded only when the snapshot itself has fewer eligible files than
/// the required minimum; the validator never fabricates citations to reach the
/// threshold. `cited` counts the distinct accepted source files the page really
/// cites, `required` is the policy minimum and `available` is the number of
/// eligible files in the snapshot.
#derive(Eq, Debug)
pub struct SourceExemption {
  cited : Int32
  required : Int32
  available : Int32
}

///|
/// Build a source exemption record.
pub fn SourceExemption::make(
  cited : Int32,
  required : Int32,
  available : Int32,
) -> SourceExemption {
  SourceExemption::{ cited, required, available, }
}

///|
/// Distinct source files the page really cites.
pub fn SourceExemption::cited(self : SourceExemption) -> Int32 {
  self.cited
}

///|
/// The policy minimum number of distinct source files.
pub fn SourceExemption::required(self : SourceExemption) -> Int32 {
  self.required
}

///|
/// Eligible files available in the snapshot.
pub fn SourceExemption::available(self : SourceExemption) -> Int32 {
  self.available
}

///|
/// A graded validation report.
///
/// `errors` blocks publication; `warnings` is advisory. Both lists preserve the
/// deterministic order in which the validator appended issues. `source_exemption`
/// is present only when the distinct-source rule was explicitly waived.
#derive(Eq, Debug)
pub struct ValidationReport {
  errors : Array[ValidationIssue]
  warnings : Array[ValidationIssue]
  source_exemption : SourceExemption?
}

///|
/// The empty report (no errors, no warnings, no exemption).
pub fn ValidationReport::empty() -> ValidationReport {
  ValidationReport::{ errors: [], warnings: [], source_exemption: None, }
}

///|
/// Build a report from already-graded issue lists and an optional exemption.
/// This is a low-level constructor; validators normally return reports directly.
pub fn ValidationReport::make(
  errors : Array[ValidationIssue],
  warnings : Array[ValidationIssue],
  source_exemption? : SourceExemption,
) -> ValidationReport {
  ValidationReport::{ errors, warnings, source_exemption, }
}

///|
/// The blocking errors in stable order (a view, not a copy).
pub fn ValidationReport::errors(
  self : ValidationReport,
) -> ArrayView[ValidationIssue] {
  self.errors[:]
}

///|
/// The advisory warnings in stable order (a view, not a copy).
pub fn ValidationReport::warnings(
  self : ValidationReport,
) -> ArrayView[ValidationIssue] {
  self.warnings[:]
}

///|
/// The explicit distinct-source exemption, if one was recorded.
pub fn ValidationReport::source_exemption(
  self : ValidationReport,
) -> SourceExemption? {
  self.source_exemption
}

///|
/// True when the report has no blocking errors.
pub fn ValidationReport::is_ok(self : ValidationReport) -> Bool {
  self.errors.length() == 0
}

///|
/// Concatenate two reports in argument order: `self` issues first, then
/// `other`. Exemptions are merged with the first present exemption winning, so
/// merging is deterministic and idempotent for the same inputs.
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
/// Render the report as stable lines: one line per error, then one line per
/// warning, then an optional `exemption[sources] ...` line. An empty report
/// renders as the empty string.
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
