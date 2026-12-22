// Deterministic "other modules index" content and evidence (ADR-015).
//
// The synthetic Index page is never sent to a model: its evidence pool, PageIr
// JSON, render validation and hashes are all deterministic functions of the
// plan, snapshot, chunks and the sanitized evidence text.

///|
/// Maximum number of distinct evidence paths listed in the index page pool.
const OTHER_MODULES_MAX_EVIDENCE_PATHS : Int32 = 12

///|
/// Deterministic manifest filename preference order (lower-case match).
fn om_manifest_rank(path : String) -> Int32 {
  let base = path_base_name(path).to_lower()
  match base {
    "moon.mod" => 0
    "moon.mod.json" => 1
    "moon.pkg" => 2
    "moon.pkg.json" => 3
    "package.json" => 4
    "cargo.toml" => 5
    "go.mod" => 6
    "pyproject.toml" => 7
    "pom.xml" => 8
    "build.gradle" => 9
    "build.gradle.kts" => 10
    "composer.json" => 11
    "gemfile" => 12
    "mix.exs" => 13
    _ => 100
  }
}

///|
/// Whether `path` has a recognised manifest file name.
fn om_is_manifest_path(path : String) -> Bool {
  match @graph.ManifestKind::from_file_name(path_base_name(path)) {
    Some(_) => true
    None => false
  }
}

///|
/// Whether `path` has a README-style file name.
fn om_is_readme_path(path : String) -> Bool {
  let base = path_base_name(path).to_lower()
  base == "readme" ||
  base == "readme.md" ||
  base == "readme.rst" ||
  base == "readme.txt" ||
  base == "readme.adoc" ||
  base.has_prefix("readme.")
}

///|
/// Map each listed package root to its index in `listed` for O(1) lookup.
fn om_listed_root_index(
  listed : Array[String],
) -> @hashmap.HashMap[String, Int32] {
  let map : @hashmap.HashMap[String, Int32] = @hashmap.HashMap([])
  let mut i = 0
  while i < listed.length() {
    map.set(listed[i], i)
    i = i + 1
  }
  map
}

///|
/// The deepest listed package root that owns `path`, using a prebuilt root
/// index (same semantics as the historical linear scan, without O(listed) work
/// per path).
fn om_owner_with_index(
  root_index : @hashmap.HashMap[String, Int32],
  path : String,
) -> String? {
  let n = path.length()
  let boundaries : Array[Int32] = [n]
  let mut i = 0
  while i < n {
    if path.at(i).to_int() == 47 && i > 0 {
      boundaries.push(i)
    }
    i = i + 1
  }
  let mut k = boundaries.length() - 1
  while k >= 0 {
    let len = boundaries[k]
    let candidate = path[:len].to_owned()
    match root_index.get(candidate) {
      Some(_) => return Some(candidate)
      None => ()
    }
    k = k - 1
  }
  match root_index.get("") {
    Some(_) => Some("")
    None => None
  }
}

///|
/// Append `path` to `picked` when not already present and under the cap.
fn om_push_picked(picked : Array[String], path : String) -> Unit {
  if picked.length() >= OTHER_MODULES_MAX_EVIDENCE_PATHS {
    return
  }
  for existing in picked {
    if existing == path {
      return
    }
  }
  picked.push(path)
}

