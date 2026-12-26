///|
#derive(Eq, Debug)
pub struct CoverageSkip {
  path : @model.RepoPath
  reason : String
}

///|
pub fn CoverageSkip::make(
  path : @model.RepoPath,
  reason : String,
) -> Result[CoverageSkip, ReportingError] {
  match require_text(reason, "coverage.reason") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(CoverageSkip::{ path, reason, })
}

///|
pub fn CoverageSkip::path(self : CoverageSkip) -> @model.RepoPath {
  self.path
}

///|
pub fn CoverageSkip::reason(self : CoverageSkip) -> String {
  self.reason
}

///|
#derive(Eq, Debug)
pub struct CoverageInput {
  analyzed : Array[@model.RepoPath]
  skipped : Array[CoverageSkip]
  indexed : Array[@model.RepoPath]
  documented : Array[@model.RepoPath]
  graph_analyzed : Array[@model.RepoPath]
}

///|
pub fn CoverageInput::make(
  analyzed : Array[@model.RepoPath],
  skipped : Array[CoverageSkip],
) -> CoverageInput {
  CoverageInput::{
    analyzed: analyzed.copy(),
    skipped: skipped.copy(),
    indexed: [],
    documented: [],
    graph_analyzed: [],
  }
}

///|
pub fn CoverageInput::with_indexed(
  self : CoverageInput,
  indexed : Array[@model.RepoPath],
) -> CoverageInput {
  { ..self, indexed: indexed.copy(), }
}

///|
pub fn CoverageInput::with_documented(
  self : CoverageInput,
  documented : Array[@model.RepoPath],
) -> CoverageInput {
  { ..self, documented: documented.copy(), }
}

///|
pub fn CoverageInput::with_graph_analyzed(
  self : CoverageInput,
  graph_analyzed : Array[@model.RepoPath],
) -> CoverageInput {
  { ..self, graph_analyzed: graph_analyzed.copy(), }
}

///|
pub fn CoverageInput::empty() -> CoverageInput {
  CoverageInput::{
    analyzed: [],
    skipped: [],
    indexed: [],
    documented: [],
    graph_analyzed: [],
  }
}

///|
pub fn CoverageInput::analyzed(
  self : CoverageInput,
) -> ArrayView[@model.RepoPath] {
  self.analyzed.clamped_view()
}

///|
pub fn CoverageInput::skipped(self : CoverageInput) -> ArrayView[CoverageSkip] {
  self.skipped.clamped_view()
}

///|
pub fn CoverageInput::indexed(
  self : CoverageInput,
) -> ArrayView[@model.RepoPath] {
  self.indexed.clamped_view()
}

///|
pub fn CoverageInput::documented(
  self : CoverageInput,
) -> ArrayView[@model.RepoPath] {
  self.documented.clamped_view()
}

///|
pub fn CoverageInput::graph_analyzed(
  self : CoverageInput,
) -> ArrayView[@model.RepoPath] {
  self.graph_analyzed.clamped_view()
}

///|
#derive(Eq, Debug)
pub struct ReasonCount {
  reason : String
  count : Int32
}

///|
pub fn ReasonCount::reason(self : ReasonCount) -> String {
  self.reason
}

///|
pub fn ReasonCount::count(self : ReasonCount) -> Int32 {
  self.count
}

///|
#derive(Eq, Debug)
pub struct CoverageUncovered {
  path : @model.RepoPath
  reason : String
}

///|
pub fn CoverageUncovered::path(self : CoverageUncovered) -> @model.RepoPath {
  self.path
}

///|
pub fn CoverageUncovered::reason(self : CoverageUncovered) -> String {
  self.reason
}

///|
#derive(Eq, Debug)
pub struct CoverageSummary {
  eligible : Int32
  analyzed : Int32
  skipped : Int32
  uncovered : Int32
  indexed : Int32
  documented : Int32
  graph_analyzed : Int32
  analyzed_paths : Array[@model.RepoPath]
  indexed_paths : Array[@model.RepoPath]
  documented_paths : Array[@model.RepoPath]
  graph_analyzed_paths : Array[@model.RepoPath]
  skipped_entries : Array[CoverageSkip]
  skipped_reasons : Array[ReasonCount]
  uncovered_entries : Array[CoverageUncovered]
  code_denominators : (Int32, Int32)?
}

