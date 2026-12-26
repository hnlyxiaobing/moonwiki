///|
pub const SCOPE_SCHEMA_VERSION : Int32 = 1

///|
#derive(Eq, Debug)
pub(all) enum ScopeMode {
  Auto
  All
  Changed
  Packages
}

///|
pub fn ScopeMode::to_string(self : ScopeMode) -> String {
  match self {
    Auto => "auto"
    All => "all"
    Changed => "changed"
    Packages => "packages"
  }
}

///|
#derive(Eq, Debug)
pub struct PackageScore {
  package_path : String
  score_basis_points : Int32
}

///|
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
pub fn PackageScore::package_path(self : PackageScore) -> String {
  self.package_path
}

///|
pub fn PackageScore::score_basis_points(self : PackageScore) -> Int32 {
  self.score_basis_points
}

///|
#derive(Eq, Debug)
pub struct ScopeExclusion {
  package_path : String
  reason : String
}

///|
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
pub fn ScopeExclusion::package_path(self : ScopeExclusion) -> String {
  self.package_path
}

///|
pub fn ScopeExclusion::reason(self : ScopeExclusion) -> String {
  self.reason
}

///|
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
pub fn ScopeManifest::schema_version(self : ScopeManifest) -> Int32 {
  self.schema_version
}

///|
pub fn ScopeManifest::mode(self : ScopeManifest) -> ScopeMode {
  self.mode
}

///|
pub fn ScopeManifest::selected_packages(
  self : ScopeManifest,
) -> ArrayView[String] {
  self.selected_packages.clamped_view()
}

///|
pub fn ScopeManifest::excluded(
  self : ScopeManifest,
) -> ArrayView[ScopeExclusion] {
  self.excluded.clamped_view()
}

///|
pub fn ScopeManifest::deep_packages(self : ScopeManifest) -> ArrayView[String] {
  self.deep_packages.clamped_view()
}

///|
pub fn ScopeManifest::thin_packages(self : ScopeManifest) -> ArrayView[String] {
  self.thin_packages.clamped_view()
}

///|
pub fn ScopeManifest::scores(self : ScopeManifest) -> ArrayView[PackageScore] {
  self.scores.clamped_view()
}

///|
pub fn ScopeManifest::budget_pages(self : ScopeManifest) -> Int32 {
  self.budget_pages
}

///|
pub fn ScopeManifest::contracted(self : ScopeManifest) -> Bool {
  self.contracted
}

///|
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
