///|
pub fn page_path_slug(text : String) -> String {
  @document.page_path_slug(text)
}

///|
pub fn page_tree_file(tree_id : String) -> String {
  @document.page_tree_file(tree_id)
}

///|
pub fn plan_page_ids(report : GenerateReport) -> Array[String] {
  let out : Array[String] = []
  for page in report.plan.pages() {
    if page.included() {
      out.push(page.package_root().to_string())
    }
  }
  out
}

///|
pub(all) struct PlanTreeEntry {
  page_id : String
  package_root : String
  tree_id : String
  parent_id : String?
  children : Array[String]
  doc_kind : String
  included : Bool
  thin : Bool
}

///|
pub fn PlanTreeEntry::page_id(self : PlanTreeEntry) -> String {
  self.page_id
}

///|
pub fn PlanTreeEntry::package_root(self : PlanTreeEntry) -> String {
  self.package_root
}

///|
pub fn PlanTreeEntry::tree_id(self : PlanTreeEntry) -> String {
  self.tree_id
}

///|
pub fn PlanTreeEntry::parent_id(self : PlanTreeEntry) -> String? {
  self.parent_id
}

///|
pub fn PlanTreeEntry::children(self : PlanTreeEntry) -> Array[String] {
  self.children
}

///|
pub fn PlanTreeEntry::doc_kind(self : PlanTreeEntry) -> String {
  self.doc_kind
}

///|
pub fn PlanTreeEntry::included(self : PlanTreeEntry) -> Bool {
  self.included
}

///|
pub fn PlanTreeEntry::thin(self : PlanTreeEntry) -> Bool {
  self.thin
}

///|
fn plan_tree_entries_of(plan : @plan.PlanResult) -> Array[PlanTreeEntry] {
  let out : Array[PlanTreeEntry] = []
  for page in plan.pages() {
    let root = page.package_root().to_string()
    let page_id = page.page_identity()
    let children : Array[String] = []
    for child in page.children() {
      children.push(child)
    }
    out.push(PlanTreeEntry::{
      page_id,
      package_root: root,
      tree_id: page.tree_page_id(),
      parent_id: page.parent_id(),
      children,
      doc_kind: page.doc_kind().to_string(),
      included: page.included(),
      thin: page.thin(),
    })
  }
  out
}

///|
pub fn generate_plan_tree(report : GenerateReport) -> Array[PlanTreeEntry] {
  plan_tree_entries_of(report.plan)
}

///|
pub fn incremental_plan_tree(
  report : IncrementalUpdateReport,
) -> Array[PlanTreeEntry] {
  plan_tree_entries_of(report.plan)
}

///|
pub fn generate_snapshot_commit(report : GenerateReport) -> String? {
  report.snapshot.commit()
}

///|
pub fn report_json(report : GenerateReport) -> String? {
  match report.report {
    Some(rendered) => Some(rendered.to_json())
    None => None
  }
}

///|
pub fn report_json_with_legacy_layout(
  report : GenerateReport,
  detected : Bool,
) -> String? {
  match report.report {
    Some(rendered) =>
      Some(rendered.with_legacy_layout_detected(detected).to_json())
    None => None
  }
}

///|
pub fn citation_policy_from_options(
  options : GenerateOptions,
  resolved_commit : String?,
) -> Result[WorkspaceCitationPolicy, SessionError] {
  let mode = options.source_link_mode.to_string()
  let remote_base = options.source_link_remote_base
  match
    WorkspaceCitationPolicy::make(
      mode,
      options.output_dir_depth,
      remote_base,
      resolved_commit,
      options.min_source_citation_ratio_bps,
    ) {
    Ok(policy) => Ok(policy)
    Err(e) => Err(InvalidInput(e.message()))
  }
}

///|
pub fn incremental_snapshot_commit(report : IncrementalUpdateReport) -> String? {
  report.snapshot.commit()
}

///|
pub fn generate_sensitive_scan(
  report : GenerateReport,
) -> (Int32, Array[(String, Int32)])? {
  match report.report {
    None => None
    Some(rendered) =>
      match rendered.sensitive_scan() {
        None => None
        Some(summary) => {
          let by_kind : Array[(String, Int32)] = []
          for pair in summary.by_kind() {
            by_kind.push(pair)
          }
          Some((summary.total(), by_kind))
        }
      }
  }
}

///|
pub fn incremental_sensitive_scan(
  report : IncrementalUpdateReport,
) -> (Int32, Array[(String, Int32)])? {
  match report.report {
    None => None
    Some(rendered) =>
      match rendered.sensitive_scan() {
        None => None
        Some(summary) => {
          let by_kind : Array[(String, Int32)] = []
          for pair in summary.by_kind() {
            by_kind.push(pair)
          }
          Some((summary.total(), by_kind))
        }
      }
  }
}

///|
pub fn eligible_paths_of_index(report : IndexReport) -> Array[String] {
  let out : Array[String] = []
  for entry in report.snapshot.entries() {
    if entry.eligible() {
      out.push(entry.path().to_string())
    }
  }
  out
}

///|
pub fn relative_citation_hrefs(
  evidence : Array[@model.Evidence],
) -> Array[String] {
  relative_citation_hrefs_at_depth(evidence, 1)
}

///|
pub fn relative_citation_hrefs_for_page(
  evidence : Array[@model.Evidence],
  out_dir_depth : Int32,
  page_dir_depth : Int32,
) -> Array[String] {
  let prefix = @document.relative_source_prefix(out_dir_depth, page_dir_depth)
  citation_hrefs_with_prefix(evidence, prefix)
}

///|
pub fn relative_citation_hrefs_at_depth(
  evidence : Array[@model.Evidence],
  up : Int32,
) -> Array[String] {
  let prefix = @document.relative_source_prefix(up, 0)
  citation_hrefs_with_prefix(evidence, prefix)
}

