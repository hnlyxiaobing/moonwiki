///|
#derive(Eq, Debug)
pub(all) enum ValidationCategory {
  References
  Links
  Mermaid
  Frontmatter
  Contract
}

///|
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
#derive(Eq, Debug)
pub(all) enum ValidationSeverity {
  Error
  Warning
}

///|
pub fn ValidationSeverity::to_string(self : ValidationSeverity) -> String {
  match self {
    Error => "error"
    Warning => "warning"
  }
}

///|
fn ValidationSeverity::rank(self : ValidationSeverity) -> Int32 {
  match self {
    Error => 0
    Warning => 1
  }
}

///|
#derive(Eq, Debug)
pub struct ValidationItem {
  category : ValidationCategory
  severity : ValidationSeverity
  code : String
  count : Int32
}

///|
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
pub fn ValidationItem::category(self : ValidationItem) -> ValidationCategory {
  self.category
}

///|
pub fn ValidationItem::severity(self : ValidationItem) -> ValidationSeverity {
  self.severity
}

///|
pub fn ValidationItem::code(self : ValidationItem) -> String {
  self.code
}

///|
pub fn ValidationItem::count(self : ValidationItem) -> Int32 {
  self.count
}

///|
#derive(Eq, Debug)
pub struct ValidationCounts {
  errors : Int32
  warnings : Int32
}

///|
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
pub fn ValidationCounts::errors(self : ValidationCounts) -> Int32 {
  self.errors
}

///|
pub fn ValidationCounts::warnings(self : ValidationCounts) -> Int32 {
  self.warnings
}

///|
pub fn ValidationCounts::total(self : ValidationCounts) -> Int64 {
  self.errors.to_int64() + self.warnings.to_int64()
}

///|
#derive(Eq, Debug)
pub struct ValidationSummary {
  references : ValidationCounts
  links : ValidationCounts
  mermaid : ValidationCounts
  frontmatter : ValidationCounts
  contract : ValidationCounts
  items : Array[ValidationItem]
  not_run : Array[ValidationCategory]
}

///|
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
pub fn ValidationSummary::not_run(
  self : ValidationSummary,
) -> ArrayView[ValidationCategory] {
  self.not_run.clamped_view()
}

///|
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
pub fn ValidationSummary::items(
  self : ValidationSummary,
) -> ArrayView[ValidationItem] {
  self.items.clamped_view()
}

///|
pub fn ValidationSummary::total_errors(self : ValidationSummary) -> Int64 {
  self.references.errors.to_int64() +
  self.links.errors.to_int64() +
  self.mermaid.errors.to_int64() +
  self.frontmatter.errors.to_int64() +
  self.contract.errors.to_int64()
}

///|
pub fn ValidationSummary::total_warnings(self : ValidationSummary) -> Int64 {
  self.references.warnings.to_int64() +
  self.links.warnings.to_int64() +
  self.mermaid.warnings.to_int64() +
  self.frontmatter.warnings.to_int64() +
  self.contract.warnings.to_int64()
}

///|
fn checked_count(value : Int64) -> Result[Int32, ReportingError] {
  if value < 0L || value > 2147483647L {
    Err(CountOverflow)
  } else {
    Ok(value.to_int())
  }
}

///|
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
fn same_key(a : ValidationItem, b : ValidationItem) -> Bool {
  a.category == b.category && a.severity == b.severity && a.code == b.code
}
