// L0 end-to-end tests for thick-package splitting (ADR-013): deterministic
// plan children, page-scoped evidence, two-phase synthesis summaries and
// incremental regeneration of only the affected child page.

///|
fn ts_body_text(tag : String) -> String {
  let mut out = "// " + tag + "\n"
  let mut i = 0
  while i < 70 {
    out = out +
      "pub fn " +
      tag +
      "_" +
      i.to_string() +
      "() -> Int { " +
      i.to_string() +
      " }\n"
    i = i + 1
  }
  out
}

///|
fn ts_files(alpha_a1 : String, thick_readme : String) -> Array[@spi.FakeFile] {
  let files : Array[@spi.FakeFile] = [
    gen_file("a-arch/package.json", "{\"name\":\"a-arch\"}\n"),
    gen_file("a-arch/README.md", "# Arch\n\nArchitecture seed package.\n"),
    gen_file("a-arch/a.mbt", ts_body_text("arch")),
    // ADR-019 C0 fixture migration: empty-language `.json` chunks are now kept
    // as text, so extra source files keep the ADR-017 source-citation ratio
    // above 60% without weakening the gate.
    gen_file("a-arch/arch_extra1.mbt", "pub fn arch_extra1() -> Int { 1 }\n"),
    gen_file("a-arch/arch_extra2.mbt", "pub fn arch_extra2() -> Int { 2 }\n"),
    gen_file("a-arch/arch_extra3.mbt", "pub fn arch_extra3() -> Int { 3 }\n"),
    gen_file("packages/thick/package.json", "{\"name\":\"thick\"}\n"),
    gen_file("packages/thick/README.md", thick_readme),
    gen_file("packages/thick/AGENTS.md", "# Agents\n\nShared agent context.\n"),
    gen_file("packages/thick/shared.mbt", ts_body_text("shared")),
    gen_file("packages/thick/core1.mbt", "pub fn core1() -> Int { 1 }\n"),
    gen_file("packages/thick/core2.mbt", "pub fn core2() -> Int { 2 }\n"),
    gen_file("packages/thick/core3.mbt", "pub fn core3() -> Int { 3 }\n"),
    gen_file("packages/thick/core4.mbt", "pub fn core4() -> Int { 4 }\n"),
    gen_file("packages/thick/alpha/a1.mbt", alpha_a1),
    gen_file("packages/thick/alpha/a2.mbt", ts_body_text("alpha2")),
    gen_file("packages/thick/alpha/a3.mbt", ts_body_text("alpha3")),
    gen_file("packages/thick/alpha/a4.mbt", ts_body_text("alpha4")),
    gen_file("packages/thick/beta/b1.mbt", ts_body_text("beta1")),
    gen_file("packages/thick/beta/b2.mbt", ts_body_text("beta2")),
    gen_file("packages/thick/beta/b3.mbt", ts_body_text("beta3")),
    gen_file("packages/thick/delta/d1.mbt", ts_body_text("delta1")),
    gen_file("packages/thick/delta/d2.mbt", ts_body_text("delta2")),
    gen_file("packages/thick/delta/d3.mbt", ts_body_text("delta3")),
    gen_file("packages/thick/epsilon/e1.mbt", ts_body_text("epsilon1")),
    gen_file("packages/thick/epsilon/e2.mbt", ts_body_text("epsilon2")),
    gen_file("packages/thick/epsilon/e3.mbt", ts_body_text("epsilon3")),
    gen_file("packages/thick/gamma/g1.mbt", ts_body_text("gamma1")),
    gen_file("packages/thick/gamma/g2.mbt", ts_body_text("gamma2")),
    gen_file("packages/thick/gamma/g3.mbt", ts_body_text("gamma3")),
  ]
  files
}

///|
fn ts_evidence_bindings(user : String) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for raw in user.split("\n") {
    let line = raw.to_owned()
    if !line.has_prefix("<<<MOONWIKI_UNTRUSTED_EVIDENCE id=") {
      continue
    }
    let mut id = ""
    let mut path = ""
    for part in line.split(" ") {
      let token = part.to_owned()
      if token.has_prefix("id=") {
        id = token[3:token.length()].to_owned()
      } else if token.has_prefix("path=") {
        path = token[5:token.length()].to_owned()
      }
    }
    if id.length() == 0 || path.length() == 0 {
      continue
    }
    let mut seen = false
    for pair in out {
      if pair.1 == path {
        seen = true
        break
      }
    }
    if !seen {
      out.push((id, path))
    }
  }
  out
}

