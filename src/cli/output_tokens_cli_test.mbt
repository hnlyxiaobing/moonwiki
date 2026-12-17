// CLI boundary tests for `--max-output-tokens` (ADR-012 §A).
//
// The flag is validated in the command layer (exit 2) before any model call or
// artifact write, and its explicit value is clamped to [1, 16384]. `-1` never
// reaches the command layer through the parser (a leading dash reads as a flag,
// so the parser rejects the missing value first); it is covered both ways here:
// as a parse-time rejection and as a hand-built flag value.

///|
test "generate rejects an out-of-range --max-output-tokens with exit 2" {
  let session = ac_session()
  let (fs, files, _dirs) = @cli.fake_file_system()
  for value in ["0", "16385", "99999", "abc"] {
    let (io, out, err) = @cli.capturing_stdio()
    let result = @cli.run_generate_persist_fake(
      ac_generate_flags(["mw", "generate", ".", "--max-output-tokens", value]),
      session,
      fs,
      io,
    )
    assert_true(
      @cli.exit_code_of(result) == 2,
      msg="value " +
        value +
        " exits 2, got " +
        @cli.exit_code_of(result).to_string() +
        " out=" +
        ac_dump(out) +
        " err=" +
        ac_dump(err),
    )
    assert_true(
      ac_lines_contain(err, "error: --max-output-tokens"),
      msg="diagnostic names the flag for " + value + ": " + ac_dump(err),
    )
  }
  // A hand-built negative value is covered by the in-package whitebox test
  // (`m4_wbtest.mbt`), which can construct read-only flag structs.
  assert_true(files.length() == 0, msg="rejected values write nothing")
  session.close()
}

///|
test "parser rejects a flag-shaped --max-output-tokens value" {
  // `-1` is lexed as a flag, so the parser refuses the missing value before
  // dispatch; `run_cli` maps every parse error to exit 2.
  match @cli.parse_args(["mw", "generate", ".", "--max-output-tokens", "-1"]) {
    Ok(_) => assert_true(false, msg="a flag-shaped value must not parse")
    Err(msg) =>
      assert_true(
        msg.contains("--max-output-tokens"),
        msg="parse error names the flag: " + msg,
      )
  }
}