///|
pub fn CoverageSummary::from_input(
  snapshot : @model.Snapshot,
  input : CoverageInput,
) -> Result[CoverageSummary, ReportingError] {
  let mut eligible = 0
  for entry in snapshot.entries() {
    if entry.eligible() {
      eligible = eligible + 1
    }
  }
  let analyzed_sorted = input.analyzed.copy()
  analyzed_sorted.sort_by(fn(a, b) { a.compare(b) })
  let analyzed_paths : Array[@model.RepoPath] = []
  for path in analyzed_sorted {
    match snapshot.find_entry(path) {
      None => return Err(UnknownCoveragePath(path.to_string()))
      Some(entry) =>
        if !entry.eligible() {
          return Err(IneligibleCoveragePath(path.to_string()))
        }
    }
    let last = analyzed_paths.length() - 1
    if last < 0 || analyzed_paths[last] != path {
      analyzed_paths.push(path)
    }
  }
  let skipped_sorted = input.skipped.copy()
  skipped_sorted.sort_by(fn(a, b) { compare_skips(a, b) })
  let unique_skips : Array[CoverageSkip] = []
  for skip in skipped_sorted {
    match snapshot.find_entry(skip.path) {
      None => return Err(UnknownCoveragePath(skip.path.to_string()))
      Some(entry) =>
        if !entry.eligible() {
          return Err(IneligibleCoveragePath(skip.path.to_string()))
        }
    }
    let last = unique_skips.length() - 1
    if last >= 0 && unique_skips[last].path == skip.path {
      if unique_skips[last].reason != skip.reason {
        return Err(DuplicateSkipReason(skip.path.to_string()))
      }
      continue
    }
    unique_skips.push(skip)
  }
  let skipped_entries : Array[CoverageSkip] = []
  for skip in unique_skips {
    if !contains_path(analyzed_paths, skip.path) {
      skipped_entries.push(skip)
    }
  }
  let indexed_sorted = input.indexed.copy()
  indexed_sorted.sort_by(fn(a, b) { a.compare(b) })
  let unique_indexed : Array[@model.RepoPath] = []
  for path in indexed_sorted {
    match snapshot.find_entry(path) {
      None => return Err(UnknownCoveragePath(path.to_string()))
      Some(entry) =>
        if !entry.eligible() {
          return Err(IneligibleCoveragePath(path.to_string()))
        }
    }
    let last = unique_indexed.length() - 1
    if last < 0 || unique_indexed[last] != path {
      unique_indexed.push(path)
    }
  }
  let indexed_paths : Array[@model.RepoPath] = []
  for path in unique_indexed {
    if !skip_contains_path(skipped_entries, path) {
      indexed_paths.push(path)
    }
  }
  let documented_sorted = input.documented.copy()
  documented_sorted.sort_by(fn(a, b) { a.compare(b) })
  let documented_paths : Array[@model.RepoPath] = []
  for path in documented_sorted {
    match snapshot.find_entry(path) {
      None => return Err(UnknownCoveragePath(path.to_string()))
      Some(entry) =>
        if !entry.eligible() {
          return Err(IneligibleCoveragePath(path.to_string()))
        }
    }
    let last = documented_paths.length() - 1
    if last < 0 || documented_paths[last] != path {
      documented_paths.push(path)
    }
  }
  let graph_sorted = input.graph_analyzed.copy()
  graph_sorted.sort_by(fn(a, b) { a.compare(b) })
  let graph_analyzed_paths : Array[@model.RepoPath] = []
  for path in graph_sorted {
    match snapshot.find_entry(path) {
      None => return Err(UnknownCoveragePath(path.to_string()))
      Some(entry) =>
        if !entry.eligible() {
          return Err(IneligibleCoveragePath(path.to_string()))
        }
    }
    let last = graph_analyzed_paths.length() - 1
    if last < 0 || graph_analyzed_paths[last] != path {
      graph_analyzed_paths.push(path)
    }
  }
  let eligible_paths : Array[@model.RepoPath] = []
  for entry in snapshot.entries() {
    if entry.eligible() {
      eligible_paths.push(entry.path())
    }
  }
  eligible_paths.sort_by(fn(a, b) { a.compare(b) })
  let uncovered_entries : Array[CoverageUncovered] = []
  for path in eligible_paths {
    if contains_path(analyzed_paths, path) ||
      skip_contains_path(skipped_entries, path) {
      continue
    }
    let reason = if contains_path(indexed_paths, path) {
      "indexed but not cited by generated pages"
    } else {
      "not indexed or cited by generated pages"
    }
    uncovered_entries.push(CoverageUncovered::{ path, reason, })
  }
  let analyzed_count = analyzed_paths.length()
  let skipped_count = skipped_entries.length()
  let indexed_count = indexed_paths.length()
  let documented_count = documented_paths.length()
  let graph_analyzed_count = graph_analyzed_paths.length()
  let skipped_reasons = aggregate_reasons(skipped_entries)
  Ok(CoverageSummary::{
    eligible,
    analyzed: analyzed_count,
    skipped: skipped_count,
    uncovered: eligible - analyzed_count - skipped_count,
    indexed: indexed_count,
    documented: documented_count,
    graph_analyzed: graph_analyzed_count,
    analyzed_paths,
    indexed_paths,
    documented_paths,
    graph_analyzed_paths,
    skipped_entries,
    skipped_reasons,
    uncovered_entries,
    code_denominators: None,
  })
}

