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
  assert_true(files.length() == 0, msg="rejected values write nothing")
  session.close()
}

///|
test "parser rejects a flag-shaped --max-output-tokens value" {
  match @cli.parse_args(["mw", "generate", ".", "--max-output-tokens", "-1"]) {
    Ok(_) => assert_true(false, msg="a flag-shaped value must not parse")
    Err(msg) =>
      assert_true(
        msg.contains("--max-output-tokens"),
        msg="parse error names the flag: " + msg,
      )
  }
}