///|
fn citation_hrefs_with_prefix(
  evidence : Array[@model.Evidence],
  prefix : String,
) -> Array[String] {
  let out : Array[String] = []
  match
    @document.LinkResolver::make(
      @document.SourceLinkMode::Relative,
      relative_prefix=prefix,
    ) {
    Ok(resolver) =>
      for item in evidence {
        match resolver.resolve(item) {
          Ok(citation) =>
            match citation.href() {
              Some(href) => {
                let mut seen = false
                for existing in out {
                  if existing == href {
                    seen = true
                    break
                  }
                }
                if !seen {
                  out.push(href)
                }
              }
              None => ()
            }
          Err(_) => ()
        }
      }
    Err(_) => ()
  }
  out
}

///|
pub fn index_snapshot_commit(report : IndexReport) -> String? {
  report.snapshot.commit()
}

///|
pub fn with_budget(
  options : GenerateOptions,
  max_tokens : Int64,
  max_cost_cents : Int64,
) -> GenerateOptions {
  { ..options, budget: @runner.BudgetCaps::make(max_tokens, max_cost_cents), }
}

///|
pub fn with_scope(
  options : GenerateOptions,
  spec : String,
) -> Result[GenerateOptions, SessionError] {
  if spec == "" || spec == "auto" || spec == "all" || spec == "changed" {
    return Ok({ ..options, scope: @plan.ScopePolicy::Auto, })
  }
  if spec.has_prefix("packages:") {
    let list = split_list(spec[9:].to_owned())
    return Ok({ ..options, scope: @plan.ScopePolicy::IncludeList(list), })
  }
  if spec.has_prefix("exclude:") {
    let list = split_list(spec[8:].to_owned())
    return Ok({ ..options, scope: @plan.ScopePolicy::ExcludeList(list), })
  }
  Err(InvalidInput("invalid --scope value: " + spec))
}

///|
pub fn scope_degradation_warning(spec : String) -> String? {
  if spec == "changed" {
    Some(
      "scope 'changed' is degraded to 'auto' (no git-diff scope input is available); the whole repository is planned",
    )
  } else {
    None
  }
}

///|
pub fn scope_all_requires_allow_large(
  spec : String,
  allow_large : Bool,
) -> String? {
  if spec == "all" && !allow_large {
    Some(
      "--scope all requires --allow-large-repo (product-spec 5.6: full-range generation must be explicit)",
    )
  } else {
    None
  }
}

///|
pub const PAGE_HARD_CAP : Int32 = 30

///|
pub fn with_max_pages(
  options : GenerateOptions,
  requested : Int32,
) -> GenerateOptions {
  { ..options, max_pages: requested, }
}

///|
pub fn with_max_output_tokens(
  options : GenerateOptions,
  requested : Int32,
) -> GenerateOptions {
  { ..options, max_output_tokens: requested, }
}

///|
pub fn with_thin_thresholds(
  options : GenerateOptions,
  thin_max_files : Int32,
  thin_max_bytes : Int64,
) -> GenerateOptions {
  { ..options, thin_max_files, thin_max_bytes, }
}

///|
fn append_strings(target : Array[String], extra : Array[String]) -> Unit {
  for item in extra {
    target.push(item)
  }
}

///|
pub fn with_package_filters(
  options : GenerateOptions,
  includes : Array[String],
  excludes : Array[String],
) -> GenerateOptions {
  if includes.length() == 0 && excludes.length() == 0 {
    return options
  }
  let scope = match options.scope {
    @plan.ScopePolicy::Auto =>
      @plan.ScopePolicy::Filtered([], includes, excludes)
    @plan.ScopePolicy::IncludeList(base) =>
      @plan.ScopePolicy::Filtered(base, includes, excludes)
    @plan.ScopePolicy::ExcludeList(base) => {
      let merged : Array[String] = []
      append_strings(merged, base)
      append_strings(merged, excludes)
      @plan.ScopePolicy::Filtered([], includes, merged)
    }
    @plan.ScopePolicy::Filtered(base, base_includes, base_excludes) => {
      let merged_includes : Array[String] = []
      append_strings(merged_includes, base_includes)
      append_strings(merged_includes, includes)
      let merged_excludes : Array[String] = []
      append_strings(merged_excludes, base_excludes)
      append_strings(merged_excludes, excludes)
      @plan.ScopePolicy::Filtered(base, merged_includes, merged_excludes)
    }
  }
  { ..options, scope, }
}

///|
pub fn usecase_error_is_repo_limit(error : UseCaseError) -> Bool {
  match error {
    @usecases.UseCaseError::Inventory(e) =>
      match e {
        @inventory.InventoryError::TooManyFiles(_, _) => true
        @inventory.InventoryError::RepositoryTooLarge(_, _) => true
        @inventory.InventoryError::FileTooLarge(_, _, _) => true
        _ => false
      }
    _ => false
  }
}

///|
pub(all) struct CoverageArtifacts {
  json : String
  markdown : String
  scope_json : String
}

///|
pub fn coverage_artifacts_json(self : CoverageArtifacts) -> String {
  self.json
}

///|
pub fn coverage_artifacts_markdown(self : CoverageArtifacts) -> String {
  self.markdown
}

///|
pub fn coverage_artifacts_scope_json(self : CoverageArtifacts) -> String {
  self.scope_json
}

///|
fn scope_package_path(package_root : String) -> String {
  if package_root.length() == 0 {
    "."
  } else {
    package_root
  }
}

///|
pub fn coverage_artifacts(
  options : GenerateOptions,
  report : GenerateReport,
  legacy_layout_detected? : Bool,
) -> Result[CoverageArtifacts, SessionError] {
  coverage_artifacts_of(
    report.plan,
    report.coverage,
    report.snapshot,
    options,
    legacy_layout_detected?,
  )
}

///|
pub fn coverage_artifacts_for_update(
  options : GenerateOptions,
  report : IncrementalUpdateReport,
  legacy_layout_detected? : Bool,
) -> Result[CoverageArtifacts, SessionError] {
  coverage_artifacts_of(
    report.plan,
    report.coverage,
    report.snapshot,
    options,
    legacy_layout_detected?,
  )
}