///|
pub fn CoverageSummary::with_code_denominators(
  self : CoverageSummary,
  eligible_code : Int32,
  eligible_supported_code : Int32,
) -> Result[CoverageSummary, ReportingError] {
  if eligible_code < 0 || eligible_supported_code < 0 {
    return Err(NegativeValue("coverage.eligible_code"))
  }
  if eligible_supported_code > eligible_code || eligible_code > self.eligible {
    return Err(InvalidText("coverage.eligible_code"))
  }
  Ok({
    ..self,
    code_denominators: Some((eligible_code, eligible_supported_code)),
  })
}

///|
pub fn CoverageSummary::eligible_code(self : CoverageSummary) -> Int32? {
  match self.code_denominators {
    Some((code, _)) => Some(code)
    None => None
  }
}

///|
pub fn CoverageSummary::eligible_supported_code(
  self : CoverageSummary,
) -> Int32? {
  match self.code_denominators {
    Some((_, supported)) => Some(supported)
    None => None
  }
}

///|
pub fn CoverageSummary::graph_analyzed_code_ratio_bps(
  self : CoverageSummary,
) -> Int32? {
  match self.code_denominators {
    Some((code, _)) => Some(coverage_ratio_bps(self.graph_analyzed, code))
    None => None
  }
}

///|
pub fn CoverageSummary::eligible(self : CoverageSummary) -> Int32 {
  self.eligible
}

///|
pub fn CoverageSummary::analyzed(self : CoverageSummary) -> Int32 {
  self.analyzed
}

///|
pub fn CoverageSummary::skipped(self : CoverageSummary) -> Int32 {
  self.skipped
}

///|
pub fn CoverageSummary::uncovered(self : CoverageSummary) -> Int32 {
  self.uncovered
}

///|
pub fn CoverageSummary::indexed(self : CoverageSummary) -> Int32 {
  self.indexed
}

///|
pub fn CoverageSummary::documented(self : CoverageSummary) -> Int32 {
  self.documented
}

///|
pub fn CoverageSummary::graph_analyzed(self : CoverageSummary) -> Int32 {
  self.graph_analyzed
}

///|
pub fn CoverageSummary::graph_analyzed_paths(
  self : CoverageSummary,
) -> ArrayView[@model.RepoPath] {
  self.graph_analyzed_paths.clamped_view()
}

