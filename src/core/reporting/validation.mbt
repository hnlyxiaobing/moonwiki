// Reporting-owned validation summary.
//
// The reference, link, frontmatter and Mermaid validators live in
// `core/document`, which this package deliberately does not import to preserve
// the dependency direction. Callers therefore inject per-item counts; this
// package only aggregates, sorts and serializes them. Unknown counts are never
// guessed or fabricated.

///|
/// The validation families reported by MoonWiki.
///
/// Variants are additive within `core:reporting@v1`; the rank is used only for
/// deterministic ordering and must not be treated as a public numeric value.
#derive(Eq, Debug)
pub(all) enum ValidationCategory {
  /// Evidence and citation validation.
  References
  /// Markdown link and raw-HTML validation.
  Links
  /// Mermaid diagram validation.
  Mermaid
  /// Frontmatter validation.
  Frontmatter
  /// Page-contract validation (required sections, diagrams, sources, length,
  /// TOC and rendered artifacts). Additive: added with the L3-2 gate wiring.
  Contract
}

///|
/// The canonical lowercase spelling of a validation category.
pub fn ValidationCategory::to_string(self : ValidationCategory) -> String {
  match self {
    References => "references"
    Links => "links"
    Mermaid => "mermaid"
    Frontmatter => "frontmatter"
    Contract => "contract"
  }
}

///|
/// Stable ordering rank of a category (references, links, mermaid,
/// frontmatter, contract).
fn ValidationCategory::rank(self : ValidationCategory) -> Int32 {
  match self {
    References => 0
    Links => 1
    Mermaid => 2
    Frontmatter => 3
    Contract => 4
  }
}

///|
/// Whether a validation item is blocking or advisory.
#derive(Eq, Debug)
pub(all) enum ValidationSeverity {
  /// A blocking error: the affected page must not be published.
  Error
  /// An advisory warning that is recorded in the report.
  Warning
}

///|
/// The canonical lowercase spelling of a severity (`error` / `warning`).
pub fn ValidationSeverity::to_string(self : ValidationSeverity) -> String {
  match self {
    Error => "error"
    Warning => "warning"
  }
}

///|
/// Stable ordering rank of a severity (errors before warnings).
fn ValidationSeverity::rank(self : ValidationSeverity) -> Int32 {
  match self {
    Error => 0
    Warning => 1
  }
}

///|
/// One injected validation tally: a stable code, its category, severity and a
/// strictly positive count.
///
/// Items with the same category, severity and code are aggregated by
/// `ValidationSummary::make`; counts are never invented.
#derive(Eq, Debug)
pub struct ValidationItem {
  category : ValidationCategory
  severity : ValidationSeverity
  code : String
  count : Int32
}

///|
/// Construct a validated validation item. `code` must be non-blank and free of
/// control characters; `count` must be at least 1 (a zero-count item would be a
/// fabricated entry).
pub fn ValidationItem::make(
  category : ValidationCategory,
  severity : ValidationSeverity,
  code : String,
  count : Int32,
) -> Result[ValidationItem, ReportingError] {
  match require_text(code, "validation.code") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if count < 0 {
    return Err(NegativeValue("validation.count"))
  }
  if count == 0 {
    return Err(ZeroCount("validation.count"))
  }
  Ok(ValidationItem::{ category, severity, code, count, })
}

///|
/// The validation family of this item.
pub fn ValidationItem::category(self : ValidationItem) -> ValidationCategory {
  self.category
}

///|
/// The severity of this item.
pub fn ValidationItem::severity(self : ValidationItem) -> ValidationSeverity {
  self.severity
}

///|
/// The stable machine-readable code of this item.
pub fn ValidationItem::code(self : ValidationItem) -> String {
  self.code
}

///|
/// The number of occurrences of this item (at least 1).
pub fn ValidationItem::count(self : ValidationItem) -> Int32 {
  self.count
}

///|
/// The error and warning totals of one validation family.
#derive(Eq, Debug)
pub struct ValidationCounts {
  errors : Int32
  warnings : Int32
}