///|
fn coverage_artifacts_of(
  plan : @plan.PlanResult,
  coverage : @reporting.CoverageSummary,
  snapshot : @model.Snapshot,
  options : GenerateOptions,
  legacy_layout_detected? : Bool,
) -> Result[CoverageArtifacts, SessionError] {
  let selected : Array[String] = []
  let deep : Array[String] = []
  let thin : Array[String] = []
  let excluded : Array[String] = []
  let excluded_reasons : Array[String] = []
  let scores : Array[@reporting.PackageScore] = []
  for page in plan.pages() {
    if page.is_split_child() {
      continue
    }
    if page.is_other_modules_index() {
      continue
    }
    if page.is_structure_coverage_page() {
      continue
    }
    let path = scope_package_path(page.package_root().to_string())
    match @reporting.PackageScore::make(path, page.scope_score_bps()) {
      Ok(score) => scores.push(score)
      Err(e) => return Err(InvalidInput(e.message()))
    }
    if page.thin() {
      selected.push(path)
      thin.push(path)
    } else if page.included() {
      selected.push(path)
      deep.push(path)
    } else {
      excluded.push(path)
      excluded_reasons.push(
        match page.exclude_reason() {
          Some(reason) => reason
          None => "excluded by scope policy"
        },
      )
    }
  }
  let exclusions : Array[@reporting.ScopeExclusion] = []
  let mut i = 0
  while i < excluded.length() {
    match @reporting.ScopeExclusion::make(excluded[i], excluded_reasons[i]) {
      Ok(record) => exclusions.push(record)
      Err(e) => return Err(InvalidInput(e.message()))
    }
    i = i + 1
  }
  for pair in @graph.skipped_package_manifests(snapshot) {
    let fixture_root = scope_package_path(pair.0)
    let mut already = false
    for existing in selected {
      if existing == fixture_root {
        already = true
      }
    }
    for existing in excluded {
      if existing == fixture_root {
        already = true
      }
    }
    if !already {
      excluded.push(fixture_root)
      match @reporting.ScopeExclusion::make(fixture_root, pair.1) {
        Ok(record) => exclusions.push(record)
        Err(e) => return Err(InvalidInput(e.message()))
      }
    }
  }
  let mode = match options.scope {
    @plan.ScopePolicy::IncludeList(_) => @reporting.ScopeMode::Packages
    @plan.ScopePolicy::Filtered(_, includes, _) =>
      if includes.length() > 0 {
        @reporting.ScopeMode::Packages
      } else {
        @reporting.ScopeMode::Auto
      }
    _ => @reporting.ScopeMode::Auto
  }
  let contracted = match plan.outcome() {
    @plan.PlanOutcome::Full => false
    @plan.PlanOutcome::Partial(_) => true
  }
  let manifest = match
    @reporting.ScopeManifest::make(
      1,
      mode,
      selected,
      exclusions,
      deep,
      thin,
      scores,
      @plan.effective_page_cap(snapshot, options.max_pages),
      contracted,
    ) {
    Ok(m) => m
    Err(e) => return Err(InvalidInput(e.message()))
  }
  let plan_visibility = @plan.package_visibility(plan)
  let visibility = match
    @reporting.PackageVisibilitySummary::make_with_listed(
      plan_visibility.recognized(),
      plan_visibility.deep(),
      plan_visibility.thin(),
      plan_visibility.listed(),
    ) {
    Ok(value) => Some(value)
    Err(e) => return Err(InvalidInput(e.message()))
  }
  let scope_contracted = @plan.scope_contracted(plan)
  let deep_packages = plan_package_names(@plan.deep_package_roots(plan))
  let thin_packages = plan_package_names(@plan.thin_package_roots(plan))
  let listed_packages = plan_package_names(@plan.listed_package_roots(plan))
  let command_packages = if listed_packages.length() > 0 {
    listed_packages
  } else {
    plan_package_names(@plan.excluded_product_package_roots(plan))
  }
  Ok(CoverageArtifacts::{
    json: coverage.to_json_with_scope(
      visibility, legacy_layout_detected, scope_contracted, deep_packages, thin_packages,
      listed_packages,
    ),
    markdown: @reporting.coverage_markdown_with_scope_summary(
      coverage,
      Some(manifest),
      scope_contracted,
      deep_packages.length(),
      thin_packages.length(),
      command_packages,
    ),
    scope_json: manifest.to_json(),
  })
}

///|
pub fn plan_scope_contracted(plan : @plan.PlanResult) -> Bool {
  @plan.scope_contracted(plan)
}

///|
pub fn plan_listed_packages(plan : @plan.PlanResult) -> Array[String] {
  plan_package_names(@plan.listed_package_roots(plan))
}

///|
fn plan_package_names(roots : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for root in roots {
    let name = scope_package_path(root)
    let mut seen = false
    for existing in out {
      if existing == name {
        seen = true
        break
      }
    }
    if !seen {
      out.push(name)
    }
  }
  out.sort_by(fn(a, b) { a.compare(b) })
  out
}

///|
fn split_list(text : String) -> Array[String] {
  let out : Array[String] = []
  for part in text.split(",") {
    let item = part.trim().to_owned()
    if item.length() > 0 {
      out.push(item)
    }
  }
  out
}

///|
pub fn with_source_links(
  options : GenerateOptions,
  spec : String,
  commit : String?,
  remote_base : String?,
) -> Result[GenerateOptions, SessionError] {
  if spec == "" {
    return Ok(options)
  }
  let mode = match @document.SourceLinkMode::parse(spec) {
    Ok(m) => m
    Err(e) => return Err(InvalidInput(e.message()))
  }
  let validation = match commit {
    Some(commit_value) =>
      match remote_base {
        Some(base_value) =>
          @document.LinkResolver::make(
            mode,
            commit=commit_value,
            remote_base=base_value,
          )
        None => @document.LinkResolver::make(mode, commit=commit_value)
      }
    None =>
      match remote_base {
        Some(base_value) =>
          if mode is @document.SourceLinkMode::Remote {
            match
              @document.LinkResolver::make(
                @document.SourceLinkMode::Relative,
                remote_base=base_value,
              ) {
              Ok(_) =>
                @document.LinkResolver::make(@document.SourceLinkMode::NoLinks)
              Err(e) => Err(e)
            }
          } else {
            @document.LinkResolver::make(mode, remote_base=base_value)
          }
        None => @document.LinkResolver::make(mode)
      }
  }
  match validation {
    Ok(_) => ()
    Err(e) => return Err(InvalidInput(e.message()))
  }
  Ok({
    ..options,
    source_link_mode: mode,
    source_link_commit: commit,
    source_link_remote_base: remote_base,
  })
}