///|
pub fn CoverageSummary::documented_paths(
  self : CoverageSummary,
) -> ArrayView[@model.RepoPath] {
  self.documented_paths.clamped_view()
}

///|
pub fn CoverageSummary::is_documented(
  self : CoverageSummary,
  path : @model.RepoPath,
) -> Bool {
  contains_path(self.documented_paths, path)
}

///|
pub fn CoverageSummary::analyzed_paths(
  self : CoverageSummary,
) -> ArrayView[@model.RepoPath] {
  self.analyzed_paths.clamped_view()
}

///|
pub fn CoverageSummary::skipped_entries(
  self : CoverageSummary,
) -> ArrayView[CoverageSkip] {
  self.skipped_entries.clamped_view()
}

///|
pub fn CoverageSummary::indexed_paths(
  self : CoverageSummary,
) -> ArrayView[@model.RepoPath] {
  self.indexed_paths.clamped_view()
}

///|
pub fn CoverageSummary::uncovered_entries(
  self : CoverageSummary,
) -> ArrayView[CoverageUncovered] {
  self.uncovered_entries.clamped_view()
}

///|
pub fn CoverageSummary::skipped_reasons(
  self : CoverageSummary,
) -> ArrayView[ReasonCount] {
  self.skipped_reasons.clamped_view()
}

///|
fn compare_skips(a : CoverageSkip, b : CoverageSkip) -> Int32 {
  let by_path = a.path.compare(b.path)
  if by_path != 0 {
    by_path
  } else {
    a.reason.lexical_compare(b.reason)
  }
}

///|
fn contains_path(
  paths : Array[@model.RepoPath],
  path : @model.RepoPath,
) -> Bool {
  match paths.search_by(fn(candidate) { candidate == path }) {
    Some(_) => true
    None => false
  }
}

///|
fn skip_contains_path(
  skips : Array[CoverageSkip],
  path : @model.RepoPath,
) -> Bool {
  for skip in skips {
    if skip.path == path {
      return true
    }
  }
  false
}

///|
fn find_reason(reasons : Array[String], reason : String) -> Int32? {
  let mut index = 0
  while index < reasons.length() {
    if reasons[index] == reason {
      return Some(index)
    }
    index = index + 1
  }
  None
}

///|
fn aggregate_reasons(skips : Array[CoverageSkip]) -> Array[ReasonCount] {
  let reasons : Array[String] = []
  let counts : Array[Int32] = []
  for skip in skips {
    match find_reason(reasons, skip.reason) {
      Some(index) => counts[index] = counts[index] + 1
      None => {
        reasons.push(skip.reason)
        counts.push(1)
      }
    }
  }
  let aggregated : Array[ReasonCount] = []
  let mut index = 0
  while index < reasons.length() {
    aggregated.push(ReasonCount::{
      reason: reasons[index],
      count: counts[index],
    })
    index = index + 1
  }
  aggregated.sort_by(fn(a, b) { a.reason.lexical_compare(b.reason) })
  aggregated
}

///|
pub const COVERAGE_SCHEMA_VERSION : Int32 = 1

///|
fn coverage_ratio_bps(numerator : Int32, denominator : Int32) -> Int32 {
  if denominator <= 0 {
    0
  } else {
    (numerator.to_int64() * 10_000L / denominator.to_int64()).to_int()
  }
}

///|
pub fn CoverageSummary::analyzed_ratio_bps(self : CoverageSummary) -> Int32 {
  coverage_ratio_bps(self.analyzed, self.eligible)
}

///|
pub fn CoverageSummary::indexed_ratio_bps(self : CoverageSummary) -> Int32 {
  coverage_ratio_bps(self.indexed, self.eligible)
}

///|
pub fn CoverageSummary::documented_ratio_bps(self : CoverageSummary) -> Int32 {
  coverage_ratio_bps(self.documented, self.eligible)
}