///|
fn ts_line_value(user : String, prefix : String) -> String {
  for raw in user.split("\n") {
    let line = raw.trim().to_owned()
    if line.has_prefix(prefix) {
      return line[prefix.length():line.length()].trim().to_owned()
    }
  }
  ""
}

///|
fn ts_required_sections(user : String) -> Array[String] {
  let marker = "Use exactly these H2 sections in this order: "
  match user.find(marker) {
    Some(pos) => {
      let rest = user[pos + marker.length():]
      match rest.find("。") {
        Some(end) => {
          let sections : Array[String] = []
          for raw in rest[:end].split("、") {
            let section = raw.trim().to_owned()
            if section.length() > 0 {
              sections.push(section)
            }
          }
          if sections.length() > 0 {
            return sections
          }
        }
        None => ()
      }
    }
    None => ()
  }
  [
    "定位与职责", "文件与符号", "依赖与被依赖", "关键流程", "常见改动点",
    "排障",
  ]
}

///|
fn ts_page_identity(user : String) -> String {
  let package_root = ts_line_value(user, "Generate the wiki page for package: ")
  // Split child scope line: `Subpage scope: <seg> (child page <section_path> of package <root>)`.
  match user.find("(child page ") {
    Some(pos) => {
      let rest = user[pos + "(child page ".length():]
      match rest.find(" of package ") {
        Some(end) => rest[:end].trim().to_owned()
        None => package_root
      }
    }
    None => if package_root.length() == 0 { "overview" } else { package_root }
  }
}

///|
fn ts_page_json(user : String) -> String {
  let identity = ts_page_identity(user)
  let kind_label = ts_line_value(user, "Page kind: ")
  let sections = ts_required_sections(user)
  let bindings = ts_evidence_bindings(user)
  let padding = if kind_label == "Architecture" {
    "x".repeat(10_500)
  } else {
    "x".repeat(6_500)
  }
  let per_section = if sections.length() > 0 {
    padding[:padding.length() / sections.length()].to_owned()
  } else {
    padding
  }
  let mut blocks = "{\"type\":\"heading\",\"level\":1,\"text\":\"Page " +
    identity +
    "\"}"
  let mut si = 0
  while si < sections.length() {
    blocks = blocks +
      ",{\"type\":\"heading\",\"level\":2,\"text\":\"" +
      sections[si] +
      "\"}"
    if si == 0 {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"" +
        per_section +
        "\"}"
      let mut cited = 0
      for pair in bindings {
        if cited >= 6 {
          break
        }
        blocks = blocks +
          ",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Cited source " +
          cited.to_string() +
          "\",\"evidence_ids\":[\"" +
          pair.0 +
          "\"]}"
        cited = cited + 1
      }
    } else {
      blocks = blocks +
        ",{\"type\":\"paragraph\",\"text\":\"" +
        per_section +
        "\"}"
    }
    si = si + 1
  }
  "{\"schema_version\":1,\"page_id\":\"" +
  identity +
  "\",\"confidence\":\"high\",\"blocks\":[" +
  blocks +
  "]}"
}

///|
struct ThickModel {
  caps : @spi.ModelCapabilities
  requests : Array[@spi.ModelRequest]
}

///|
fn ThickModel::make(caps : @spi.ModelCapabilities) -> ThickModel {
  ThickModel::{ caps, requests: [], }
}

