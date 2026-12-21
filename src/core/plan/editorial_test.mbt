// ADR-023 blackbox L0 tests for the editorial planning primitives and the
// deterministic expansion of an accepted plan.

///|
fn ed_manifest(path : String, text : String) -> @graph.ManifestText {
  let rp = match @model.RepoPath::parse(path) {
    Ok(p) => p
    Err(_) => abort("fixture manifest path: " + path)
  }
  @graph.ManifestText::make(rp, text)
}

///|
fn ed_list_has(items : Array[String], value : String) -> Bool {
  for item in items {
    if item == value {
      return true
    }
  }
  false
}

///|
fn ed_fixture_graph(
  packages : Array[String],
  thin_packages : Array[String],
) -> (@model.Snapshot, @graph.PackageGraph) {
  let entries : Array[@model.FileEntry] = [
    test_entry("moon.mod", 100),
    test_entry("src/root_file.mbt", 120),
  ]
  let manifests : Array[@graph.ManifestText] = [
    ed_manifest("moon.mod", "name = \"demo\"\n"),
  ]
  for root in packages {
    entries.push(test_entry(root + "/moon.pkg", 30))
    entries.push(test_entry(root + "/src/a.mbt", 220))
    entries.push(test_entry(root + "/src/b.mbt", 240))
    manifests.push(ed_manifest(root + "/moon.pkg", ""))
  }
  for root in thin_packages {
    entries.push(test_entry(root + "/moon.pkg", 30))
    manifests.push(ed_manifest(root + "/moon.pkg", ""))
  }
  let snap = match
    @model.Snapshot::make(
      "snap",
      Some("commit"),
      @model.SourceKind::Git,
      "",
      "pol",
      "man",
      entries,
    ) {
    Ok(s) => s
    Err(_) => abort("fixture snapshot")
  }
  let graph = match @graph.GraphInput::make(snap, manifests) {
    Ok(input) => @graph.analyze(input)
    Err(_) => abort("fixture graph")
  }
  (snap, graph)
}

///|
fn ed_input_with(
  snap : @model.Snapshot,
  graph : @graph.PackageGraph,
  scope : @plan.ScopePolicy,
  budget : @plan.BudgetLimit,
) -> @plan.PlanInput {
  @plan.PlanInput::make(snap, graph, scope, budget, "model-x")
}

///|
fn ed_input(
  snap : @model.Snapshot,
  graph : @graph.PackageGraph,
) -> @plan.PlanInput {
  @plan.PlanInput::make(
    snap,
    graph,
    @plan.ScopePolicy::Auto,
    @plan.BudgetLimit::default(),
    "model-x",
  )
}

///|
fn ed_units(input : @plan.PlanInput) -> Array[@plan.EditorialUnit] {
  @plan.editorial_units(input, 4.0, 0.0)
}

