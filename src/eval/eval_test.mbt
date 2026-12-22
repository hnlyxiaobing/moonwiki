// L0 test suite for the eval package.
//
// Blackbox: symbols of the package under test are referenced as @eval.* ,
// mirroring src/api/session/session_test.mbt (@session.*). Unqualified
// self-package references would trigger warning [0025] under `moon check -d`.
// All assertions are grounded in the offline fixture (no real model / network
// / clock): fakes are wired in by the fixture builders, and the tests prove
// that nothing is fabricated on either the recording or the replay side.

///|
/// Unwrap an eval Result, aborting only on fixture-unreachable failure.
fn[T] must_ok(r : Result[T, @eval.EvalError], ctx : String) -> T {
  match r {
    Ok(v) => v
    Err(e) => abort(ctx + ": " + e.kind() + ": " + e.message())
  }
}

///|
test "hash is deterministic and discriminating" {
  let h1 = @eval.hash_string("hello world")
  let h2 = @eval.hash_string("hello world")
  let h3 = @eval.hash_string("hello worle")
  assert_true(h1 == h2, msg="same input -> same digest")
  assert_true(h1 != h3, msg="different input -> different digest")
  assert_true(h1.length() == 8, msg="digest is 8 lowercase hex chars")
}

///|
test "builtin fixture runs offline: record + replay pass" {
  let r = must_ok(@eval.assess(), "assess")
  assert_true(r.passed, msg="assess passed")
  assert_true(r.deterministic, msg="record and replay page output hashes equal")
  assert_true(r.runs == 2, msg="two runs (record + replay)")
  assert_true(r.page_count >= 1, msg="at least one page generated")
  assert_true(r.model_requests >= 1, msg="at least one model request recorded")
  assert_true(r.event_count >= 1, msg="at least one progress event")
  assert_true(r.output_hash.length() == 8, msg="output hash is 8 hex chars")
  assert_true(
    r.tokens_total >= r.tokens_input,
    msg="token totals are consistent",
  )
  assert_true(r.committed_tokens >= 0, msg="committed tokens is non-negative")
  assert_true(
    r.failures.length() == 0,
    msg="no failures reported on the happy path",
  )
}

///|
test "determinism: repeated assess yields identical output hash" {
  let a = must_ok(@eval.assess(), "assess a")
  let b = must_ok(@eval.assess(), "assess b")
  assert_true(
    a.output_hash == b.output_hash,
    msg="hash stable across assess calls",
  )
  assert_true(
    a.page_count == b.page_count,
    msg="page count stable across assess calls",
  )
  assert_true(
    a.model_requests == b.model_requests,
    msg="request count stable across assess calls",
  )
}

///|
test "recording strictness: an exhausted script fails (nothing fabricated)" {
  let opts = must_ok(@eval.make_options("eval-empty"), "opts")
  let empty : Array[@spi.ModelResponse] = []
  match @eval.run_recording(empty, opts) {
    Ok(_) => assert_true(false, msg="expected failure on an empty script")
    Err(e) => {
      assert_true(
        e.kind() == "record_failed",
        msg="kind is record_failed: got " + e.kind(),
      )
      assert_true(
        e.message().contains("generate"),
        msg="message names generate: " + e.message(),
      )
    }
  }
}

///|
test "replay strictness: an empty recording cannot replay (no fabricated success)" {
  // A replay provider with zero exchanges cannot satisfy the pipeline's first
  // model request: it must surface ReplayMiss as a replay_failed error rather
  // than fabricate a response. This is the L0 proof that replay never invents
  // output. (Under the frozen ModelRequest::fingerprint contract each request
  // fingerprint embeds the system + user prompt, so the two pipeline page
  // requests carry distinct fingerprints; an empty recording satisfies none
  // of them and the first miss already surfaces replay_failed.)
  match @eval.assess_replay([]) {
    Ok(_) =>
      assert_true(false, msg="expected replay failure with an empty recording")
    Err(e) =>
      assert_true(
        e.kind() == "replay_failed",
        msg="kind is replay_failed: got " + e.kind(),
      )
  }
}

///|
test "replay from the full recording reproduces the run" {
  let exchanges = must_ok(@eval.make_exchanges(), "make_exchanges")
  assert_true(
    exchanges.length() >= 1,
    msg="recording produced at least one exchange",
  )
  let r = must_ok(@eval.assess_replay(exchanges), "assess_replay")
  assert_true(r.passed, msg="replay from the full recording passes")
  assert_true(r.page_count >= 1, msg="replay produces pages")
}