///|
pub fn with_output_format(
  options : GenerateOptions,
  spec : String,
) -> Result[GenerateOptions, SessionError] {
  match @document.OutputFormat::parse(spec) {
    Ok(format) =>
      match format {
        @document.OutputFormat::PageJson =>
          Ok({ ..options, output_format: @document.OutputFormat::PageJson, })
        @document.OutputFormat::Markdown =>
          Err(
            InvalidInput(
              "Markdown 仅作为 PageJson 的渲染产物存在，已退役为独立输出协议；请使用默认的 --output-format json（或省略该参数）。",
            ),
          )
      }
    Err(e) => Err(InvalidInput(e.message()))
  }
}

///|
pub fn mermaid_fence_errors(markdown : String) -> Array[String] {
  let errors : Array[String] = []
  let report = @document.validate_markdown_mermaid(markdown)
  for issue in report.errors() {
    errors.push(issue.detail())
  }
  errors
}

///|
fn validation_code_category(code : @document.ValidationCode) -> String {
  match code {
    @document.FactWithoutEvidence
    | @document.UnknownEvidenceId
    | @document.EvidenceRejected
    | @document.InsufficientSources
    | @document.SourcesWaived => "references"
    @document.FrontmatterMissingField
    | @document.FrontmatterTypeMismatch
    | @document.FrontmatterInvalidValue
    | @document.FrontmatterSourcesNotCanonical
    | @document.FrontmatterSystemOverride
    | @document.FrontmatterUnknownField
    | @document.FrontmatterMalformed => "frontmatter"
    @document.UnsafeLink => "links"
    @document.MermaidInvalid | @document.MermaidUnterminated => "mermaid"
    @document.ContractMissingSection
    | @document.ContractMissingDiagram
    | @document.ContractMissingSystemDiagram
    | @document.ContractDiagramWithoutEvidence
    | @document.ContractInsufficientSources
    | @document.ContractTooShort
    | @document.ContractMissingToc
    | @document.ContractTocMismatch
    | @document.ContractPlaceholderSections
    | @document.ContractSectionOrder
    | @document.ContractUnexpectedSection
    | @document.ContractAppendixMisplaced
    | @document.ContractSectionTooShort
    | @document.ContractPlaceholderRatio => "contract"
    @document.CitationMissing
    | @document.CitationLineMissing
    | @document.CitationMismatch
    | @document.CitationIdLeaked => "citation"
  }
}

///|
pub fn validation_error_messages(report : ValidateReport) -> Array[String] {
  let out : Array[String] = []
  for issue in report.merged.errors() {
    out.push(validation_code_category(issue.code()) + ": " + issue.detail())
  }
  out
}

///|
pub fn validation_warning_messages(report : ValidateReport) -> Array[String] {
  let out : Array[String] = []
  for issue in report.merged.warnings() {
    out.push(validation_code_category(issue.code()) + ": " + issue.detail())
  }
  out
}

///|
fn contract_page_root(page_path : String, ir_page_id : String) -> String {
  let normalized = page_path.replace_all(old="\\", new="/")
  let mut last_slash = -1
  let mut i = 0
  while i < normalized.length() {
    if normalized.at(i) == '/' {
      last_slash = i
    }
    i = i + 1
  }
  let dir = if last_slash > 0 {
    normalized[0:last_slash].to_owned()
  } else {
    ""
  }
  if dir == "overview" {
    return ""
  }
  if dir.has_prefix("modules/") {
    return dir[8:dir.length()].to_owned()
  }
  if dir.has_prefix("architecture/") {
    return dir[13:dir.length()].to_owned()
  }
  if ir_page_id == "overview" || ir_page_id.length() == 0 {
    ""
  } else {
    ir_page_id
  }
}

///|
fn contract_available_sources(
  evidence : Array[@model.Evidence],
  root : String,
) -> Int32 {
  let seen : Array[String] = []
  for item in evidence {
    let path = item.path().to_string()
    let under = if root.length() == 0 {
      true
    } else {
      path == root || path.has_prefix(root + "/")
    }
    if !under || @graph.is_skipped_evidence_path(path) {
      continue
    }
    let mut duplicate = false
    for existing in seen {
      if existing == path {
        duplicate = true
        break
      }
    }
    if !duplicate {
      seen.push(path)
    }
  }
  seen.length()
}

///|
fn contract_page_dir(page_path : String) -> String {
  let normalized = page_path.replace_all(old="\\", new="/")
  let mut last_slash = -1
  let mut i = 0
  while i < normalized.length() {
    if normalized.at(i) == '/' {
      last_slash = i
    }
    i = i + 1
  }
  if last_slash > 0 {
    normalized[0:last_slash].to_owned()
  } else {
    ""
  }
}

///|
fn contract_strip_numeric_suffix(segment : String) -> String? {
  let n = segment.length()
  let mut i = n - 1
  while i >= 0 {
    let c = segment.at(i)
    if c >= '0' && c <= '9' {
      i = i - 1
    } else if c == '-' && i < n - 1 && i > 0 {
      return Some(segment[0:i].to_owned())
    } else {
      return None
    }
  }
  None
}

