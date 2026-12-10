// `.moonwiki/scope.json` contract (core:reporting@v1).
//
// The scope manifest records which packages were selected, why others were
// excluded, how the page budget was spent and the caller-computed package
// scores. Scores are integer basis points (0..=10000) so the serialized file
// never depends on floating-point formatting and stays byte-deterministic.
//
// This package only defines and validates the shape; package selection and
// scoring are owned by the planning stage, which injects the values.

///|
/// The `.moonwiki/scope.json` schema version emitted by this package.
pub const SCOPE_SCHEMA_VERSION : Int32 = 1

///|
/// How the package scope was chosen.
#derive(Eq, Debug)
pub(all) enum ScopeMode {
  /// Automatic selection by score and budget.
  Auto
  /// Force every package into scope.
  All
  /// Only changed packages (incremental update default).
  Changed
  /// Only packages matching the caller's explicit globs.
  Packages
}

///|
/// The canonical lowercase spelling of a scope mode.
pub fn ScopeMode::to_string(self : ScopeMode) -> String {
  match self {
    Auto => "auto"
    All => "all"
    Changed => "changed"
    Packages => "packages"
  }
}

///|
/// A caller-computed package score.
///
/// The score is an integer in basis points (one hundredth of a percent) in
/// `0..=10000`; the weighting rules live in the planner and are not duplicated
/// here.
#derive(Eq, Debug)
pub struct PackageScore {
  package_path : String
  score_basis_points : Int32
}

///|
/// Construct a validated package score.
pub fn PackageScore::make(
  package_path : String,
  score_basis_points : Int32,
) -> Result[PackageScore, ReportingError] {
  match require_text(package_path, "scope.score.package") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if score_basis_points < 0 {
    return Err(NegativeValue("scope.score.basis_points"))
  }
  if score_basis_points > 10000 {
    return Err(InvalidScope("score out of range: " + package_path))
  }
  Ok(PackageScore::{ package_path, score_basis_points, })
}

///|
/// The scored package path.
pub fn PackageScore::package_path(self : PackageScore) -> String {
  self.package_path
}

///|
/// The score in basis points (`0..=10000`).
pub fn PackageScore::score_basis_points(self : PackageScore) -> Int32 {
  self.score_basis_points
}

///|
/// A package that was excluded from deep generation, with the reason.
#derive(Eq, Debug)
pub struct ScopeExclusion {
  package_path : String
  reason : String
}

///|
/// Construct a validated exclusion record.
pub fn ScopeExclusion::make(
  package_path : String,
  reason : String,
) -> Result[ScopeExclusion, ReportingError] {
  match require_text(package_path, "scope.excluded.package") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match require_text(reason, "scope.excluded.reason") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(ScopeExclusion::{ package_path, reason, })
}

///|
/// The excluded package path.
pub fn ScopeExclusion::package_path(self : ScopeExclusion) -> String {
  self.package_path
}

///|
/// Why the package was excluded.
pub fn ScopeExclusion::reason(self : ScopeExclusion) -> String {
  self.reason
}

///|
/// The deterministic package-scope manifest.
///
/// Invariants enforced by `make`:
/// - `schema_version` is `SCOPE_SCHEMA_VERSION`;
/// - package paths are non-blank, control-free, sorted and duplicate-free;
/// - selected and excluded packages are disjoint;
/// - deep and thin pages are subsets of the selected packages and disjoint from
///   each other;
/// - every exclusion carries a non-blank reason;
/// - scores are unique per package and within `0..=10000`;
/// - `budget_pages` is non-negative.
#derive(Eq, Debug)
pub struct ScopeManifest {
  schema_version : Int32
  mode : ScopeMode
  selected_packages : Array[String]
  excluded : Array[ScopeExclusion]
  deep_packages : Array[String]
  thin_packages : Array[String]
  scores : Array[PackageScore]
  budget_pages : Int32
  contracted : Bool
}