///|
/// Deterministically select the evidence/summary source paths for the listed
/// product packages: manifests (preference order) and README files, up to
/// 12 distinct paths, sorted by repository path at the end (ADR-015).
fn other_modules_evidence_paths(
  snapshot : @model.Snapshot,
  plan : @plan.PlanResult,
) -> Array[String] {
  let listed = @plan.listed_package_roots(plan)
  if listed.length() == 0 {
    return []
  }
  let manifest_paths : Array[Array[String]] = []
  let readme_paths : Array[Array[String]] = []
  let mut i = 0
  while i < listed.length() {
    manifest_paths.push([])
    readme_paths.push([])
    i = i + 1
  }
  let listed_index = om_listed_root_index(listed)
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    let path = entry.path().to_string()
    if @graph.is_skipped_evidence_path(path) {
      continue
    }
    match om_owner_with_index(listed_index, path) {
      None => ()
      Some(owner) =>
        match listed_index.get(owner) {
          Some(root_index) =>
            if om_is_manifest_path(path) {
              manifest_paths[root_index].push(path)
            } else if om_is_readme_path(path) {
              readme_paths[root_index].push(path)
            }
          None => ()
        }
    }
  }
  // Deterministic ordering inside each package: manifest rank then path,
  // README path only.
  let mut idx = 0
  while idx < listed.length() {
    let manifests = manifest_paths[idx]
    manifests.sort_by(fn(a, b) -> Int32 {
      let ra = om_manifest_rank(a)
      let rb = om_manifest_rank(b)
      if ra < rb {
        -1
      } else if ra > rb {
        1
      } else {
        a.compare(b)
      }
    })
    readme_paths[idx].sort_by(fn(a, b) { a.compare(b) })
    idx = idx + 1
  }
  let picked : Array[String] = []
  // Round 0: one manifest per package; round 1: one README per package;
  // later rounds: additional manifests/READMEs, deterministic package order.
  let mut round = 0
  while round < 6 && picked.length() < OTHER_MODULES_MAX_EVIDENCE_PATHS {
    let mut p = 0
    while p < listed.length() &&
          picked.length() < OTHER_MODULES_MAX_EVIDENCE_PATHS {
      if round == 0 {
        let manifests = manifest_paths[p]
        if manifests.length() > 0 {
          om_push_picked(picked, manifests[0])
        }
      } else if round == 1 {
        let readmes = readme_paths[p]
        if readmes.length() > 0 {
          om_push_picked(picked, readmes[0])
        }
      } else {
        let manifests = manifest_paths[p]
        if round - 1 < manifests.length() {
          om_push_picked(picked, manifests[round - 1])
        }
        let readmes = readme_paths[p]
        if round - 1 < readmes.length() {
          om_push_picked(picked, readmes[round - 1])
        }
      }
      p = p + 1
    }
    round = round + 1
  }
  picked.sort_by(fn(a, b) { a.compare(b) })
  picked
}

///|
/// Dependency files of the synthetic other-modules index page (its evidence /
/// summary source files in canonical snapshot order, with content hashes).
fn other_modules_dependency_files(
  snapshot : @model.Snapshot,
  plan : @plan.PlanResult,
) -> Array[(@model.RepoPath, String)] {
  let paths = other_modules_evidence_paths(snapshot, plan)
  let wanted : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
  for candidate in paths {
    wanted.set(candidate, ())
  }
  let out : Array[(@model.RepoPath, String)] = []
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    if wanted.contains(entry.path().to_string()) {
      out.push((entry.path(), entry.content_hash()))
    }
  }
  out.sort_by(fn(a, b) { a.0.to_string().compare(b.0.to_string()) })
  out
}

///|
/// Build the deterministic evidence context of the synthetic other-modules
/// index page: one sanitized first chunk per selected manifest/README path.
fn build_other_modules_context(
  page_plan : @plan.PagePlan,
  chunks : Array[@retrieval.Chunk],
  snapshot : @model.Snapshot,
  plan_result : @plan.PlanResult,
  language : String,
) -> Result[PageContext, UseCaseError] {
  let page_id = page_plan.page_identity()
  let paths = other_modules_evidence_paths(snapshot, plan_result)
  let selected : Array[@context.EvidenceItem] = []
  for path in paths {
    let mut best : @retrieval.Chunk? = None
    for chunk in chunks {
      if chunk.path() != path || chunk.text().length() == 0 {
        continue
      }
      if @graph.is_skipped_evidence_path(chunk.path()) {
        continue
      }
      let take = match best {
        None => true
        Some(current) =>
          if chunk.start_line() < current.start_line() {
            true
          } else if chunk.start_line() > current.start_line() {
            false
          } else {
            chunk.id() < current.id()
          }
      }
      if take {
        best = Some(chunk)
      }
    }
    match best {
      Some(chunk) => {
        let item_r = @context.EvidenceItem::from_chunk(chunk, 1.0, chunk.id())
        match item_r {
          Ok(item) => selected.push(item)
          Err(e) => return Err(from_context(e))
        }
      }
      None => ()
    }
  }
  let selected_table = @context.EvidenceTable::make(page_id, selected)
  let (clean_table, findings) = @context.sanitize_evidence_table(selected_table)
  let stats = sensitive_stats_of(findings)
  let clean_by_id : @hashmap.HashMap[String, @context.EvidenceItem] = @hashmap.HashMap([],
  )
  for item in clean_table.items() {
    clean_by_id.set(item.evidence_id(), item)
  }
  let clean_items : Array[@context.EvidenceItem] = []
  let evidence_ids : Array[String] = []
  let evidence_paths : Array[@model.RepoPath] = []
  for item in selected {
    match clean_by_id.get(item.evidence_id()) {
      Some(clean) => {
        clean_items.push(clean)
        evidence_ids.push(clean.evidence_id())
        match clean.path() {
          Some(path) => push_source_if_new(evidence_paths, path)
          None => ()
        }
      }
      None => ()
    }
  }
  let policy = selector_policy_for_kind(@plan.PageKind::ReferencedPackage)
  Ok(PageContext::{
    pack: @context.ContextPack::from_selected(
      page_id,
      @context.PAGE_JSON_SYSTEM_PROMPT,
      clean_items,
      @context.page_json_style_constraint(language),
    ),
    evidence_ids,
    evidence_paths,
    top_k: policy.top_k(),
    budget_chars: policy.max_chars(),
    available_sources: evidence_paths.length(),
    scan_stats: stats,
    system_diagram: None,
    diagram_warnings: [],
  })
}