///|
fn contract_split_child_scope(
  page_path : String,
  ir_page_id : String,
  evidence : Array[@model.Evidence],
) -> (String, String)? {
  let dir = contract_page_dir(page_path)
  if dir.length() == 0 || dir != ir_page_id || !dir.has_prefix("modules/") {
    return None
  }
  let rel = dir[8:dir.length()].to_owned()
  let mut last_slash = -1
  let mut i = 0
  while i < rel.length() {
    if rel.at(i) == '/' {
      last_slash = i
    }
    i = i + 1
  }
  if last_slash <= 0 {
    return None
  }
  let parent_root = rel[0:last_slash].to_owned()
  let candidate = rel[last_slash + 1:].to_owned()
  let mut seg = candidate
  let mut attempts = 0
  while attempts < 32 {
    let prefix = parent_root + "/" + seg + "/"
    let mut found = false
    for item in evidence {
      let path = item.path().to_string()
      if path == parent_root + "/" + seg || path.has_prefix(prefix) {
        found = true
        break
      }
    }
    if found {
      break
    }
    match contract_strip_numeric_suffix(seg) {
      Some(base) =>
        if base.length() > 0 && base != seg {
          seg = base
          attempts = attempts + 1
        } else {
          break
        }
      None => break
    }
  }
  Some((parent_root, seg))
}

///|
fn contract_split_child_available_sources(
  evidence : Array[@model.Evidence],
  parent_root : String,
  seg : String,
) -> Int32 {
  let seen : Array[String] = []
  let child_root = parent_root + "/" + seg
  for item in evidence {
    let path = item.path().to_string()
    if @graph.is_skipped_evidence_path(path) {
      continue
    }
    let mut under = path == child_root || path.has_prefix(child_root + "/")
    if !under && path.has_prefix(parent_root + "/") {
      let rest = path[parent_root.length() + 1:].to_owned()
      match rest.find("/") {
        None => under = true
        Some(_) => ()
      }
    }
    if !under {
      continue
    }
    let mut duplicate = false
    for existing in seen {
      if existing == path {
        duplicate = true
        break
      }
    }
    if !duplicate {
      seen.push(path)
    }
  }
  seen.length()
}

///|
fn is_page_contract_code(code : @document.ValidationCode) -> Bool {
  match code {
    @document.ContractMissingSection
    | @document.ContractMissingDiagram
    | @document.ContractMissingSystemDiagram
    | @document.ContractDiagramWithoutEvidence
    | @document.ContractInsufficientSources
    | @document.ContractTooShort
    | @document.ContractMissingToc
    | @document.ContractTocMismatch
    | @document.ContractPlaceholderSections
    | @document.ContractSectionOrder
    | @document.ContractUnexpectedSection
    | @document.ContractAppendixMisplaced
    | @document.ContractSectionTooShort
    | @document.ContractPlaceholderRatio => true
    _ => false
  }
}

///|
fn page_contract_report(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_override : Int32?,
  compact_min_chars? : Int32,
) -> @document.ValidationReport? {
  let ir = match @document.PageIr::parse_json(ir_json) {
    Ok(value) => value
    Err(_) => return None
  }
  let doc_kind = match @document.doc_kind_for_tree_path(page_path) {
    Some(kind) => kind
    None =>
      if ir.page_id() == "overview" || ir.page_id().length() == 0 {
        @document.DocKind::Overview
      } else {
        @document.DocKind::Module
      }
  }
  let available = match available_override {
    Some(value) => value
    None =>
      match contract_split_child_scope(page_path, ir.page_id(), evidence) {
        Some(pair) =>
          contract_split_child_available_sources(evidence, pair.0, pair.1)
        None => {
          let root = contract_page_root(page_path, ir.page_id())
          contract_available_sources(evidence, root)
        }
      }
  }
  Some(
    @document.validate_page_contract(
      ir,
      doc_kind,
      markdown~,
      evidence~,
      available_sources=available,
      compact_min_chars?,
    ),
  )
}

///|
pub fn ir_page_id_of(ir_json : String) -> String? {
  match @document.PageIr::parse_json(ir_json) {
    Ok(ir) => Some(ir.page_id())
    Err(_) => None
  }
}

///|
pub fn available_sources_from_state(
  ir_json : String,
  evidence : Array[@model.Evidence],
  state_pages : Array[WorkspaceStatePage],
) -> Int32? {
  match ir_page_id_of(ir_json) {
    Some(identity) => {
      let mut found : Int32? = None
      for page in state_pages {
        if page.page_id == identity && found == None {
          let seen : Array[String] = []
          for item in evidence {
            let path = item.path().to_string()
            let mut in_scope = false
            for dep in page.deps {
              if dep.path == path {
                in_scope = true
                break
              }
            }
            if !in_scope {
              continue
            }
            let mut duplicate = false
            for existing in seen {
              if existing == path {
                duplicate = true
                break
              }
            }
            if !duplicate {
              seen.push(path)
            }
          }
          found = Some(seen.length())
        }
      }
      found
    }
    None => None
  }
}

///|
fn contract_errors_impl(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_override : Int32?,
  compact_min_chars? : Int32,
) -> Array[String] {
  let report = match
    page_contract_report(
      page_path,
      markdown,
      ir_json,
      evidence,
      available_override,
      compact_min_chars?,
    ) {
    Some(value) => value
    None => return []
  }
  let out : Array[String] = []
  for issue in report.errors() {
    if is_page_contract_code(issue.code()) {
      out.push(issue.detail())
    }
  }
  out
}

///|
pub fn page_contract_errors(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
) -> Array[String] {
  contract_errors_impl(page_path, markdown, ir_json, evidence, None)
}

///|
pub fn page_contract_errors_with_available_sources(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_sources : Int32,
) -> Array[String] {
  contract_errors_impl(
    page_path,
    markdown,
    ir_json,
    evidence,
    Some(available_sources),
  )
}

///|
pub fn page_contract_errors_with_available_sources_and_compact_min(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_sources : Int32,
  compact_min_chars? : Int32,
) -> Array[String] {
  contract_errors_impl(
    page_path,
    markdown,
    ir_json,
    evidence,
    Some(available_sources),
    compact_min_chars?,
  )
}

///|
pub fn compact_min_chars_from_state(
  ir_json : String,
  state_pages : Array[WorkspaceStatePage],
) -> Int32? {
  match ir_page_id_of(ir_json) {
    Some(identity) => {
      for page in state_pages {
        if page.page_id == identity {
          return page.compact_min_chars
        }
      }
      None
    }
    None => None
  }
}

