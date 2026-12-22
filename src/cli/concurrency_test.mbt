// Offline L0 tests for the opt-in ADR-029 `--concurrency` CLI surface.

///|
fn cli_generate_flags(args : Array[String]) -> @cli.GenerateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(flags)) => flags
    Ok(_) => abort("expected generate command")
    Err(e) => abort("parse failed: " + e)
  }
}

///|
fn cli_update_flags(args : Array[String]) -> @cli.UpdateFlags {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(flags)) => flags
    Ok(_) => abort("expected update command")
    Err(e) => abort("parse failed: " + e)
  }
}

///|
fn cli_maybe_generate_flags(args : Array[String]) -> @cli.GenerateFlags? {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Generate(flags)) => Some(flags)
    _ => None
  }
}

///|
fn cli_maybe_update_flags(args : Array[String]) -> @cli.UpdateFlags? {
  match @cli.parse_args(args) {
    Ok(@cli.Command::Update(flags)) => Some(flags)
    _ => None
  }
}

///|
fn expect_concurrency(
  result : Result[Int32, String],
  expected : Int32,
  ctx : String,
) -> Unit {
  match result {
    Ok(value) =>
      if value != expected {
        abort(
          ctx +
          ": expected " +
          expected.to_string() +
          ", got " +
          value.to_string(),
        )
      }
    Err(e) => abort(ctx + ": unexpected error " + e)
  }
}

///|
fn expect_concurrency_error(
  result : Result[Int32, String],
  ctx : String,
) -> Unit {
  match result {
    Ok(value) => abort(ctx + ": expected error, got " + value.to_string())
    Err(_) => ()
  }
}

///|
test "ADR-029 --concurrency defaults to 1, clamps above 4, rejects invalid" {
  let default_gen = cli_generate_flags(["mw", "generate", "/tmp/repo"])
  expect_concurrency(
    @cli.build_generate_options_concurrency_fake(default_gen),
    1,
    "generate default concurrency",
  )
  let default_upd = cli_update_flags(["mw", "update", "/tmp/repo"])
  expect_concurrency(
    @cli.build_update_options_concurrency_fake(default_upd),
    1,
    "update default concurrency",
  )
  for pair in [("2", 2), ("4", 4), ("5", 4), ("16", 4)] {
    let raw = pair.0
    let expected = pair.1
    let gen = cli_generate_flags([
      "mw", "generate", "/tmp/repo", "--concurrency", raw,
    ])
    expect_concurrency(
      @cli.build_generate_options_concurrency_fake(gen),
      expected,
      "generate --concurrency " + raw,
    )
    let upd = cli_update_flags([
      "mw", "update", "/tmp/repo", "--concurrency", raw,
    ])
    expect_concurrency(
      @cli.build_update_options_concurrency_fake(upd),
      expected,
      "update --concurrency " + raw,
    )
  }
  for bad in ["0", "abc", "1.5", "-2"] {
    match
      cli_maybe_generate_flags([
        "mw", "generate", "/tmp/repo", "--concurrency", bad,
      ]) {
      Some(gen) =>
        expect_concurrency_error(
          @cli.build_generate_options_concurrency_fake(gen),
          "generate --concurrency " + bad,
        )
      None => ()
    }
    match
      cli_maybe_update_flags(["mw", "update", "/tmp/repo", "--concurrency", bad]) {
      Some(upd) =>
        expect_concurrency_error(
          @cli.build_update_options_concurrency_fake(upd),
          "update --concurrency " + bad,
        )
      None => ()
    }
  }
  match @cli.parse_args(["mw", "generate", "/tmp/repo", "--concurrency"]) {
    Err(_) => ()
    Ok(_) => abort("missing --concurrency value must be an argument error")
  }
}