///|
/// Construct a validated scope manifest.
pub fn ScopeManifest::make(
  schema_version : Int32,
  mode : ScopeMode,
  selected_packages : Array[String],
  excluded : Array[ScopeExclusion],
  deep_packages : Array[String],
  thin_packages : Array[String],
  scores : Array[PackageScore],
  budget_pages : Int32,
  contracted : Bool,
) -> Result[ScopeManifest, ReportingError] {
  if schema_version != SCOPE_SCHEMA_VERSION {
    return Err(UnsupportedSchemaVersion(schema_version))
  }
  let selected = match normalize_names(selected_packages, "scope.selected") {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  let deep = match normalize_names(deep_packages, "scope.deep") {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  let thin = match normalize_names(thin_packages, "scope.thin") {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  let excluded = match normalize_exclusions(excluded) {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  let scores = match normalize_scores(scores) {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  if budget_pages < 0 {
    return Err(NegativeValue("scope.budget_pages"))
  }
  for record in excluded {
    if contains_name(selected, record.package_path) {
      return Err(
        InvalidScope(
          "package both selected and excluded: " + record.package_path,
        ),
      )
    }
  }
  for entry in deep {
    if !contains_name(selected, entry) {
      return Err(InvalidScope("deep package not selected: " + entry))
    }
  }
  for entry in thin {
    if !contains_name(selected, entry) {
      return Err(InvalidScope("thin package not selected: " + entry))
    }
    if contains_name(deep, entry) {
      return Err(InvalidScope("package both deep and thin: " + entry))
    }
  }
  Ok(ScopeManifest::{
    schema_version,
    mode,
    selected_packages: selected,
    excluded,
    deep_packages: deep,
    thin_packages: thin,
    scores,
    budget_pages,
    contracted,
  })
}

///|
/// The manifest schema version.
pub fn ScopeManifest::schema_version(self : ScopeManifest) -> Int32 {
  self.schema_version
}

///|
/// How the scope was chosen.
pub fn ScopeManifest::mode(self : ScopeManifest) -> ScopeMode {
  self.mode
}

///|
/// Selected package paths in stable order.
pub fn ScopeManifest::selected_packages(
  self : ScopeManifest,
) -> ArrayView[String] {
  self.selected_packages.clamped_view()
}

///|
/// Excluded packages in stable package-path order.
pub fn ScopeManifest::excluded(
  self : ScopeManifest,
) -> ArrayView[ScopeExclusion] {
  self.excluded.clamped_view()
}

///|
/// Package paths that receive a deep page, in stable order.
pub fn ScopeManifest::deep_packages(self : ScopeManifest) -> ArrayView[String] {
  self.deep_packages.clamped_view()
}

///|
/// Package paths that only receive a thin/visibility page, in stable order.
pub fn ScopeManifest::thin_packages(self : ScopeManifest) -> ArrayView[String] {
  self.thin_packages.clamped_view()
}

///|
/// Package scores in stable package-path order.
pub fn ScopeManifest::scores(self : ScopeManifest) -> ArrayView[PackageScore] {
  self.scores.clamped_view()
}

///|
/// The maximum number of pages allowed by the plan budget.
pub fn ScopeManifest::budget_pages(self : ScopeManifest) -> Int32 {
  self.budget_pages
}

///|
/// Whether the scope was contracted from the automatic full selection.
pub fn ScopeManifest::contracted(self : ScopeManifest) -> Bool {
  self.contracted
}

///|
/// Serialize the scope manifest to deterministic JSON with a fixed field order.
pub fn ScopeManifest::to_json(self : ScopeManifest) -> String {
  let mut out = "{"
  out = out + "\"schema_version\":" + self.schema_version.to_string()
  out = out + ",\"mode\":" + json_string(self.mode.to_string())
  out = out +
    ",\"selected_packages\":" +
    json_string_array(self.selected_packages)
  out = out + ",\"excluded_packages\":["
  let mut first = true
  for record in self.excluded {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"package\":" +
      json_string(record.package_path) +
      ",\"reason\":" +
      json_string(record.reason) +
      "}"
  }
  out = out + "]"
  out = out + ",\"deep_packages\":" + json_string_array(self.deep_packages)
  out = out + ",\"thin_packages\":" + json_string_array(self.thin_packages)
  out = out + ",\"scores\":["
  first = true
  for score in self.scores {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"package\":" +
      json_string(score.package_path) +
      ",\"score_basis_points\":" +
      score.score_basis_points.to_string() +
      "}"
  }
  out = out + "]"
  out = out + ",\"budget_pages\":" + self.budget_pages.to_string()
  out = out + ",\"contracted\":" + self.contracted.to_string()
  out + "}"
}

///|
/// Sort and de-duplicate exclusion records by package path. A package excluded
/// twice is ambiguous input and rejected.
fn normalize_exclusions(
  items : Array[ScopeExclusion],
) -> Result[Array[ScopeExclusion], ReportingError] {
  let sorted = items.copy()
  sorted.sort_by(fn(a, b) { a.package_path.lexical_compare(b.package_path) })
  let unique : Array[ScopeExclusion] = []
  for item in sorted {
    let last = unique.length() - 1
    if last >= 0 && unique[last].package_path == item.package_path {
      return Err(InvalidScope("duplicate exclusion: " + item.package_path))
    }
    unique.push(item)
  }
  Ok(unique)
}

///|
/// Sort and de-duplicate scores by package path. A package scored twice is
/// ambiguous input and rejected.
fn normalize_scores(
  items : Array[PackageScore],
) -> Result[Array[PackageScore], ReportingError] {
  let sorted = items.copy()
  sorted.sort_by(fn(a, b) { a.package_path.lexical_compare(b.package_path) })
  let unique : Array[PackageScore] = []
  for item in sorted {
    let last = unique.length() - 1
    if last >= 0 && unique[last].package_path == item.package_path {
      return Err(InvalidScope("duplicate score: " + item.package_path))
    }
    unique.push(item)
  }
  Ok(unique)
}
