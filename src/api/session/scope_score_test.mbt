// Blackbox L0 test that scope.json.scores carries six-factor planner scores
// instead of the historical page-kind proxy (ADR-052, product-spec §5.6).

///|
fn ss_legacy_proxy(kind : @plan.PageKind) -> Int32 {
  match kind {
    @plan.PageKind::Architecture => 10_000
    @plan.PageKind::Entry => 8_000
    @plan.PageKind::CorePackage => 6_000
    @plan.PageKind::DependencyPackage => 4_000
    @plan.PageKind::ReferencedPackage => 2_000
  }
}

///|
test "scope.json scores serialize planner six-factor scores deterministically (ADR-052)" {
  let (session, _) = fake_session()
  let opts = base_opts("run-scope-six-factor")
  let report = must(session.generate(opts, rc()), "generate")
  let artifacts = match @session.coverage_artifacts(opts, report) {
    Ok(a) => a
    Err(e) => abort("coverage artifacts: " + e.message())
  }
  let scope_json = @session.coverage_artifacts_scope_json(artifacts)

  let pairs : Array[(String, Int32)] = []
  let proxy_pairs : Array[(String, Int32)] = []
  for page in report.plan.pages() {
    if page.is_split_child() || page.is_other_modules_index() {
      continue
    }
    assert_true(page.scope_score_bps() >= 0 && page.scope_score_bps() <= 10000)
    let root = page.package_root().to_string()
    let path = if root.length() == 0 { "." } else { root }
    pairs.push((path, page.scope_score_bps()))
    proxy_pairs.push((path, ss_legacy_proxy(page.page_kind())))
  }
  pairs.sort_by(fn(a : (String, Int32), b : (String, Int32)) -> Int32 {
    a.0.lexical_compare(b.0)
  })
  proxy_pairs.sort_by(fn(a : (String, Int32), b : (String, Int32)) -> Int32 {
    a.0.lexical_compare(b.0)
  })

  let buf = StringBuilder()
  buf.write_string("\"scores\":[")
  for i in 0..<pairs.length() {
    if i > 0 {
      buf.write_string(",")
    }
    buf.write_string("{\"package\":\"")
    buf.write_string(pairs[i].0)
    buf.write_string("\",\"score_basis_points\":")
    buf.write_string(pairs[i].1.to_string())
    buf.write_string("}")
  }
  buf.write_string("]")

  let pbuf = StringBuilder()
  pbuf.write_string("\"scores\":[")
  for i in 0..<proxy_pairs.length() {
    if i > 0 {
      pbuf.write_string(",")
    }
    pbuf.write_string("{\"package\":\"")
    pbuf.write_string(proxy_pairs[i].0)
    pbuf.write_string("\",\"score_basis_points\":")
    pbuf.write_string(proxy_pairs[i].1.to_string())
    pbuf.write_string("}")
  }
  pbuf.write_string("]")

  assert_true(
    scope_json.contains(buf.to_string()),
    msg="scope.json must embed exact six-factor scores: " + scope_json,
  )
  assert_true(
    buf.to_string() != pbuf.to_string(),
    msg="fixture must distinguish six-factor scores from legacy proxy",
  )
  session.close()
}