///|
/// Construct a validated error/warning tally. Both values must be
/// non-negative.
pub fn ValidationCounts::make(
  errors : Int32,
  warnings : Int32,
) -> Result[ValidationCounts, ReportingError] {
  if errors < 0 {
    return Err(NegativeValue("validation.errors"))
  }
  if warnings < 0 {
    return Err(NegativeValue("validation.warnings"))
  }
  Ok(ValidationCounts::{ errors, warnings, })
}

///|
/// The number of blocking errors.
pub fn ValidationCounts::errors(self : ValidationCounts) -> Int32 {
  self.errors
}

///|
/// The number of advisory warnings.
pub fn ValidationCounts::warnings(self : ValidationCounts) -> Int32 {
  self.warnings
}

///|
/// The sum of errors and warnings as a 64-bit value (the sum of two `Int32`
/// maxima does not fit in `Int32`).
pub fn ValidationCounts::total(self : ValidationCounts) -> Int64 {
  self.errors.to_int64() + self.warnings.to_int64()
}

///|
/// Aggregated validation result injected by the caller.
///
/// Invariants enforced by `make`:
/// - every item count is at least 1;
/// - items are sorted by category, severity and code (stable order);
/// - items sharing category, severity and code are merged by summing counts;
/// - the per-family counts equal the sums of the merged items.
#derive(Eq, Debug)
pub struct ValidationSummary {
  references : ValidationCounts
  links : ValidationCounts
  mermaid : ValidationCounts
  frontmatter : ValidationCounts
  contract : ValidationCounts
  items : Array[ValidationItem]
  /// Validation families that were not executed for this run (their zero
  /// counts must not be read as a clean pass).
  not_run : Array[ValidationCategory]
}

///|
/// Build an aggregated summary from caller-injected items.
pub fn ValidationSummary::make(
  items : Array[ValidationItem],
) -> Result[ValidationSummary, ReportingError] {
  let sorted = items.copy()
  sorted.sort_by(fn(a, b) { compare_items(a, b) })
  let merged : Array[ValidationItem] = []
  for item in sorted {
    let last = merged.length() - 1
    if last >= 0 && same_key(merged[last], item) {
      let previous = merged[last]
      let total = previous.count.to_int64() + item.count.to_int64()
      if total > 2147483647L {
        return Err(CountOverflow)
      }
      merged[last] = ValidationItem::{
        category: previous.category,
        severity: previous.severity,
        code: previous.code,
        count: total.to_int(),
      }
    } else {
      merged.push(item)
    }
  }
  let errors : Array[Int64] = [0L, 0L, 0L, 0L, 0L]
  let warnings : Array[Int64] = [0L, 0L, 0L, 0L, 0L]
  for item in merged {
    let index = item.category.rank()
    let bucket = match item.severity {
      Error => errors
      Warning => warnings
    }
    bucket[index] = bucket[index] + item.count.to_int64()
  }
  let references_errors = match checked_count(errors[0]) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let references_warnings = match checked_count(warnings[0]) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let links_errors = match checked_count(errors[1]) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let links_warnings = match checked_count(warnings[1]) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let mermaid_errors = match checked_count(errors[2]) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let mermaid_warnings = match checked_count(warnings[2]) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let frontmatter_errors = match checked_count(errors[3]) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let frontmatter_warnings = match checked_count(warnings[3]) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let contract_errors = match checked_count(errors[4]) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let contract_warnings = match checked_count(warnings[4]) {
    Ok(value) => value
    Err(e) => return Err(e)
  }
  let summary = ValidationSummary::{
    references: ValidationCounts::{
      errors: references_errors,
      warnings: references_warnings,
    },
    links: ValidationCounts::{ errors: links_errors, warnings: links_warnings, },
    mermaid: ValidationCounts::{
      errors: mermaid_errors,
      warnings: mermaid_warnings,
    },
    frontmatter: ValidationCounts::{
      errors: frontmatter_errors,
      warnings: frontmatter_warnings,
    },
    contract: ValidationCounts::{
      errors: contract_errors,
      warnings: contract_warnings,
    },
    items: merged,
    not_run: [],
  }
  Ok(summary)
}