///|
test "editorial: candidate units are stable, product-only and exclude thin packages" {
  let (snap, graph) = ed_fixture_graph(["pkg-a", "pkg-b"], ["pkg-thin"])
  let input = ed_input(snap, graph)
  let units = ed_units(input)
  assert_true(
    units.length() == 2,
    msg="two non-thin product candidate packages",
  )
  let ids : Array[String] = []
  for unit in units {
    ids.push(unit.unit_id)
  }
  assert_true(ed_list_has(ids, "pkg:pkg-a"), msg="pkg-a candidate")
  assert_true(ed_list_has(ids, "pkg:pkg-b"), msg="pkg-b candidate")
  assert_true(!ed_list_has(ids, "pkg:pkg-thin"), msg="thin package not offered")
  assert_true(!ed_list_has(ids, "pkg:"), msg="root package not offered")
  let units2 = ed_units(ed_input(snap, graph))
  let ids2 : Array[String] = []
  for unit in units2 {
    ids2.push(unit.unit_id)
  }
  assert_true(ids == ids2, msg="deterministic unit order")
  // Scope narrowing changes the candidate set and therefore the structure key.
  let key_auto = @plan.editorial_structure_key(input)
  let narrowed = ed_input_with(
    snap,
    graph,
    @plan.ScopePolicy::ExcludeList(["pkg-b"]),
    @plan.BudgetLimit::default(),
  )
  let key_excluded = @plan.editorial_structure_key(narrowed)
  assert_true(key_auto != key_excluded, msg="scope changes structure key")
  // File size / content hash changes do not change the structural key.
  let entries2 : Array[@model.FileEntry] = []
  for entry in snap.entries() {
    let rp = entry.path()
    let size = if rp.to_string() == "pkg-a/src/a.mbt" {
      900
    } else {
      entry.size()
    }
    let made = match
      @model.FileEntry::make(
        rp,
        size,
        "moonbit",
        entry.kind(),
        entry.content_hash() + "-v2",
        entry.eligible(),
        entry.skip_reason(),
        entry.sensitivity(),
      ) {
      Ok(e) => e
      Err(_) => abort("entry")
    }
    entries2.push(made)
  }
  let snap2 = match
    @model.Snapshot::make(
      "snap",
      Some("commit"),
      @model.SourceKind::Git,
      "",
      "pol",
      "man",
      entries2,
    ) {
    Ok(s) => s
    Err(_) => abort("snapshot2")
  }
  let graph2 = match
    @graph.GraphInput::make(snap2, [
      ed_manifest("moon.mod", "name = \"demo\"\n"),
      ed_manifest("pkg-a/moon.pkg", ""),
      ed_manifest("pkg-b/moon.pkg", ""),
      ed_manifest("pkg-thin/moon.pkg", ""),
    ]) {
    Ok(graph_input) => @graph.analyze(graph_input)
    Err(_) => abort("graph2")
  }
  let key2 = @plan.editorial_structure_key(ed_input(snap2, graph2))
  assert_true(key_auto == key2, msg="content/size edits keep structure key")
}

///|
test "editorial: planning mode parsing and page caps" {
  assert_true(@plan.parse_planning_mode("deterministic") is Some(Deterministic))
  assert_true(@plan.parse_planning_mode("llm") is Some(Llm))
  assert_true(@plan.parse_planning_mode("auto") is None)
  assert_true(@plan.PlanningMode::Deterministic.token() == "deterministic")
  assert_true(@plan.PlanningMode::Llm.token() == "llm")
  let snap = test_snapshot([("a.mbt", 10)])
  assert_true(
    @plan.effective_page_cap_for(snap, 0, @plan.PlanningMode::Deterministic) ==
    @plan.AUTO_PAGES_SMALL,
    msg="deterministic keeps auto tier",
  )
  assert_true(
    @plan.effective_page_cap_for(snap, 0, @plan.PlanningMode::Llm) ==
    @plan.PAGE_COUNT_HARD_CAP,
    msg="llm auto uses the 30-page hard cap",
  )
  assert_true(
    @plan.effective_page_cap_for(snap, 12, @plan.PlanningMode::Llm) == 12,
    msg="explicit request stays",
  )
  assert_true(
    @plan.effective_page_cap_for(snap, 100, @plan.PlanningMode::Llm) ==
    @plan.PAGE_COUNT_HARD_CAP,
    msg="explicit request still clamped to 30",
  )
}