///|
test "report to_json is flat and machine-parseable" {
  let r = must_ok(@eval.assess(), "assess")
  let j = r.to_json()
  assert_true(j.has_prefix("{"), msg="json starts with {")
  assert_true(j.has_suffix("}"), msg="json ends with }")
  assert_true(j.contains("\"passed\":true"), msg="has passed field")
  assert_true(
    j.contains("\"deterministic\":true"),
    msg="has deterministic field",
  )
  assert_true(j.contains("\"page_count\":"), msg="has page_count field")
  assert_true(j.contains("\"failures\":[]"), msg="has failures array")
}

///|
/// ADR-010 migration: the builtin fixture must exercise the real PageJson
/// publish gates, not merely produce deterministic placeholder pages. Every
/// planned default-fixture page must be accepted with its PageJson IR sidecar,
/// references + page-contract gates executed, and line-anchored citations
/// rendered from the evidence ids that page's request actually offered.
/// (`assess` alone would still see a half-withheld run as deterministic, so
/// this test pins the migration's gate success.)
test "builtin PageJson fixture publishes every planned page with audited citations" {
  let opts = must_ok(@eval.make_options("eval-gates"), "opts")
  let out = must_ok(@eval.run_recording(@eval.builtin_script(), opts), "run")
  let report = out.report
  assert_true(report.pages.length() >= 1, msg="planned pages produced")
  assert_true(
    report.accepted_count() == report.pages.length(),
    msg="every planned page passes the PageJson gates: " +
      report.warnings.join(" | "),
  )
  assert_true(report.failed_count() == 0, msg="no withheld or failed pages")
  assert_true(!report.partial, msg="a clean fixture run is not partial")
  for page in report.pages {
    assert_true(page.success, msg="page " + page.page_id + " succeeded")
    assert_true(
      page.validation_ok,
      msg="page " + page.page_id + " passed validation",
    )
    assert_true(
      page.references_checked && page.contract_checked,
      msg="page " + page.page_id + " ran references + contract gates",
    )
    match page.ir_json {
      Some(_) => ()
      None => abort("page " + page.page_id + " keeps its PageJson IR sidecar")
    }
    let expected = if page.package_root == "src" {
      "src/a.mbt#L1-L3"
    } else if page.package_root == "docs" {
      "docs/b.md#L1-L1"
    } else {
      ""
    }
    assert_true(
      expected.length() > 0,
      msg="unexpected planned page: " + page.package_root,
    )
    assert_true(
      page.markdown.contains(expected),
      msg="rendered citations carry path#Lx-Ly for " +
        page.page_id +
        ": " +
        page.markdown,
    )
  }
  for warning in report.warnings {
    assert_true(
      !warning.contains("output withheld"),
      msg="no page output is withheld: " + warning,
    )
  }
}

///|
test "generator-ab offline mode reports A/B/C arms, cache reuse and slot ablation" {
  let json = must_ok(@eval.run_generator_ab(), "generator-ab")
  let _ = @json.parse(json) catch {
    _ => abort("generator-ab output must be valid JSON")
  }
  assert_true(
    json.contains("\"mode\":\"generator-ab\""),
    msg="mode tag present",
  )
  assert_true(
    json.contains("\"offline\":true") &&
    json.contains("\"usage_basis\":\"synthetic_chars_div_4_v1\""),
    msg="offline fake usage basis labelled",
  )
  assert_true(
    json.contains("\"a_llm\":{\"pages_accepted\":2") &&
    json.contains("\"b_hybrid\":{\"pages_accepted\":2") &&
    json.contains("\"c_deterministic\":{\"pages_accepted\":2"),
    msg="all three arms accept both fixture pages",
  )
  assert_true(
    json.contains("\"second_run_provider_calls\":0") &&
    json.contains("\"second_run_model_cache_hits\":2") &&
    json.contains("\"second_run_det_cache_hits\":2") &&
    json.contains("\"second_run_pages_identical\":true"),
    msg="cached hybrid second run reuses model and deterministic caches",
  )
  assert_true(
    json.contains("\"slot_id\":\"module.responsibilities\"") &&
    json.contains("\"slot_id\":\"architecture.key_flows\""),
    msg="slot ablation covers requested slots",
  )
  assert_true(
    json.contains("\"slot_fallback_recorded\":true") &&
    json.contains("\"unverified_metrics\""),
    msg="ablation records fallback and unverified semantic metrics",
  )
}