///|
impl @spi.ModelProvider for ThickModel with fn capabilities(self : ThickModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for ThickModel with fn[T : @spi.CancellationToken] complete(
  self : ThickModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.requests.push(request)
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let usage = must_spi(@spi.Usage::make(100, 50, 150), "usage")
  Ok(
    @spi.ModelResponse::make(
      ts_page_json(user),
      @spi.FinishReason::Stop,
      usage,
      false,
    ),
  )
}

///|
fn ts_evidence_path(evidence_id : String) -> String {
  match evidence_id.find("#") {
    Some(pos) => evidence_id[:pos].to_owned()
    None => evidence_id
  }
}

///|
fn ts_provenance(
  report : @usecases.GenerateReport,
  options : @usecases.GenerateOptions,
) -> Array[@usecases.IncrementalPageProvenance] {
  let out : Array[@usecases.IncrementalPageProvenance] = []
  for page in report.plan.pages() {
    if !page.included() {
      continue
    }
    let deps = @usecases.page_scoped_dependency_files(
      report.snapshot,
      report.plan,
      page,
    )
    let prim : Array[(String, String)] = []
    for (path, hash) in deps {
      prim.push((path.to_string(), hash))
    }
    let identity = page.page_identity()
    let fingerprint = @usecases.page_generation_fingerprint_for(
      options.output_format,
      options.model_name,
      options.provider,
      options.language,
      identity,
      @usecases.page_kind_token(page.page_kind()),
      page.include_reason(),
      prim,
    )
    out.push(
      @usecases.IncrementalPageProvenance::make(
        identity,
        prim,
        Some("h-" + identity),
        Some("h-" + identity),
        Some(fingerprint),
        "generated",
        None,
      ),
    )
  }
  out
}

///|
fn ts_generate(
  files : Array[@spi.FakeFile],
  options : @usecases.GenerateOptions,
) -> (@usecases.GenerateReport, ThickModel) {
  let git = gen_git(files)
  let model = ThickModel::make(model_caps())
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let progress = @spi.RecordingProgressSink::make()
  let services = @usecases.Services::make(git, model, embedding, progress)
  let cancel = @spi.FakeCancellationToken::make()
  let report = must(@usecases.generate(services, options, cancel), "generate")
  (report, model)
}

///|
test "thick split generate: plan identity, evidence scope and synthesis order" {
  let files = ts_files(ts_body_text("alpha1"), "# Thick\n\nShared summary.\n")
  let (report, model) = ts_generate(files, base_options())
  let mut plan_names = ""
  for page in report.plan.pages() {
    plan_names = plan_names +
      page.page_identity() +
      "/" +
      page.doc_kind().to_string() +
      "/" +
      (if page.included() { "1" } else { "0" }) +
      "/" +
      page.include_reason() +
      ";"
  }
  let mut warn_text = ""
  for w in report.warnings {
    warn_text = warn_text + "[" + w + "]"
  }
  let mut bind_text = ""
  for request in model.requests {
    let user = if request.messages().length() >= 2 {
      request.messages()[1].content()
    } else {
      ""
    }
    let mut paths = ""
    for pair in ts_evidence_bindings(user) {
      paths = paths + pair.1 + "|"
    }
    bind_text = bind_text +
      ts_page_identity(user) +
      ":" +
      ts_evidence_bindings(user).length().to_string() +
      "[" +
      paths +
      "];"
  }
  assert_true(
    report.accepted_count() == 6,
    msg="arch + parent + 4 children accepted, got " +
      report.accepted_count().to_string() +
      " warnings=" +
      report.warnings.length().to_string() +
      " plan=" +
      plan_names +
      " bind=" +
      bind_text +
      " w=" +
      warn_text,
  )
  assert_true(report.failed_count() == 0, msg="no failed pages")
  // Plan identity invariants.
  let identities : Array[String] = []
  let child_ids : Array[String] = []
  assert_true(report.plan.included_count() == 6, msg="six included pages")
  for page in report.plan.pages() {
    if !page.included() {
      continue
    }
    for existing in identities {
      assert_true(
        existing != page.page_identity(),
        msg="duplicate page identity: " + existing,
      )
    }
    identities.push(page.page_identity())
    if page.is_split_child() {
      child_ids.push(page.page_identity())
      assert_true(page.priority() == 13, msg="child priority is 13")
      assert_true(
        page.parent_id() == Some("modules/packages/thick"),
        msg="child tree parent is the parent package page",
      )
    }
  }
  assert_true(child_ids.length() == 4, msg="four split child pages")

  // Evidence scope: each child sees only its subdirectory + shared direct
  // package files; the parent excludes all split-out subdirectories.
  for generated in report.pages {
    assert_true(generated.success, msg="generated page succeeds")
    if generated.page_id.has_prefix("modules/packages/thick/") {
      let seg = generated.page_id["modules/packages/thick/".length():].to_owned()
      for id in generated.evidence_ids {
        let path = ts_evidence_path(id)
        let under_own = path == "packages/thick/" + seg ||
          path.has_prefix("packages/thick/" + seg + "/")
        let direct = path == "packages/thick/package.json" ||
          path == "packages/thick/README.md" ||
          path == "packages/thick/AGENTS.md" ||
          path == "packages/thick/shared.mbt" ||
          // ADR-019 C0 fixture migration: extra package-root source files are
          // shared context and therefore inside a split child's scope.
          path == "packages/thick/core1.mbt" ||
          path == "packages/thick/core2.mbt" ||
          path == "packages/thick/core3.mbt" ||
          path == "packages/thick/core4.mbt"
        assert_true(
          under_own || direct,
          msg="child " + generated.page_id + " evidence outside scope: " + path,
        )
      }
    } else if generated.page_id == "packages/thick" {
      for id in generated.evidence_ids {
        let path = ts_evidence_path(id)
        assert_true(
          path.has_prefix("packages/thick/"),
          msg="parent evidence inside package: " + path,
        )
        for excluded in ["alpha/", "beta/", "delta/", "epsilon/"] {
          assert_true(
            !path.has_prefix("packages/thick/" + excluded),
            msg="parent evidence must exclude split subdir: " + path,
          )
        }
      }
    }
  }
  // Two-phase synthesis: the architecture page prompt carries summaries keyed
  // by page identity, fenced, with the parent summary before its children.
  let mut arch_prompt = ""
  for request in model.requests {
    let user = if request.messages().length() >= 2 {
      request.messages()[1].content()
    } else {
      ""
    }
    if user.contains("Synthesize this architecture page") {
      arch_prompt = user
    }
  }
  assert_true(
    arch_prompt.length() > 0,
    msg="architecture synthesis prompt recorded",
  )
  assert_true(
    arch_prompt.contains("<<<MOONWIKI-UNTRUSTED-SYNTHESIS-DATA v1>>>"),
    msg="synthesis summaries are fenced",
  )
  assert_true(
    arch_prompt.contains("id=modules/packages/thick;"),
    msg="parent summary included",
  )
  assert_true(
    arch_prompt.contains("id=modules/packages/thick/alpha;"),
    msg="alpha child summary included",
  )
  assert_true(
    arch_prompt.contains("id=modules/packages/thick/epsilon;"),
    msg="epsilon child summary included",
  )
  let parent_pos = match arch_prompt.find("id=modules/packages/thick;") {
    Some(pos) => pos
    None => -1
  }
  let child_pos = match arch_prompt.find("id=modules/packages/thick/alpha;") {
    Some(pos) => pos
    None => -1
  }
  assert_true(
    parent_pos >= 0 && child_pos > parent_pos,
    msg="parent summary sorts before child summaries",
  )
}

///|
test "thick split incremental: only changed child regenerates and no-change is zero calls" {
  let baseline_files = ts_files(
    ts_body_text("alpha1"),
    "# Thick\n\nShared summary.\n",
  )
  let options = base_options()
  let (baseline, _model) = ts_generate(baseline_files, options)
  let provenance = ts_provenance(baseline, options)
  assert_true(provenance.length() == 6, msg="provenance covers six pages")

  // No change -> zero model calls and a strict no_change run.
  let git_same = gen_git(baseline_files)
  let model_same = ThickModel::make(model_caps())
  let embedding_same = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let services_same = @usecases.Services::make(
    git_same,
    model_same,
    embedding_same,
    @spi.RecordingProgressSink::make(),
  )
  let inc_same = @usecases.IncrementalUpdateOptions::make(
    { ..options, run_id: "run-same", },
    provenance,
    Some(@usecases.plan_structural_hash(baseline.plan)),
    true,
    false,
  )
  let same_report = must(
    @usecases.update_incremental(
      services_same,
      inc_same,
      @spi.FakeCancellationToken::make(),
    ),
    "no-change incremental",
  )
  assert_true(same_report.no_change, msg="no-change run flagged")
  assert_true(
    model_same.requests.length() == 0,
    msg="zero model calls when nothing changed",
  )

  // Change alpha/a1.mbt only: only the alpha child page regenerates.
  let changed_files = ts_files(
    ts_body_text("alpha1_changed"),
    "# Thick\n\nShared summary.\n",
  )
  let git_changed = gen_git(changed_files)
  let model_changed = ThickModel::make(model_caps())
  let embedding_changed = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let services_changed = @usecases.Services::make(
    git_changed,
    model_changed,
    embedding_changed,
    @spi.RecordingProgressSink::make(),
  )
  let inc_changed = @usecases.IncrementalUpdateOptions::make(
    { ..options, run_id: "run-alpha", },
    provenance,
    Some(@usecases.plan_structural_hash(baseline.plan)),
    true,
    false,
  )
  let alpha_report = must(
    @usecases.update_incremental(
      services_changed,
      inc_changed,
      @spi.FakeCancellationToken::make(),
    ),
    "alpha incremental",
  )
  assert_true(
    model_changed.requests.length() == 1,
    msg="exactly one model call for the changed subdirectory, got " +
      model_changed.requests.length().to_string(),
  )
  assert_true(
    alpha_report.regenerated.length() == 1 &&
    alpha_report.regenerated[0].page_id == "modules/packages/thick/alpha",
    msg="only the alpha child page regenerated",
  )
  assert_true(
    alpha_report.preserved.length() == 5,
    msg="five unaffected pages preserved",
  )

  // Change a shared package-root file: parent and every child regenerate.
  let shared_files = ts_files(
    ts_body_text("alpha1"),
    "# Thick\n\nShared summary changed.\n",
  )
  let git_shared = gen_git(shared_files)
  let model_shared = ThickModel::make(model_caps())
  let embedding_shared = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let services_shared = @usecases.Services::make(
    git_shared,
    model_shared,
    embedding_shared,
    @spi.RecordingProgressSink::make(),
  )
  let inc_shared = @usecases.IncrementalUpdateOptions::make(
    { ..options, run_id: "run-shared", },
    provenance,
    Some(@usecases.plan_structural_hash(baseline.plan)),
    true,
    false,
  )
  let shared_report = must(
    @usecases.update_incremental(
      services_shared,
      inc_shared,
      @spi.FakeCancellationToken::make(),
    ),
    "shared incremental",
  )
  assert_true(
    model_shared.requests.length() == 5,
    msg="shared file change regenerates parent + 4 children, got " +
      model_shared.requests.length().to_string(),
  )
  assert_true(
    shared_report.regenerated.length() == 5,
    msg="five split-related pages regenerated",
  )
}

///|
test "thick split incremental: old state without split children upgrades and regenerates" {
  let files = ts_files(ts_body_text("alpha1"), "# Thick\n\nShared summary.\n")
  let options = base_options()
  let (baseline, _model) = ts_generate(files, options)
  let provenance = ts_provenance(baseline, options)
  // Simulate an old state (pre-split plan): the parent page recorded every
  // eligible file under its root and no child pages existed.
  let mut parent_kind_token = ""
  for plan_page in baseline.plan.pages() {
    if plan_page.page_identity() == "packages/thick" {
      parent_kind_token = @usecases.page_kind_token(plan_page.page_kind())
    }
  }
  let old_deps = @usecases.page_dependency_files(
    baseline.snapshot,
    "packages/thick",
  )
  let old_prim : Array[(String, String)] = []
  for (path, hash) in old_deps {
    old_prim.push((path.to_string(), hash))
  }
  let old_parent_fp = @usecases.page_generation_fingerprint_for(
    options.output_format,
    options.model_name,
    options.provider,
    options.language,
    "packages/thick",
    parent_kind_token,
    "remaining reachable package",
    old_prim,
  )
  let old_provenance : Array[@usecases.IncrementalPageProvenance] = []
  for prov in provenance {
    if prov.page_id == "packages/thick" {
      old_provenance.push(
        @usecases.IncrementalPageProvenance::make(
          "packages/thick",
          old_prim,
          Some("h-packages/thick"),
          Some("h-packages/thick"),
          Some(old_parent_fp),
          "generated",
          None,
        ),
      )
    } else if !prov.page_id.has_prefix("modules/packages/thick/") {
      old_provenance.push(prov)
    }
  }
  assert_true(
    old_provenance.length() == 2,
    msg="old state has only arch + parent provenance",
  )
  let git = gen_git(files)
  let model = ThickModel::make(model_caps())
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let services = @usecases.Services::make(
    git,
    model,
    embedding,
    @spi.RecordingProgressSink::make(),
  )
  let inc = @usecases.IncrementalUpdateOptions::make(
    { ..options, run_id: "run-upgrade", },
    old_provenance,
    Some(@usecases.plan_structural_hash(baseline.plan)),
    true,
    false,
  )
  let report = must(
    @usecases.update_incremental(
      services,
      inc,
      @spi.FakeCancellationToken::make(),
    ),
    "old-state upgrade update",
  )
  assert_true(
    model.requests.length() == 5,
    msg="old state regenerates parent + four new children, got " +
      model.requests.length().to_string(),
  )
  assert_true(
    report.regenerated.length() == 5,
    msg="five pages regenerated on upgrade",
  )
  let mut saw_parent = false
  for page in report.regenerated {
    if page.page_id == "packages/thick" {
      saw_parent = true
    }
    assert_true(page.success, msg="upgraded page succeeds: " + page.page_id)
  }
  assert_true(saw_parent, msg="parent page regenerated")
  let mut preserved_arch = false
  for id in report.preserved {
    if id == "a-arch" {
      preserved_arch = true
    }
  }
  assert_true(preserved_arch, msg="unchanged architecture page preserved")
}