///|
test "editorial: output tokens, prompt bounds and fenced prompt" {
  assert_true(@plan.editorial_plan_output_tokens(0) == 2048)
  assert_true(@plan.editorial_plan_output_tokens(500) == 500)
  assert_true(@plan.editorial_plan_output_tokens(8192) == 2048)
  assert_true(@plan.editorial_visible_unit_limit(100, 0, 2048) == 60)
  assert_true(@plan.editorial_visible_unit_limit(100, 8192, 2048) == 60)
  assert_true(@plan.editorial_visible_unit_limit(100, 1200, 2048) == 0)
  assert_true(@plan.editorial_visible_unit_limit(3, 8192, 2048) == 3)
  let (snap, graph) = ed_fixture_graph(["pkg-a", "pkg-b"], [])
  let input = ed_input(snap, graph)
  let units = ed_units(input)
  let visible = @plan.editorial_prompt_units(units, 1)
  assert_true(visible.length() == 1, msg="bounded prompt slice")
  let prompt = @plan.editorial_plan_user_prompt(
    "en",
    visible,
    units.length(),
    30,
  )
  assert_true(prompt.contains(@plan.EDITORIAL_FENCE_OPEN), msg="fence open")
  assert_true(prompt.contains(@plan.EDITORIAL_FENCE_CLOSE), msg="fence close")
  assert_true(
    prompt.contains("Dedicated module page cap for this run: 30"),
    msg="cap shown",
  )
  assert_true(prompt.contains(visible[0].unit_id), msg="visible unit listed")
  assert_true(
    prompt.contains(@plan.EDITORIAL_FENCE_DECLARATION),
    msg="untrusted declaration",
  )
  let system = @plan.editorial_plan_system_prompt()
  assert_true(system.contains(@plan.EDITORIAL_SCHEMA), msg="system schema")
  assert_true(system.contains("advisor"), msg="advisor rule")
}

