// Whitebox L0 tests for ADR-045 / T3 source-code evidence pool balance and
// page contract prompt source-citation guidance. Pure, offline, deterministic.

///|
fn wb_mix_item(
  path : String,
  score : Double,
  text : String,
) -> @context.EvidenceItem {
  let rp = match @model.RepoPath::parse(path) {
    Ok(value) => value
    Err(e) => abort("path fixture: " + e.message())
  }
  let id = path + "#L1-L5"
  match
    @context.EvidenceItem::make(
      id,
      @context.EvidenceKind::Chunk,
      Some(rp),
      score,
      text,
      [],
    ) {
    Ok(item) => item
    Err(_) => abort("evidence item fixture rejected")
  }
}

///|
test "ensure_source_code_diversity displaces low-value doc padding within item and char budgets" {
  let doc_a = wb_mix_item("docs/a.md", 4.0, "0123456789")
  let doc_b = wb_mix_item("docs/b.md", 3.0, "0123456789")
  let agents = wb_mix_item("AGENTS.md", 2.0, "0123456789")
  let readme = wb_mix_item("README.md", 5.0, "0123456789")
  let c1 = wb_mix_item("src/a.mbt", 0.5, "0123456789")
  let c2 = wb_mix_item("src/b.mbt", 0.4, "0123456789")
  let c3 = wb_mix_item("pkg/c.go", 0.3, "0123456789")
  let c4 = wb_mix_item("web/d.ts", 0.2, "0123456789")
  let selected = [readme, doc_a, doc_b, agents]
  let selected_copy = selected.copy()
  let candidates = [doc_a, doc_b, agents, readme, c1, c2, c3, c4]
  let out = ensure_source_code_diversity(selected, candidates, 3, 4, 40)
  assert_eq(out.length(), 4)
  assert_eq(evidence_text_total(out), 40)
  assert_eq(count_source_code_paths_in(out), 3)
  assert_eq(count_path_in(out, "src/a.mbt"), 1)
  assert_eq(count_path_in(out, "src/b.mbt"), 1)
  assert_eq(count_path_in(out, "pkg/c.go"), 1)
  assert_eq(count_path_in(out, "README.md"), 1)
  assert_eq(count_path_in(out, "AGENTS.md"), 0)
  // Input arrays are never mutated.
  assert_eq(selected.length(), 4)
  assert_eq(selected_copy.length(), 4)
}

///|
test "ensure_source_code_diversity never exceeds char budget or evicts existing code" {
  let k1 = wb_mix_item("src/a.mbt", 1.0, "0123456789")
  let k2 = wb_mix_item("src/b.mbt", 0.9, "0123456789")
  let big = wb_mix_item("src/huge.mbt", 5.0, "x".repeat(200))
  let selected = [k1, k2]
  let out = ensure_source_code_diversity(selected, [k1, k2, big], 5, 10, 25)
  assert_eq(out.length(), 2)
  assert_true(evidence_text_total(out) <= 25)
  assert_eq(count_path_in(out, "src/a.mbt"), 1)
  assert_eq(count_path_in(out, "src/b.mbt"), 1)
  // target <= 0 is a no-op returning an independent copy.
  let noop = ensure_source_code_diversity(selected, [big], 0, 10, 25)
  assert_eq(noop.length(), 2)
  noop.clear()
  assert_eq(selected.length(), 2)
}

///|
test "page_contract_prompt keeps leak ban and adds 60 percent source-code share guidance" {
  let root = match @graph.PackagePath::parse("src/app") {
    Ok(value) => value
    Err(e) => abort("package root fixture: " + e.message())
  }
  let plan = @plan.PagePlan::make(
    root,
    @plan.PageKind::CorePackage,
    1,
    1000L,
    0L,
    true,
    "test fixture",
    None,
  )
  let prompt = page_contract_prompt(plan, 6, "zh-CN", None)
  assert_true(prompt.contains("Page structure contract"))
  assert_true(prompt.contains("Never write a bare evidence id"))
  assert_true(prompt.contains("preferring source-code files"))
  assert_true(prompt.contains("at least 60% of the distinct evidence_ids"))
  assert_true(prompt.contains("source-code files, not README"))

  let small = page_contract_prompt(plan, 3, "zh-CN", None)
  assert_true(small.contains("offers only 3 distinct source file(s)"))
  assert_true(small.contains("at least 60% of the distinct evidence_ids"))
}
