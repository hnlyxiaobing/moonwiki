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
  assert_true(prompt.contains("at least 60% of all citation references"))
}

///|
test "target_code_source_count scales with pool top_k and caps by available code paths" {
  assert_eq(target_code_source_count(30, 24), 16)
  assert_eq(target_code_source_count(30, 32), 21)
  assert_eq(target_code_source_count(30, 12), 8)
  assert_eq(target_code_source_count(30, 6), 5)
  assert_eq(target_code_source_count(30, 4), 5)
  assert_eq(target_code_source_count(4, 24), 4)
  assert_eq(target_code_source_count(0, 24), 0)
  assert_eq(target_code_source_count(10, 0), 0)
}

///|
test "pool code-mix target lifts source paths and item majority from doc-heavy initial selection" {
  // Mimic production skew: 20 high-score non-code items (README/AGENTS/docs)
  // outscore 30 distinct source-code files so plain top_k selects only 4 code
  // files out of 24 items (well under the 60% citation-share requirement).
  let candidates : Array[@context.EvidenceItem] = []
  for i in 0..<20 {
    let path = if i == 0 {
      "README.md"
    } else if i == 1 {
      "AGENTS.md"
    } else if i == 2 {
      "package.json"
    } else {
      "docs/d" + i.to_string() + ".md"
    }
    candidates.push(
      wb_mix_item(path, 5.0 - i.to_double() * 0.01, "x".repeat(600)),
    )
  }
  for i in 0..<30 {
    candidates.push(
      wb_mix_item(
        "src/pkg/file_" + i.to_string() + ".mjs",
        0.3 - i.to_double() * 0.001,
        "y".repeat(600),
      ),
    )
  }
  let initial = candidates[0:24].to_owned()
  assert_eq(count_source_code_paths_in(initial), 4)
  let target = target_code_source_count(30, 24)
  let out = ensure_source_code_diversity(initial, candidates, target, 24, 14400)
  assert_true(out.length() <= 24)
  assert_true(evidence_text_total(out) <= 14400)
  assert_true(count_source_code_paths_in(out) >= target)
  let mut code_items = 0
  for item in out {
    match item.path() {
      Some(p) =>
        if is_source_code_path(p.to_string()) {
          code_items = code_items + 1
        }
      None => ()
    }
  }
  assert_true(code_items * 10 >= out.length() * 6)
  // Deterministic: running again on the same input yields the same selection.
  let out2 = ensure_source_code_diversity(
    initial, candidates, target, 24, 14400,
  )
  assert_eq(out.length(), out2.length())
  for i in 0..<out.length() {
    assert_eq(out[i].evidence_id(), out2[i].evidence_id())
  }
}