///|
test "editorial: response validation accepts selection and normalises merges" {
  let (snap, graph) = ed_fixture_graph(["pkg-a", "pkg-b", "pkg-c"], [])
  let input = ed_input(snap, graph)
  let units = ed_units(input)
  let key = @plan.editorial_structure_key(input)
  let response = "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":[" +
    "{\"unit_id\":\"pkg:pkg-a\",\"action\":\"include\",\"reason_code\":\"core\"}," +
    "{\"unit_id\":\"pkg:pkg-b\",\"action\":\"merge_into\",\"merge_into\":\"pkg:pkg-a\",\"reason_code\":\"support\"}," +
    "{\"unit_id\":\"pkg:pkg-c\",\"action\":\"omit\",\"reason_code\":\"other\"}]," +
    "\"suggested_page_count\":4}"
  let plan = match
    @plan.parse_editorial_response(response, "model-x", key, units) {
    Ok(p) => p
    Err(reason) => abort("expected valid plan, got " + reason)
  }
  assert_true(plan.decisions.length() == 3, msg="three decisions")
  assert_true(plan.structure_key == key, msg="structure key stored")
  assert_true(plan.model == "model-x", msg="model stored")
  assert_true(plan.suggested_page_count == Some(4), msg="advisory count stored")
  assert_true(plan.rejected_count() == 0, msg="no rejections")
  assert_true(
    plan.action_for("pkg:pkg-b") == Some(MergeInto("pkg:pkg-a")),
    msg="merge kept",
  )
  assert_true(plan.action_for("pkg:pkg-c") == Some(Omit), msg="omit kept")
  // Equivalent response with different array order yields the same proposal hash.
  let response2 = "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":[" +
    "{\"unit_id\":\"pkg:pkg-c\",\"action\":\"omit\"}," +
    "{\"unit_id\":\"pkg:pkg-a\",\"action\":\"include\",\"reason_code\":\"core\"}," +
    "{\"unit_id\":\"pkg:pkg-b\",\"action\":\"merge_into\",\"merge_into\":\"pkg:pkg-a\",\"reason_code\":\"support\"}]," +
    "\"suggested_page_count\":4}"
  let plan2 = match
    @plan.parse_editorial_response(response2, "model-x", key, units) {
    Ok(p) => p
    Err(reason) => abort("expected valid plan2, got " + reason)
  }
  assert_true(
    plan.proposal_hash == plan2.proposal_hash,
    msg="order-independent hash",
  )
  assert_true(plan.decisions == plan2.decisions, msg="canonical order")
  // JSON round-trip through the persisted plan file parser.
  let text = plan.to_json()
  let parsed = match @plan.editorial_plan_from_json(text) {
    Ok(p) => p
    Err(reason) => abort("plan file roundtrip failed: " + reason)
  }
  assert_true(parsed == plan, msg="plan file roundtrip equality")
}

///|
test "editorial: invalid decisions are counted and cycles break safely" {
  let (snap, graph) = ed_fixture_graph(["pkg-a", "pkg-b", "pkg-c"], [])
  let input = ed_input(snap, graph)
  let units = ed_units(input)
  let key = @plan.editorial_structure_key(input)
  let response = "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":[" +
    "{\"unit_id\":\"pkg:ghost\",\"action\":\"include\"}," +
    "{\"unit_id\":\"pkg:pkg-a\",\"action\":\"include\"}," +
    "{\"unit_id\":\"pkg:pkg-a\",\"action\":\"omit\"}," +
    "{\"unit_id\":\"pkg:pkg-b\",\"action\":\"merge_into\",\"merge_into\":\"pkg:pkg-b\"}," +
    "{\"unit_id\":\"pkg:pkg-c\",\"action\":\"merge_into\",\"merge_into\":\"pkg:ghost\"}," +
    "{\"unit_id\":\"pkg:pkg-unknown\",\"action\":\"bogus\"}]}"
  let plan = match
    @plan.parse_editorial_response(response, "model-x", key, units) {
    Ok(p) => p
    Err(reason) => abort("expected normalised plan, got " + reason)
  }
  assert_true(plan.rejected_unknown_unit == 2, msg="unknown unit ids counted")
  assert_true(plan.rejected_duplicate == 1, msg="duplicate decision counted")
  assert_true(
    plan.rejected_invalid_merge == 2,
    msg="self/unknown merge normalized",
  )
  assert_true(
    plan.action_for("pkg:pkg-b") == Some(Include),
    msg="self-merge becomes include",
  )
  assert_true(
    plan.action_for("pkg:pkg-c") == Some(Include),
    msg="unknown-target merge becomes include",
  )
  // Validation rejects malformed / wrong-schema / empty / oversized responses.
  match @plan.parse_editorial_response("not json", "m", key, units) {
    Err(reason) => assert_true(reason == "malformed-json")
    Ok(_) => assert_true(false, msg="malformed must fail")
  }
  match
    @plan.parse_editorial_response(
      "{\"schema\":\"other\",\"decisions\":[]}", "m", key, units,
    ) {
    Err(reason) => assert_true(reason == "bad-schema")
    Ok(_) => assert_true(false, msg="wrong schema must fail")
  }
  match
    @plan.parse_editorial_response(
      "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":[{\"unit_id\":\"pkg:ghost\",\"action\":\"include\"}]}",
      "m", key, units,
    ) {
    Err(reason) => assert_true(reason == "no-valid-decisions")
    Ok(_) => assert_true(false, msg="no valid decision must fail")
  }
  let buf = StringBuilder()
  let mut i = 0
  while i < @plan.EDITORIAL_MAX_RESPONSE_CHARS + 1 {
    buf.write_string("x")
    i = i + 1
  }
  let huge = buf.to_string()
  match @plan.parse_editorial_response(huge, "m", key, units) {
    Err(reason) => assert_true(reason == "oversized-response")
    Ok(_) => assert_true(false, msg="oversized must fail")
  }
}

///|
test "editorial: merge chains and cycles normalize deterministically" {
  let (snap, graph) = ed_fixture_graph(["pkg-a", "pkg-b", "pkg-c"], [])
  let input = ed_input(snap, graph)
  let units = ed_units(input)
  let key = @plan.editorial_structure_key(input)
  let chain = "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":[" +
    "{\"unit_id\":\"pkg:pkg-a\",\"action\":\"include\"}," +
    "{\"unit_id\":\"pkg:pkg-b\",\"action\":\"merge_into\",\"merge_into\":\"pkg:pkg-a\"}," +
    "{\"unit_id\":\"pkg:pkg-c\",\"action\":\"merge_into\",\"merge_into\":\"pkg:pkg-b\"}]}"
  let plan = match @plan.parse_editorial_response(chain, "m", key, units) {
    Ok(p) => p
    Err(r) => abort(r)
  }
  assert_true(plan.action_for("pkg:pkg-b") == Some(MergeInto("pkg:pkg-a")))
  assert_true(plan.action_for("pkg:pkg-c") == Some(MergeInto("pkg:pkg-b")))
  let cycle = "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":[" +
    "{\"unit_id\":\"pkg:pkg-a\",\"action\":\"merge_into\",\"merge_into\":\"pkg:pkg-b\"}," +
    "{\"unit_id\":\"pkg:pkg-b\",\"action\":\"merge_into\",\"merge_into\":\"pkg:pkg-a\"}]}"
  let cyc = match @plan.parse_editorial_response(cycle, "m", key, units) {
    Ok(p) => p
    Err(r) => abort(r)
  }
  // Deterministic cycle break: the first sorted member becomes include and the
  // remaining edge resolves to a safe merge into it (no cycle remains).
  assert_true(
    cyc.action_for("pkg:pkg-a") == Some(Include),
    msg="cycle broken to include",
  )
  assert_true(
    cyc.action_for("pkg:pkg-b") == Some(MergeInto("pkg:pkg-a")),
    msg="other cycle member resolves safely",
  )
  assert_true(
    cyc.rejected_invalid_merge >= 1,
    msg="cycle counted as invalid merge",
  )
  let into_omit = "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":[" +
    "{\"unit_id\":\"pkg:pkg-a\",\"action\":\"include\"}," +
    "{\"unit_id\":\"pkg:pkg-b\",\"action\":\"omit\"}," +
    "{\"unit_id\":\"pkg:pkg-c\",\"action\":\"merge_into\",\"merge_into\":\"pkg:pkg-b\"}]}"
  let om = match @plan.parse_editorial_response(into_omit, "m", key, units) {
    Ok(p) => p
    Err(r) => abort(r)
  }
  assert_true(
    om.action_for("pkg:pkg-c") == Some(Include),
    msg="merge into omitted becomes include",
  )
}

///|
test "editorial: plan_with_editorial selects pages, keeps visibility and system pages" {
  let (snap, graph) = ed_fixture_graph(["pkg-a", "pkg-b", "pkg-c"], ["pkg-thin"])
  let input = ed_input(snap, graph)
  let units = ed_units(input)
  let key = @plan.editorial_structure_key(input)
  let response = "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":[" +
    "{\"unit_id\":\"pkg:pkg-a\",\"action\":\"include\"}," +
    "{\"unit_id\":\"pkg:pkg-b\",\"action\":\"omit\"}," +
    "{\"unit_id\":\"pkg:pkg-c\",\"action\":\"merge_into\",\"merge_into\":\"pkg:pkg-a\"}]}"
  let editorial = match
    @plan.parse_editorial_response(response, "m", key, units) {
    Ok(p) => p
    Err(r) => abort(r)
  }
  let det = @plan.plan(input, 4.0, 0.0)
  let sel = @plan.plan_with_editorial(input, 4.0, 0.0, editorial)
  let mut det_deep = 0
  for page in det.pages() {
    if page.included() &&
      !page.is_other_modules_index() &&
      page.doc_kind().is_package_page() &&
      page.package_root().to_string().length() > 0 {
      det_deep = det_deep + 1
    }
  }
  assert_true(
    det_deep >= 3,
    msg="deterministic plan includes all three modules",
  )
  let mut selected_a = false
  let mut excluded_b = false
  let mut merged_c = false
  let mut thin_present = false
  let mut index_present = false
  for page in sel.pages() {
    let root = page.package_root().to_string()
    if root == "pkg-a" && page.included() {
      selected_a = true
    }
    if root == "pkg-b" && !page.included() && !page.thin() {
      excluded_b = true
      match page.exclude_reason() {
        Some(reason) =>
          assert_true(reason.contains("editorial plan"), msg=reason)
        None => assert_true(false, msg="expected editorial exclude reason")
      }
    }
    if root == "pkg-c" && !page.included() && !page.thin() {
      merged_c = true
      match page.exclude_reason() {
        Some(reason) =>
          assert_true(reason.contains("merged into pkg:pkg-a"), msg=reason)
        None => assert_true(false, msg="expected merge exclude reason")
      }
    }
    if root == "pkg-thin" && page.thin() && !page.included() {
      thin_present = true
    }
    if page.is_other_modules_index() && page.included() {
      index_present = true
    }
  }
  assert_true(selected_a, msg="selected pkg-a included")
  assert_true(excluded_b, msg="omitted pkg-b excluded with editorial reason")
  assert_true(merged_c, msg="merged pkg-c excluded with merge reason")
  assert_true(thin_present, msg="thin package stays thin/excluded")
  assert_true(
    index_present,
    msg="other-modules index keeps omitted/merged visible",
  )
  assert_true(
    @plan.package_visibility(sel).is_complete(),
    msg="package visibility remains complete",
  )
  let listed = @plan.listed_package_roots(sel)
  assert_true(ed_list_has(listed, "pkg-b"), msg="pkg-b listed")
  assert_true(ed_list_has(listed, "pkg-c"), msg="pkg-c listed")
  // Determinism: same selection twice yields identical page order/inclusion.
  let sel2 = @plan.plan_with_editorial(input, 4.0, 0.0, editorial)
  let sig1 : Array[String] = []
  for page in sel.pages() {
    sig1.push(
      page.page_identity() + ":" + (if page.included() { "1" } else { "0" }),
    )
  }
  let sig2 : Array[String] = []
  for page in sel2.pages() {
    sig2.push(
      page.page_identity() + ":" + (if page.included() { "1" } else { "0" }),
    )
  }
  assert_true(sig1 == sig2, msg="same plan on repeat")
}

///|
test "editorial: plan file parser rejects corrupt or forged files" {
  let (snap, graph) = ed_fixture_graph(["pkg-a"], [])
  let input = ed_input(snap, graph)
  let units = ed_units(input)
  let key = @plan.editorial_structure_key(input)
  let response = "{\"schema\":\"moonwiki-editorial-plan@1\",\"decisions\":[" +
    "{\"unit_id\":\"pkg:pkg-a\",\"action\":\"include\"}]}"
  let plan = match @plan.parse_editorial_response(response, "m", key, units) {
    Ok(p) => p
    Err(r) => abort(r)
  }
  assert_true(
    @plan.editorial_plan_unit_ids_valid(plan, units),
    msg="valid plan matches units",
  )
  match @plan.editorial_plan_from_json("{ not json") {
    Err(reason) => assert_true(reason == "malformed-json")
    Ok(_) => assert_true(false, msg="malformed plan file must fail")
  }
  let bad_schema = "{\"schema\":\"other\",\"structure_key\":\"k\"," +
    "\"proposal_hash\":\"h\",\"model\":\"m\",\"prompt_version\":\"editorial-plan@1\"," +
    "\"suggested_page_count\":null,\"rejected\":{\"unknown_unit\":0,\"duplicate\":0," +
    "\"invalid_action\":0,\"invalid_merge\":0},\"decisions\":[{\"unit_id\":\"pkg:pkg-a\"," +
    "\"action\":\"include\",\"merge_into\":null,\"reason_code\":\"other\"}]}"
  match @plan.editorial_plan_from_json(bad_schema) {
    Err(reason) => assert_true(reason == "bad-schema")
    Ok(_) => assert_true(false, msg="bad schema must fail")
  }
  let forged = "{\"schema\":\"moonwiki-editorial-plan-file@1\"," +
    "\"structure_key\":\"fnv1a32:00000000\",\"proposal_hash\":\"fnv1a32:00000000\"," +
    "\"model\":\"m\",\"prompt_version\":\"editorial-plan@1\",\"suggested_page_count\":null," +
    "\"rejected\":{\"unknown_unit\":0,\"duplicate\":0,\"invalid_action\":0,\"invalid_merge\":0}," +
    "\"decisions\":[{\"unit_id\":\"pkg:../escape\",\"action\":\"include\",\"merge_into\":null,\"reason_code\":\"other\"}]}"
  match @plan.editorial_plan_from_json(forged) {
    Err(_) => assert_true(true, msg="unsafe unit id rejected")
    Ok(_) => assert_true(false, msg="unsafe unit id must fail")
  }
}