// ---------------------------------------------------------------------------
// Deterministic PageIr JSON content
// ---------------------------------------------------------------------------

///|
/// Escape one string for a JSON double-quoted value.
fn om_json_string(text : String) -> String {
  let buf = StringBuilder()
  buf.write_char('"')
  for c in text {
    let code = c.to_int()
    if c == '"' {
      buf.write_char('\\')
      buf.write_char('"')
    } else if c == '\\' {
      buf.write_char('\\')
      buf.write_char('\\')
    } else if code == 10 {
      buf.write_char('\\')
      buf.write_char('n')
    } else if code == 13 {
      buf.write_char('\\')
      buf.write_char('r')
    } else if code == 9 {
      buf.write_char('\\')
      buf.write_char('t')
    } else if code < 0x20 {
      let hi = code / 16
      let lo = code % 16
      let hi_code = if hi < 10 { 48 + hi } else { 87 + hi }
      let lo_code = if lo < 10 { 48 + lo } else { 87 + lo }
      buf.write_char('\\')
      buf.write_char('u')
      buf.write_char('0')
      buf.write_char('0')
      buf.write_char(hi_code.unsafe_to_char())
      buf.write_char(lo_code.unsafe_to_char())
    } else {
      buf.write_char(c)
    }
  }
  buf.write_char('"')
  buf.to_string()
}

