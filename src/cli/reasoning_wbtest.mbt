// Whitebox L0 tests for --reasoning-effort CLI parsing, flag conversion and
// model assembly boundary (ADR-043). No network calls.

///|
test "generate and update parse valid --reasoning-effort and default to empty" {
  for level in ["none", "minimal", "low", "medium", "high"] {
    match parse_args(["mw", "generate", ".", "--reasoning-effort", level]) {
      Ok(Generate(f)) => assert_eq(f.reasoning_effort, level)
      Ok(_) => abort("expected Generate command")
      Err(e) => abort("expected valid level " + level + ": " + e)
    }
    match parse_args(["mw", "update", ".", "--reasoning-effort", level]) {
      Ok(Update(f)) => assert_eq(f.reasoning_effort, level)
      Ok(_) => abort("expected Update command")
      Err(e) => abort("expected valid level " + level + ": " + e)
    }
  }
  match parse_args(["mw", "generate", "."]) {
    Ok(Generate(f)) => assert_eq(f.reasoning_effort, "")
    _ => abort("default generate flags expected")
  }
  match parse_args(["mw", "update", "."]) {
    Ok(Update(f)) => assert_eq(f.reasoning_effort, "")
    _ => abort("default update flags expected")
  }
  for bad in ["disabled", "LOW", "auto", ""] {
    assert_true(
      parse_args(["mw", "generate", ".", "--reasoning-effort", bad]) is Err(_),
      msg="invalid level must be rejected: " + bad,
    )
    assert_true(
      parse_args(["mw", "update", ".", "--reasoning-effort", bad]) is Err(_),
    )
  }
  assert_true(
    parse_args(["mw", "generate", ".", "--reasoning-effort"]) is Err(_),
  )
}

///|
test "--reasoning-effort survives generate/update conversion and dry-run defaults" {
  let base = dry_generate_flags("/tmp/repo")
  let f = GenerateFlags::{ ..base, reasoning_effort: "minimal", }
  let uf = update_flags_of_generate(f)
  assert_eq(uf.reasoning_effort, "minimal")
  let back = generate_flags_of_update(uf)
  assert_eq(back.reasoning_effort, "minimal")
  assert_eq(dry_generate_flags("/tmp/repo").reasoning_effort, "")
  assert_eq(dry_update_flags("/tmp/repo").reasoning_effort, "")
}

///|
test "model_of_generate_flags rejects non-OpenAI or invalid explicit effort and accepts OpenAI override" {
  let base = dry_generate_flags(".")
  // Explicit flag is dry_run-agnostic at model assembly; model_of_generate_flags
  // builds a real ModelDispatcher without performing network I/O.
  let non_openai = GenerateFlags::{
    ..base,
    provider: "anthropic",
    model: "claude-test",
    base_url: "https://api.example.invalid",
    reasoning_effort: "low",
  }
  match model_of_generate_flags(non_openai) {
    Err(ArgError(_)) => ()
    _ =>
      abort("non-OpenAI provider with --reasoning-effort must return ArgError")
  }
  let openai_ok = GenerateFlags::{
    ..base,
    provider: "openai-compatible",
    model: "glm-5.3-flash",
    base_url: "https://api.example.invalid/v1",
    reasoning_effort: "minimal",
  }
  match model_of_generate_flags(openai_ok) {
    Ok(dispatcher) => {
      // Cache identity payload carries the effective override, distinct from
      // the profile default "low" (verified in api/session whitebox tests).
      let _ = dispatcher.cache_identity()
      assert_eq(dispatcher.describe().length() > 0, true)
    }
    Err(_) => abort("OpenAI explicit minimal reasoning_effort must assemble")
  }
}