///|
pub fn CoverageSummary::graph_analyzed_ratio_bps(
  self : CoverageSummary,
) -> Int32 {
  coverage_ratio_bps(self.graph_analyzed, self.eligible)
}

///|
pub fn CoverageSummary::to_json(self : CoverageSummary) -> String {
  let mut out = "{"
  out = out + "\"schema_version\":" + COVERAGE_SCHEMA_VERSION.to_string()
  out = out + ",\"eligible\":" + self.eligible.to_string()
  out = out + ",\"analyzed\":" + self.analyzed.to_string()
  out = out + ",\"skipped\":" + self.skipped.to_string()
  out = out + ",\"uncovered\":" + self.uncovered.to_string()
  out = out + ",\"skipped_reasons\":["
  let mut first = true
  for reason in self.skipped_reasons {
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
  out = out + "],\"skipped_files\":["
  first = true
  for skip in self.skipped_entries {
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
  out = out + "],\"analyzed_files\":["
  first = true
  for path in self.analyzed_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out = out + "],\"indexed\":" + self.indexed.to_string()
  out = out + ",\"indexed_files\":["
  first = true
  for path in self.indexed_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out = out + "],\"uncovered_files\":["
  first = true
  for entry in self.uncovered_entries {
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
  out = out + "],\"documented\":" + self.documented.to_string()
  out = out + ",\"documented_files\":["
  first = true
  for path in self.documented_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out = out + "],\"graph_analyzed\":" + self.graph_analyzed.to_string()
  out = out + ",\"graph_analyzed_files\":["
  first = true
  for path in self.graph_analyzed_paths {
    if !first {
      out = out + ","
    }
    first = false
    out = out + json_string(path.to_string())
  }
  out = out +
    "],\"analyzed_ratio_bps\":" +
    self.analyzed_ratio_bps().to_string()
  out = out + ",\"indexed_ratio_bps\":" + self.indexed_ratio_bps().to_string()
  out = out +
    ",\"documented_ratio_bps\":" +
    self.documented_ratio_bps().to_string()
  out = out +
    ",\"graph_analyzed_ratio_bps\":" +
    self.graph_analyzed_ratio_bps().to_string()
  match self.code_denominators {
    Some((code, supported)) =>
      out = out +
        ",\"eligible_code\":" +
        code.to_string() +
        ",\"eligible_supported_code\":" +
        supported.to_string() +
        ",\"graph_analyzed_code_ratio_bps\":" +
        self.graph_analyzed_code_ratio_bps().unwrap_or(0).to_string()
    None => ()
  }
  out + "}"
}

///|
pub fn CoverageSummary::to_json_with_package_visibility(
  self : CoverageSummary,
  visibility : PackageVisibilitySummary?,
) -> String {
  let body = self.to_json()
  let head = body[0:body.length() - 1].to_owned()
  head + ",\"package_visibility\":" + package_visibility_json(visibility) + "}"
}

///|
pub fn CoverageSummary::to_json_with_package_visibility_and_legacy(
  self : CoverageSummary,
  visibility : PackageVisibilitySummary?,
  legacy : Bool?,
) -> String {
  let body = self.to_json_with_package_visibility(visibility)
  match legacy {
    None => body
    Some(detected) => {
      let head = body[0:body.length() - 1].to_owned()
      head + ",\"legacy_layout_detected\":" + detected.to_string() + "}"
    }
  }
}

///|
pub fn CoverageSummary::to_json_with_scope(
  self : CoverageSummary,
  visibility : PackageVisibilitySummary?,
  legacy : Bool?,
  scope_contracted : Bool,
  deep_packages : Array[String],
  thin_packages : Array[String],
  listed_packages : Array[String],
) -> String {
  let body = self.to_json_with_package_visibility_and_legacy(visibility, legacy)
  let head = body[0:body.length() - 1].to_owned()
  head +
  ",\"scope_contracted\":" +
  scope_contracted.to_string() +
  ",\"deep_packages\":" +
  json_string_array(deep_packages) +
  ",\"thin_packages\":" +
  json_string_array(thin_packages) +
  ",\"listed_packages\":" +
  json_string_array(listed_packages) +
  "}"
}

///|
pub fn coverage_markdown_with_scope_summary(
  coverage : CoverageSummary,
  scope : ScopeManifest?,
  scope_contracted : Bool,
  deep_count : Int32,
  thin_count : Int32,
  listed_packages : Array[String],
) -> String {
  let base = coverage_markdown(coverage, scope)
  if !scope_contracted {
    return base
  }
  let mut prefix = "# Coverage\n\n## 范围说明\n\n"
  prefix = prefix + "- scope_contracted: true\n"
  prefix = prefix + "- deep_packages: " + deep_count.to_string() + "\n"
  prefix = prefix + "- thin_packages: " + thin_count.to_string() + "\n"
  prefix = prefix +
    "- listed_packages: " +
    listed_packages.length().to_string() +
    "\n"
  if listed_packages.length() > 0 {
    prefix = prefix + "\n### Excluded package inclusion commands\n\n"
    for pkg in listed_packages {
      prefix = prefix +
        "- `" +
        pkg +
        "`: mw generate . --package '" +
        pkg +
        "'\n"
    }
  }
  prefix = prefix + "\n"
  let header = "# Coverage\n\n"
  if base.has_prefix(header) {
    prefix + base[header.length():base.length()].to_owned()
  } else {
    prefix + base
  }
}

///|
pub fn coverage_markdown(
  coverage : CoverageSummary,
  scope : ScopeManifest?,
) -> String {
  let mut out = "# Coverage\n\n"
  out = out + "- eligible: " + coverage.eligible.to_string() + "\n"
  out = out + "- analyzed: " + coverage.analyzed.to_string() + "\n"
  out = out + "- indexed: " + coverage.indexed.to_string() + "\n"
  out = out + "- documented: " + coverage.documented.to_string() + "\n"
  out = out + "- graph_analyzed: " + coverage.graph_analyzed.to_string() + "\n"
  out = out + "- skipped: " + coverage.skipped.to_string() + "\n"
  out = out + "- uncovered: " + coverage.uncovered.to_string() + "\n"
  match coverage.code_denominators {
    Some((code, supported)) => {
      out = out + "- eligible_code: " + code.to_string() + "\n"
      out = out + "- eligible_supported_code: " + supported.to_string() + "\n"
      out = out +
        "- graph_analyzed_code_ratio_bps: " +
        coverage.graph_analyzed_code_ratio_bps().unwrap_or(0).to_string() +
        "\n"
    }
    None => ()
  }
  match scope {
    Some(manifest) => {
      out = out + "\n## Scope\n\n"
      out = out + "- mode: " + manifest.mode().to_string() + "\n"
      out = out +
        "- budget_pages: " +
        manifest.budget_pages().to_string() +
        "\n"
      out = out + "- contracted: " + manifest.contracted().to_string() + "\n"
      out = out +
        "- selected_packages: " +
        manifest.selected_packages().length().to_string() +
        "\n"
      out = out +
        "- excluded_packages: " +
        manifest.excluded().length().to_string() +
        "\n"
      if manifest.excluded().length() > 0 {
        out = out + "\n### Excluded packages\n\n"
        for record in manifest.excluded() {
          out = out +
            "- `" +
            record.package_path() +
            "`: " +
            record.reason() +
            "\n"
        }
        out = out +
          "\nInclude one excluded package explicitly with:\n\n" +
          "```bash\nmw generate . --package <package-path>\n```\n"
      }
    }
    None => ()
  }
  if coverage.skipped_reasons.length() > 0 {
    out = out + "\n## Skipped reasons\n\n"
    for reason in coverage.skipped_reasons {
      out = out + "- " + reason.reason + ": " + reason.count.to_string() + "\n"
    }
  }
  if coverage.uncovered_entries.length() > 0 {
    out = out + "\n## Uncovered files\n\n"
    for entry in coverage.uncovered_entries {
      out = out + "- `" + entry.path.to_string() + "`: " + entry.reason + "\n"
    }
  }
  out
}