///|
/// Flatten one text to a single printable line: control/line separators become
/// spaces, whitespace runs collapse, and `#`/`:` become full-width so no
/// `#L<digit>` or `path:Lx-Ly` citation-leak shape can survive.
fn om_flatten_summary(raw : String, evidence_ids : Array[String]) -> String {
  let mut text = raw
  for id in evidence_ids {
    if id.length() > 0 {
      text = text.replace_all(old=id, new="[引用]")
    }
  }
  let buf = StringBuilder()
  let mut has_output = false
  let mut pending_space = false
  for c in text {
    let code = c.to_int()
    let is_control = code < 32 ||
      (code >= 127 && code <= 159) ||
      code == 0x2028 ||
      code == 0x2029
    if is_control || c == ' ' || c == '\t' {
      if has_output {
        pending_space = true
      }
      continue
    }
    if pending_space {
      buf.write_char(' ')
      pending_space = false
    }
    has_output = true
    if c == '#' {
      buf.write_char('＃')
    } else if c == ':' {
      buf.write_char('：')
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string().trim().to_owned()
}

///|
/// Truncate `text` to at most `max_chars` Unicode scalar values.
fn om_truncate_chars(text : String, max_chars : Int32) -> String {
  let buf = StringBuilder()
  let mut count = 0
  for c in text {
    if count >= max_chars {
      break
    }
    buf.write_char(c)
    count = count + 1
  }
  buf.to_string()
}

///|
/// Sanitize and truncate one summary text for the deterministic index page.
fn om_sanitize_summary(
  raw : String,
  evidence_ids : Array[String],
  max_chars : Int32,
) -> String {
  om_truncate_chars(om_flatten_summary(raw, evidence_ids), max_chars)
}

///|
/// Extract a deterministic short description from manifest text: the value of
/// a `description` key when present, otherwise the first non-empty non-comment
/// line. Returns the empty string when the text carries no such line.
fn om_manifest_description(text : String) -> String {
  let mut fallback = ""
  for raw in text.split("\n") {
    let line = raw.trim().to_owned()
    if line.length() == 0 {
      continue
    }
    let lower = line.to_lower()
    if lower.has_prefix("#") ||
      lower.has_prefix("//") ||
      lower.has_prefix(";") ||
      lower.has_prefix("<!--") {
      continue
    }
    if lower.contains("description") {
      let mut sep = -1
      let mut i = 0
      while i < line.length() {
        let ch = line.at(i).to_int()
        if (ch == 61 || ch == 58) && sep < 0 {
          sep = i
        }
        i = i + 1
      }
      if sep >= 0 {
        let mut value = line[sep + 1:line.length()].trim().to_owned()
        while value.length() > 0 && value.at(value.length() - 1).to_int() == 44 {
          value = value[0:value.length() - 1].trim().to_owned()
        }
        while value.length() > 1 &&
              (
                (
                  value.at(0).to_int() == 34 &&
                  value.at(value.length() - 1).to_int() == 34
                ) ||
                (
                  value.at(0).to_int() == 39 &&
                  value.at(value.length() - 1).to_int() == 39
                )
              ) {
          value = value[1:value.length() - 1].trim().to_owned()
        }
        if value.length() > 0 {
          return value
        }
      }
    }
    if fallback.length() == 0 {
      fallback = line
    }
  }
  fallback
}

///|
/// Extract a deterministic short README summary: the first non-empty line
/// with leading Markdown heading markers removed.
fn om_readme_summary(text : String) -> String {
  for raw in text.split("\n") {
    let line = raw.trim().to_owned()
    if line.length() == 0 {
      continue
    }
    let mut start = 0
    while start < line.length() && line.at(start).to_int() == 35 {
      start = start + 1
    }
    let stripped = line[start:line.length()].trim().to_owned()
    if stripped.length() > 0 {
      return stripped
    }
  }
  ""
}

///|
/// Collect the first manifest/README evidence text per listed package root in
/// one pass over the page evidence pack (deepest listed root owns each path).
fn om_package_summary_sources(
  listed : Array[String],
  pack : @context.ContextPack,
) -> (@hashmap.HashMap[String, String], @hashmap.HashMap[String, String]) {
  let manifest_texts : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  let readme_texts : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  let listed_index = om_listed_root_index(listed)
  for item in pack.items() {
    match item.path() {
      None => ()
      Some(path) => {
        let path_text = path.to_string()
        match om_owner_with_index(listed_index, path_text) {
          Some(owner) =>
            if !manifest_texts.contains(owner) && om_is_manifest_path(path_text) {
              manifest_texts.set(owner, item.text())
            } else if !readme_texts.contains(owner) &&
              om_is_readme_path(path_text) {
              readme_texts.set(owner, item.text())
            }
          None => ()
        }
      }
    }
  }
  (manifest_texts, readme_texts)
}

///|
/// Build the deterministic strict PageIr JSON body for the synthetic
/// other-modules index page (ADR-015): title, TOC, required `目录` section with
/// an overview sentence, one paragraph + exact inclusion command block per
/// listed package, and one citation block carrying the page evidence ids.
fn other_modules_page_ir_json(
  plan_result : @plan.PlanResult,
  page_plan : @plan.PagePlan,
  page_ctx : PageContext,
) -> String {
  let listed = @plan.listed_package_roots(plan_result)
  let evidence_ids = page_ctx.evidence_ids
  let (manifest_texts, readme_texts) = om_package_summary_sources(
    listed,
    page_ctx.pack,
  )
  let block_list : Array[String] = []
  block_list.push(
    "{\"type\":\"heading\",\"level\":1,\"text\":" +
    om_json_string("其他模块索引") +
    "}",
  )
  block_list.push("{\"type\":\"toc\"}")
  block_list.push(
    "{\"type\":\"heading\",\"level\":2,\"text\":" +
    om_json_string("目录") +
    "}",
  )
  let overview = "本页是其他模块索引：以下列出的模块未纳入本次默认深度生成，因此没有独立的深度页面。本页按确定性顺序给出每个模块的包路径、清单描述摘要、README 摘要与精确纳入命令；如需为某个模块生成深度页面，请按对应命令单独纳入。该索引由系统确定性生成，不包含模型自由文本。" +
    listed.length().to_string() +
    " 个模块列在下方。"
  block_list.push(
    "{\"type\":\"paragraph\",\"text\":" + om_json_string(overview) + "}",
  )
  for root in listed {
    let manifest_text = match manifest_texts.get(root) {
      Some(text) => text
      None => ""
    }
    let readme_text = match readme_texts.get(root) {
      Some(text) => text
      None => ""
    }
    let manifest_desc = if manifest_text.length() == 0 {
      ""
    } else {
      om_sanitize_summary(
        om_manifest_description(manifest_text),
        evidence_ids,
        80,
      )
    }
    let readme_summary = if readme_text.length() == 0 {
      ""
    } else {
      om_sanitize_summary(om_readme_summary(readme_text), evidence_ids, 120)
    }
    let description = if manifest_desc.length() == 0 {
      "未找到清单描述"
    } else {
      manifest_desc
    }
    let readme_text = if readme_summary.length() == 0 {
      "未找到 README 摘要"
    } else {
      readme_summary
    }
    let safe_root = om_sanitize_summary(root, evidence_ids, 200)
    let paragraph = "模块 " +
      safe_root +
      "：清单描述摘要：" +
      description +
      "；README 摘要：" +
      readme_text +
      "。精确纳入命令见下方代码块。"
    block_list.push(
      "{\"type\":\"paragraph\",\"text\":" + om_json_string(paragraph) + "}",
    )
    let command = "mw generate . --package '" + root + "'"
    block_list.push(
      "{\"type\":\"code\",\"language\":\"bash\",\"text\":" +
      om_json_string(command) +
      ",\"evidence_ids\":[]}",
    )
  }
  if evidence_ids.length() > 0 {
    let mut ids = "["
    let mut id_first = true
    for id in evidence_ids {
      if !id_first {
        ids = ids + ","
      }
      id_first = false
      ids = ids + om_json_string(id)
    }
    ids = ids + "]"
    block_list.push("{\"type\":\"citation\",\"evidence_ids\":" + ids + "}")
  }
  let mut blocks = "["
  let mut block_first = true
  for block in block_list {
    if !block_first {
      blocks = blocks + ","
    }
    block_first = false
    blocks = blocks + block
  }
  blocks = blocks + "]"
  "{\"schema_version\":1,\"page_id\":" +
  om_json_string(page_plan.page_identity()) +
  ",\"confidence\":\"high\",\"blocks\":" +
  blocks +
  "}"
}

///|
/// Process the synthetic other-modules index page through the same template /
/// render / validation / audit gate as model pages, with zero model calls and
/// zero budget reservations. Returns the page-scoped evidence and processed
/// output, or the stable withhold reason on malformed/failed rendering.
fn process_other_modules_page(
  page_plan : @plan.PagePlan,
  page_ctx : PageContext,
  plan_result : @plan.PlanResult,
  snapshot : @model.Snapshot,
  evidence : Array[@model.Evidence],
  options : GenerateOptions,
) -> Result[(Array[@model.Evidence], ProcessedPage), String] {
  let page_evidence = page_scoped_evidence(evidence, page_ctx)
  let body = other_modules_page_ir_json(plan_result, page_plan, page_ctx)
  match
    process_page_output(
      body,
      snapshot,
      page_evidence,
      page_ctx.available_sources,
      options.output_format,
      options,
      page_plan,
      system_diagram?=None,
    ) {
    Ok(processed) => Ok((page_evidence, processed))
    Err(reason) => Err(reason)
  }
}

///|
/// Canonical scope/report package name for a raw package root (`""` -> ".").
fn scope_package_name(root : String) -> String {
  if root.length() == 0 {
    "."
  } else {
    root
  }
}

///|
/// Normalize raw package-root lists for report/coverage artifacts (root `""`
/// becomes ".", sorted and de-duplicated).
fn scope_package_names(roots : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for root in roots {
    let name = scope_package_name(root)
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