///|
/// A summary with zero errors, zero warnings and no items.
pub fn ValidationSummary::empty() -> ValidationSummary {
  ValidationSummary::{
    references: ValidationCounts::{ errors: 0, warnings: 0, },
    links: ValidationCounts::{ errors: 0, warnings: 0, },
    mermaid: ValidationCounts::{ errors: 0, warnings: 0, },
    frontmatter: ValidationCounts::{ errors: 0, warnings: 0, },
    contract: ValidationCounts::{ errors: 0, warnings: 0, },
    items: [],
    not_run: [],
  }
}

///|
/// The error/warning tally of one validation family.
pub fn ValidationSummary::counts(
  self : ValidationSummary,
  category : ValidationCategory,
) -> ValidationCounts {
  match category {
    References => self.references
    Links => self.links
    Mermaid => self.mermaid
    Frontmatter => self.frontmatter
    Contract => self.contract
  }
}

///|
/// Attach the validation families that were not executed (sorted in canonical
/// category order, de-duplicated). Additive: summaries built with `make` or
/// `empty` have an empty `not_run` list and keep their previous serialization
/// apart from the appended `"not_run":[]` member.
pub fn ValidationSummary::with_not_run(
  self : ValidationSummary,
  categories : Array[ValidationCategory],
) -> ValidationSummary {
  let sorted = categories.copy()
  sorted.sort_by(fn(a, b) {
    let ra = a.rank()
    let rb = b.rank()
    if ra < rb {
      -1
    } else if ra > rb {
      1
    } else {
      0
    }
  })
  let unique : Array[ValidationCategory] = []
  for category in sorted {
    let last = unique.length() - 1
    if last < 0 || unique[last] != category {
      unique.push(category)
    }
  }
  { ..self, not_run: unique, }
}

///|
/// Validation families that were not executed for this run.
pub fn ValidationSummary::not_run(
  self : ValidationSummary,
) -> ArrayView[ValidationCategory] {
  self.not_run.clamped_view()
}

///|
/// Whether a validation family was not executed (its zero counts are not a
/// clean-pass signal).
pub fn ValidationSummary::is_not_run(
  self : ValidationSummary,
  category : ValidationCategory,
) -> Bool {
  for item in self.not_run {
    if item == category {
      return true
    }
  }
  false
}

///|
/// The merged items in stable (category, severity, code) order.
pub fn ValidationSummary::items(
  self : ValidationSummary,
) -> ArrayView[ValidationItem] {
  self.items.clamped_view()
}

///|
/// The total number of blocking errors across all families (64-bit so the sum
/// of `Int32` maxima cannot overflow).
pub fn ValidationSummary::total_errors(self : ValidationSummary) -> Int64 {
  self.references.errors.to_int64() +
  self.links.errors.to_int64() +
  self.mermaid.errors.to_int64() +
  self.frontmatter.errors.to_int64() +
  self.contract.errors.to_int64()
}

///|
/// The total number of advisory warnings across all families (64-bit so the
/// sum of `Int32` maxima cannot overflow).
pub fn ValidationSummary::total_warnings(self : ValidationSummary) -> Int64 {
  self.references.warnings.to_int64() +
  self.links.warnings.to_int64() +
  self.mermaid.warnings.to_int64() +
  self.frontmatter.warnings.to_int64() +
  self.contract.warnings.to_int64()
}

///|
/// Narrow an aggregated 64-bit count back to `Int32`, rejecting values that
/// would silently truncate.
fn checked_count(value : Int64) -> Result[Int32, ReportingError] {
  if value < 0L || value > 2147483647L {
    Err(CountOverflow)
  } else {
    Ok(value.to_int())
  }
}

///|
/// Stable ordering of two validation items.
fn compare_items(a : ValidationItem, b : ValidationItem) -> Int32 {
  let ca = a.category.rank()
  let cb = b.category.rank()
  if ca < cb {
    return -1
  }
  if ca > cb {
    return 1
  }
  let sa = a.severity.rank()
  let sb = b.severity.rank()
  if sa < sb {
    return -1
  }
  if sa > sb {
    return 1
  }
  a.code.lexical_compare(b.code)
}

///|
/// Whether two items share the aggregation key (category, severity, code).
fn same_key(a : ValidationItem, b : ValidationItem) -> Bool {
  a.category == b.category && a.severity == b.severity && a.code == b.code
}
