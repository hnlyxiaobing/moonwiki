// Deterministic micro-benchmarks for the rendered-citation audit (ADR-017).
//
// `validate_rendered_citations` runs for every published page and again in
// `mw validate`. These cases measure the audit on a large rendered page (200
// evidence-bearing blocks across claim/table/code/list types) against large
// evidence pools (1000 and 2000 items) so regressions in block location, token
// scanning or leak scanning are visible. Inputs are deterministic; every number
// is machine dependent, so compare interleaved runs on the same machine and
// build mode.
//
// Run with:
//   moon bench -p benchmarks --release

///|
fn audit_bench_path(p : String) -> @model.RepoPath {
  match @model.RepoPath::parse(p) {
    Ok(x) => x
    Err(_) => abort("invalid bench fixture path")
  }
}

///|
fn audit_bench_resolver() -> @document.LinkResolver {
  match @document.LinkResolver::make(@document.SourceLinkMode::Relative) {
    Ok(r) => r
    Err(e) => abort("invalid bench resolver: " + e.message())
  }
}

///|
/// Deterministic evidence pool of `size` source items (`ev_i`,
/// `src/perf/file_i.mbt`).
fn audit_bench_pool(size : Int32) -> Array[@model.Evidence] {
  let out : Array[@model.Evidence] = []
  let mut i = 0
  while i < size {
    let idx = i.to_string()
    let id = "ev_" + idx
    let ev = match
      @model.Evidence::make(
        id,
        audit_bench_path("src/perf/file_" + idx + ".mbt"),
        i % 100 + 1,
        i % 100 + 2,
        "hash-" + id,
        "ex-" + id,
      ) {
      Ok(v) => v
      Err(e) => abort("invalid bench evidence: " + e.message())
    }
    out.push(ev)
    i = i + 1
  }
  out
}

///|
/// Build one deterministic PageIr + its rendered body for the audit benchmark.
/// `blocks` evidence-bearing blocks (claim/table/code/list mix, each citing one
/// or two distinct pool ids) are rendered with resolver-derived citations.
fn audit_bench_input(
  blocks : Int32,
  pool_size : Int32,
) -> (@document.PageIr, String, Array[@model.Evidence], @document.LinkResolver) {
  let pool = audit_bench_pool(pool_size)
  let j = StringBuilder()
  j.write_string(
    "{\"schema_version\":1,\"page_id\":\"modules/perf\",\"confidence\":\"high\",\"blocks\":[",
  )
  j.write_string("{\"type\":\"heading\",\"level\":1,\"text\":\"Perf\"}")
  j.write_string(",{\"type\":\"heading\",\"level\":2,\"text\":\"Section\"}")
  let mut i = 0
  while i < blocks {
    let a = i * 2 % pool_size
    let b = (i * 2 + 1) % pool_size
    let id_a = "ev_" + a.to_string()
    let id_b = "ev_" + b.to_string()
    if i % 10 == 0 {
      j.write_string(
        ",{\"type\":\"table\",\"headers\":[\"col\",\"value\"],\"rows\":[[\"row ",
      )
      j.write_string(i.to_string())
      j.write_string(
        "\",\"cell\"]],\"evidence_ids\":[\"" + id_a + "\",\"" + id_b + "\"]}",
      )
    } else if i % 10 == 1 {
      j.write_string(
        ",{\"type\":\"code\",\"language\":\"moonbit\",\"text\":\"fn f",
      )
      j.write_string(i.to_string())
      j.write_string("() -> Int { ")
      j.write_string(i.to_string())
      j.write_string(" }\",\"evidence_ids\":[\"" + id_a + "\"]}")
    } else if i % 10 == 2 {
      j.write_string(",{\"type\":\"list\",\"ordered\":false,\"items\":[\"item ")
      j.write_string(i.to_string())
      j.write_string("\"],\"evidence_ids\":[\"" + id_b + "\"]}")
    } else {
      j.write_string(",{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"Fact ")
      j.write_string(i.to_string())
      j.write_string(
        " grounded in the snapshot.\",\"evidence_ids\":[\"" +
        id_a +
        "\",\"" +
        id_b +
        "\"]}",
      )
    }
    i = i + 1
  }
  j.write_string("]}")
  let page = match @document.PageIr::parse_json(j.to_string()) {
    Ok(v) => v
    Err(e) => abort("invalid bench page: " + e.message())
  }
  let resolver = audit_bench_resolver()
  let markdown = match page.render_body_with_citations(resolver, pool) {
    Ok(v) => v
    Err(e) => abort("bench render failed: " + e.message())
  }
  (page, markdown, pool, resolver)
}

///|
test "bench: validate_rendered_citations (200 blocks, 1000 evidence pool)" (
  b : @bench.T,
) {
  let (page, markdown, pool, resolver) = audit_bench_input(200, 1000)
  b.bench(() => {
    let report = @document.validate_rendered_citations(
      page, markdown, pool, resolver,
    )
    b.keep(report.errors().length())
  })
}

///|
test "bench: validate_rendered_citations (200 blocks, 2000 evidence pool)" (
  b : @bench.T,
) {
  let (page, markdown, pool, resolver) = audit_bench_input(200, 2000)
  b.bench(() => {
    let report = @document.validate_rendered_citations(
      page, markdown, pool, resolver,
    )
    b.keep(report.errors().length())
  })
}