///|
fn contract_warnings_impl(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_override : Int32?,
) -> Array[String] {
  let report = match
    page_contract_report(
      page_path, markdown, ir_json, evidence, available_override,
    ) {
    Some(value) => value
    None => return []
  }
  let out : Array[String] = []
  for issue in report.warnings() {
    if is_page_contract_code(issue.code()) {
      out.push(issue.detail())
    }
  }
  out
}

///|
pub fn page_contract_warnings(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
) -> Array[String] {
  contract_warnings_impl(page_path, markdown, ir_json, evidence, None)
}

///|
pub fn page_contract_warnings_with_available_sources(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  available_sources : Int32,
) -> Array[String] {
  contract_warnings_impl(
    page_path,
    markdown,
    ir_json,
    evidence,
    Some(available_sources),
  )
}

///|
pub fn frontmatter_shape_errors(markdown : String) -> Array[String] {
  let out : Array[String] = []
  let report = @document.validate_rendered_frontmatter_shape(markdown)
  for issue in report.errors() {
    out.push(issue.detail())
  }
  for issue in report.warnings() {
    out.push(issue.detail())
  }
  out
}

///|
fn citation_contains_unescaped(text : String, marker : String) -> Bool {
  let n = text.length()
  let m = marker.length()
  if m == 0 || n < m {
    return false
  }
  let mut i = 0
  while i + m <= n {
    let mut matched = true
    let mut j = 0
    while j < m {
      if text.at(i + j) != marker.at(j) {
        matched = false
        break
      }
      j = j + 1
    }
    if matched && (i == 0 || text.at(i - 1) != '\\') {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn citation_range_at(line : String, colon : Int32) -> Bool {
  let n = line.length()
  if colon < 0 ||
    colon + 1 >= n ||
    line.at(colon) != ':' ||
    line.at(colon + 1) != 'L' {
    return false
  }
  let mut i = colon + 2
  let mut digits = 0
  while i < n && line.at(i) >= '0' && line.at(i) <= '9' {
    i = i + 1
    digits = digits + 1
  }
  if digits == 0 || i + 1 >= n || line.at(i) != '-' || line.at(i + 1) != 'L' {
    return false
  }
  i = i + 2
  digits = 0
  while i < n && line.at(i) >= '0' && line.at(i) <= '9' {
    i = i + 1
    digits = digits + 1
  }
  digits > 0
}

///|
fn citation_line_shape(line : String) -> (Bool, Bool) {
  let n = line.length()
  let spans : Array[(Int32, Int32)] = []
  let mut has_citation_link = false
  let mut cursor = 0
  while cursor < n {
    let mut sep = -1
    let mut i = cursor
    while i + 1 < n {
      if line.at(i) == ']' && line.at(i + 1) == '(' {
        sep = i
        break
      }
      i = i + 1
    }
    if sep < 0 {
      break
    }
    let mut open = -1
    let mut j = sep - 1
    while j >= cursor {
      if line.at(j) == '[' && !(j > 0 && line.at(j - 1) == '\\') {
        open = j
        break
      }
      j = j - 1
    }
    if open < 0 {
      cursor = sep + 2
      continue
    }
    let label = line[open + 1:sep].to_owned()
    let target_start = sep + 2
    let mut close = -1
    let mut k = target_start
    while k < n {
      if line.at(k) == ')' {
        close = k
        break
      }
      k = k + 1
    }
    let mut target = ""
    let mut end = n
    if close >= 0 {
      target = line[target_start:close].to_owned()
      end = close + 1
    } else {
      target = line[target_start:n].to_owned()
    }
    if citation_contains_unescaped(label, ":L") ||
      citation_contains_unescaped(target, "#L") {
      has_citation_link = true
    }
    spans.push((open, end))
    cursor = if end > open { end } else { open + 1 }
  }
  let mut has_bare_label = false
  let mut bi = 0
  while bi < n && !has_bare_label {
    let mut in_span = false
    for (start, end) in spans {
      if bi >= start && bi < end {
        in_span = true
        break
      }
    }
    if !in_span &&
      line.at(bi) == ':' &&
      (bi == 0 || line.at(bi - 1) != '\\') &&
      citation_range_at(line, bi) {
      has_bare_label = true
    }
    bi = bi + 1
  }
  (has_citation_link, has_bare_label)
}

///|
fn citation_fence_open(trimmed : String) -> (Int32, Int32) {
  let n = trimmed.length()
  if n < 3 {
    return (0, 0)
  }
  let first = trimmed.at(0).to_int()
  if first != 96 && first != 126 {
    return (0, 0)
  }
  let mut run = 0
  while run < n && trimmed.at(run).to_int() == first {
    run = run + 1
  }
  if run < 3 {
    return (0, 0)
  }
  (first, run)
}

///|
fn citation_fence_closes(
  trimmed : String,
  fence_char : Int32,
  fence_len : Int32,
) -> Bool {
  let n = trimmed.length()
  let mut run = 0
  while run < n && trimmed.at(run).to_int() == fence_char {
    run = run + 1
  }
  if run < fence_len {
    return false
  }
  let mut rest = run
  while rest < n {
    let code = trimmed.at(rest).to_int()
    if code != 32 && code != 9 {
      return false
    }
    rest = rest + 1
  }
  true
}

///|
fn citation_body_lines(markdown : String) -> Array[String] {
  let lines : Array[String] = []
  for raw in markdown.split("\n") {
    lines.push(raw.to_owned())
  }
  let out : Array[String] = []
  let mut i = 0
  if lines.length() > 0 && lines[0].trim().to_owned() == "---" {
    let mut close = -1
    let mut fm = 1
    while fm < lines.length() {
      if lines[fm].trim().to_owned() == "---" {
        close = fm
        break
      }
      fm = fm + 1
    }
    if close >= 0 {
      i = close + 1
    }
  }
  let mut in_fence = false
  let mut fence_char = 0
  let mut fence_len = 0
  while i < lines.length() {
    let trimmed = lines[i].trim().to_owned()
    if !in_fence {
      let (ch, run) = citation_fence_open(trimmed)
      if run >= 3 {
        in_fence = true
        fence_char = ch
        fence_len = run
      } else {
        out.push(lines[i])
      }
    } else if citation_fence_closes(trimmed, fence_char, fence_len) {
      in_fence = false
      fence_char = 0
      fence_len = 0
    }
    i = i + 1
  }
  out
}

///|
fn citation_audit_resolver_for_page(
  markdown : String,
  out_dir_depth : Int32,
  page_dir_depth : Int32,
) -> Result[@document.LinkResolver, @document.DocumentError] {
  let mut has_citation_link = false
  let mut has_bare_label = false
  for line in citation_body_lines(markdown) {
    let (link, bare) = citation_line_shape(line)
    if link {
      has_citation_link = true
    }
    if bare {
      has_bare_label = true
    }
  }
  if !has_citation_link && has_bare_label {
    @document.LinkResolver::make(@document.SourceLinkMode::NoLinks)
  } else {
    let prefix = @document.relative_source_prefix(out_dir_depth, page_dir_depth)
    @document.LinkResolver::make(
      @document.SourceLinkMode::Relative,
      relative_prefix=prefix,
    )
  }
}

///|
pub fn rendered_citation_errors_for_page(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  out_dir_depth : Int32,
  page_dir_depth : Int32,
) -> Array[String] {
  rendered_citation_errors_for_page_with_policy(
    page_path,
    markdown,
    ir_json,
    evidence,
    out_dir_depth,
    page_dir_depth,
    None,
  )
}

///|
fn citation_resolver_for_policy(
  policy : WorkspaceCitationPolicy,
  page_dir_depth : Int32,
) -> Result[@document.LinkResolver, String] {
  let result = match policy.mode {
    "none" => @document.LinkResolver::make(@document.SourceLinkMode::NoLinks)
    "relative" => {
      let prefix = @document.relative_source_prefix(
        policy.output_dir_depth,
        page_dir_depth,
      )
      @document.LinkResolver::make(
        @document.SourceLinkMode::Relative,
        relative_prefix=prefix,
      )
    }
    "remote" =>
      match (policy.remote_base, policy.resolved_commit) {
        (Some(base), Some(commit)) =>
          @document.LinkResolver::make(
            @document.SourceLinkMode::Remote,
            commit~,
            remote_base=base,
          )
        (None, _) => return Err("citation policy remote_base is missing")
        (_, None) => return Err("citation policy resolved_commit is missing")
      }
    _ => return Err("citation policy mode is not supported")
  }
  match result {
    Ok(resolver) => Ok(resolver)
    Err(e) => Err(e.message())
  }
}

///|
pub fn rendered_citation_errors_for_page_with_policy(
  page_path : String,
  markdown : String,
  ir_json : String,
  evidence : Array[@model.Evidence],
  out_dir_depth : Int32,
  page_dir_depth : Int32,
  policy : WorkspaceCitationPolicy?,
) -> Array[String] {
  let _ = page_path
  let ir = match @document.PageIr::parse_json(ir_json) {
    Ok(value) => value
    Err(_) => return []
  }
  let resolver = match policy {
    Some(recorded) =>
      match citation_resolver_for_policy(recorded, page_dir_depth) {
        Ok(value) => value
        Err(e) => return ["citation_mismatch at workspace-state: " + e]
      }
    None =>
      match
        citation_audit_resolver_for_page(
          markdown, out_dir_depth, page_dir_depth,
        ) {
        Ok(value) => value
        Err(_) => return []
      }
  }
  let report = @document.validate_rendered_citations(
    ir, markdown, evidence, resolver,
  )
  let out : Array[String] = []
  for issue in report.errors() {
    out.push(
      issue.code().to_string() +
      " at " +
      issue.location() +
      ": " +
      issue.detail(),
    )
  }
  out
}

///|
pub fn page_matches_recorded_hash(
  markdown : String,
  recorded_hash : String?,
) -> Bool {
  match recorded_hash {
    Some(hash) => @local.content_digest(markdown) == hash
    None => true
  }
}

///|
pub fn parse_citation_ratio_bps(text : String) -> Int32? {
  @usecases.parse_citation_ratio_bps(text)
}

///|
pub fn citation_gate_code_category(code : String) -> String {
  if code == @reporting.CITATION_SOURCE_RATIO_LOW_CODE {
    "citation"
  } else {
    ""
  }
}

///|
fn citation_gate_page_evidence(
  evidence : Array[@model.Evidence],
  root : String,
) -> Array[@model.Evidence] {
  let out : Array[@model.Evidence] = []
  for item in evidence {
    let path = item.path().to_string()
    let under = if root.length() == 0 {
      true
    } else {
      path == root || path.has_prefix(root + "/")
    }
    if !under || @graph.is_skipped_evidence_path(path) {
      continue
    }
    out.push(item)
  }
  out
}

///|
pub fn strict_citation_source_ratio_gate(
  page_paths : Array[String],
  ir_jsons : Array[String],
  evidence : Array[@model.Evidence],
  snapshot : @model.Snapshot,
  threshold_bps : Int32,
) -> (Bool, String) {
  let gate_pages : Array[@reporting.CitationGatePage] = []
  let n = if page_paths.length() < ir_jsons.length() {
    page_paths.length()
  } else {
    ir_jsons.length()
  }
  let mut i = 0
  while i < n {
    let page_path = page_paths[i]
    let ir_json = ir_jsons[i]
    i = i + 1
    let ir = match @document.PageIr::parse_json(ir_json) {
      Ok(value) => value
      Err(_) => continue
    }
    let doc_kind = match @document.doc_kind_for_tree_path(page_path) {
      Some(kind) => kind
      None =>
        if ir.page_id() == "overview" || ir.page_id().length() == 0 {
          @document.DocKind::Overview
        } else {
          @document.DocKind::Module
        }
    }
    let root = contract_page_root(page_path, ir.page_id())
    let pool = citation_gate_page_evidence(evidence, root)
    let metrics = match
      @usecases.citation_metrics_of(ir, snapshot, pool, page_path) {
      Ok(value) => value
      Err(_) => continue
    }
    match @usecases.citation_gate_page_of(page_path, doc_kind, pool, metrics) {
      Ok(gate_page) => gate_pages.push(gate_page)
      Err(_) => ()
    }
  }
  match @usecases.evaluate_citation_gate(threshold_bps, gate_pages) {
    Ok(gate) =>
      if gate.passed() {
        (true, "")
      } else {
        (false, gate.failure_detail())
      }
    Err(e) => (false, "citation_source_ratio_low at aggregate: " + e.message())
  }
}

///|
pub fn mask_secret(secret : String) -> String {
  let n = secret.length()
  if n <= 4 {
    return "***"
  }
  let mut tail = ""
  let mut i = 0
  for c in secret {
    if i >= n - 4 {
      tail = tail + c.to_string()
    }
    i = i + 1
  }
  "***" + tail
}

///|
pub type ConfigScan = @usecases.ConfigScan

///|
pub fn scan_repo_config_keys(keys : Array[String]) -> ConfigScan {
  @usecases.scan_repo_config_keys(keys)
}

///|
pub fn config_key_kind(key : String) -> String {
  @usecases.classify_config_key(key).kind
}

///|
pub fn config_key_reason(key : String) -> String {
  @usecases.classify_config_key(key).reason
}

///|
pub fn validate_config_value(
  key : String,
  value : String,
) -> Result[Unit, String] {
  @usecases.validate_config_value(key, value)
}

///|
pub fn narrow_inventory_limits(
  requested_files : Int32,
  requested_bytes : Int64,
  default_files : Int32,
  default_bytes : Int64,
) -> (Int32, Int64, Array[String]) {
  @usecases.narrow_inventory_limits(
    requested_files, requested_bytes, default_files, default_bytes,
  )
}

///|
pub type ModelPrice = @usecases.ModelPrice

///|
pub type PricingTable = @usecases.PricingTable

///|
pub fn make_model_price(
  model : String,
  input_micro_usd_per_million : Int64,
  output_micro_usd_per_million : Int64,
) -> Result[ModelPrice, String] {
  @usecases.make_model_price(
    model, input_micro_usd_per_million, output_micro_usd_per_million,
  )
}

///|
pub fn make_pricing_table(
  source : String,
  updated_at : String,
  prices : Array[ModelPrice],
) -> PricingTable {
  @usecases.make_pricing_table(source, updated_at, prices)
}

///|
pub fn pricing_find(table : PricingTable, model : String) -> ModelPrice? {
  @usecases.pricing_find(table, model)
}

///|
pub fn pricing_price_per_1k(table : PricingTable, model : String) -> Double? {
  @usecases.pricing_price_per_1k(table, model)
}

///|
pub fn pricing_model_names(table : PricingTable) -> Array[String] {
  @usecases.pricing_model_names(table)
}

///|
pub fn pricing_provenance(table : PricingTable) -> String {
  @usecases.pricing_provenance(table)
}

///|
pub fn parse_usd_micros(text : String) -> Result[Int64, String] {
  @usecases.parse_usd_micros(text)
}

///|
pub fn format_micro_usd(micros : Int64) -> String {
  @usecases.format_micro_usd(micros)
}

///|
pub fn price_per_1k_of_micro_usd_per_million(
  micro_usd_per_million : Int64,
) -> Double {
  @usecases.price_per_1k_of_micro_usd_per_million(micro_usd_per_million)
}

///|
pub type DiagnosticInput = @usecases.DiagnosticInput

///|
pub type DiagnosticReport = @usecases.DiagnosticReport

///|
pub fn diagnose_environment(input : DiagnosticInput) -> DiagnosticReport {
  @usecases.diagnose_environment(input)
}

///|
pub fn with_cost_budget(
  options : GenerateOptions,
  max_tokens : Int64,
  max_cost_cents : Int64,
  price_per_1k : Double,
) -> GenerateOptions {
  {
    ..options,
    budget: @runner.BudgetCaps::make(max_tokens, max_cost_cents),
    price_per_1k,
  }
}

///|
pub type IncrementalUpdateOptions = @usecases.IncrementalUpdateOptions

///|
pub type IncrementalUpdateReport = @usecases.IncrementalUpdateReport

///|
pub fn page_content_digest(markdown : String) -> String {
  @local.content_digest(markdown)
}

///|
pub fn fresh_incremental_update_options(
  base : @usecases.GenerateOptions,
  force : Bool,
) -> @usecases.IncrementalUpdateOptions {
  @usecases.IncrementalUpdateOptions::make(base, [], None, false, force)
}

///|
pub fn incremental_report_json(report : IncrementalUpdateReport) -> String? {
  match report.report {
    Some(rendered) => Some(rendered.to_json())
    None => None
  }
}

///|
pub fn incremental_report_json_with_legacy_layout(
  report : IncrementalUpdateReport,
  detected : Bool,
) -> String? {
  match report.report {
    Some(rendered) =>
      Some(rendered.with_legacy_layout_detected(detected).to_json())
    None => None
  }
}

///|
pub fn citation_hrefs_for_policy(
  evidence : Array[@model.Evidence],
  policy : WorkspaceCitationPolicy,
  page_dir_depth : Int32,
) -> Array[String] {
  let out : Array[String] = []
  match citation_resolver_for_policy(policy, page_dir_depth) {
    Ok(resolver) =>
      match resolver.mode() {
        @document.SourceLinkMode::NoLinks => ()
        _ =>
          for item in evidence {
            match resolver.resolve(item) {
              Ok(citation) =>
                match citation.href() {
                  Some(href) => {
                    let mut seen = false
                    for existing in out {
                      if existing == href {
                        seen = true
                        break
                      }
                    }
                    if !seen {
                      out.push(href)
                    }
                  }
                  None => ()
                }
              Err(_) => ()
            }
          }
      }
    Err(_) => ()
  }
  out
}
