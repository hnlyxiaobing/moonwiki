// Blackbox L0 tests for the injected command runner and credential redaction.

///|
test "GitCommand::make accepts a plain git command" {
  match @git.GitCommand::make("git", ["rev-parse", "HEAD"], ".") {
    Ok(cmd) => {
      assert_true(cmd.program() == "git", msg="program")
      assert_true(cmd.args().length() == 2, msg="two args")
      assert_true(cmd.args()[0] == "rev-parse", msg="first arg")
      assert_true(cmd.cwd() == ".", msg="cwd")
    }
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "GitCommand::make rejects an empty program" {
  match @git.GitCommand::make("", [], "") {
    Ok(_) => assert_true(false, msg="empty program must be rejected")
    Err(e) =>
      assert_true(e.message().contains("program is empty"), msg=e.message())
  }
}

///|
test "GitCommand::make rejects a NUL in an argument" {
  match @git.GitCommand::make("git", ["a\u{0}b"], "") {
    Ok(_) => assert_true(false, msg="NUL argument must be rejected")
    Err(e) =>
      assert_true(e.message().contains("control character"), msg=e.message())
  }
}

///|
test "GitCommand::make rejects a control character in cwd" {
  match @git.GitCommand::make("git", [], "dir\nectory") {
    Ok(_) => assert_true(false, msg="control cwd must be rejected")
    Err(e) =>
      assert_true(e.message().contains("control character"), msg=e.message())
  }
}

///|
test "GitCommandOutput round-trips text and reports truncation" {
  let out = @git.GitCommandOutput::from_text(3, "hello", "boom")
  assert_true(out.exit_code() == 3, msg="exit code")
  assert_true(!out.stdout_truncated(), msg="not truncated by default")
  match out.stdout_text() {
    Ok(t) => assert_true(t == "hello", msg="stdout text")
    Err(e) => assert_true(false, msg=e.message())
  }
  match out.stderr_text() {
    Ok(t) => assert_true(t == "boom", msg="stderr text")
    Err(e) => assert_true(false, msg=e.message())
  }
}

///|
test "GitCommandOutput reports invalid UTF-8 as a provider error" {
  let bad = Bytes::from_array([b'\xFF', b'\xFE'])
  let out = @git.GitCommandOutput::make(0, bad, Bytes::from_array([]), false)
  match out.stdout_text() {
    Ok(_) => assert_true(false, msg="invalid UTF-8 must be rejected")
    Err(e) => assert_true(e.message().contains("UTF-8"), msg=e.message())
  }
}

///|
test "injected runner records commands and returns scripted output" {
  let (runner, calls) = scripted([step("rev-parse HEAD", "abc123\n")])
  let cmd = match @git.GitCommand::make("git", ["rev-parse", "HEAD"], ".") {
    Ok(c) => c
    Err(e) => abort("command fixture: " + e.message())
  }
  match runner.run(cmd) {
    Ok(out) =>
      match out.stdout_text() {
        Ok(t) => assert_true(t == "abc123\n", msg="scripted stdout")
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
  assert_true(calls.length() == 1, msg="one recorded call")
  assert_true(calls[0].contains("git rev-parse HEAD"), msg=calls[0])
}

///|
test "injected runner fails when the script is exhausted" {
  let (runner, _) = scripted([])
  let cmd = match @git.GitCommand::make("git", ["status"], ".") {
    Ok(c) => c
    Err(e) => abort("command fixture: " + e.message())
  }
  match runner.run(cmd) {
    Ok(_) => assert_true(false, msg="exhausted script must fail")
    Err(e) =>
      assert_true(e.message().contains("unexpected command"), msg=e.message())
  }
}

///|
test "redact_userinfo hides the userinfo part of a URL" {
  let text = "fatal: could not read https://user:secret@example.com/repo.git"
  let redacted = @git.redact_userinfo(text)
  assert_true(!redacted.contains("secret"), msg=redacted)
  assert_true(!redacted.contains("user:"), msg=redacted)
  assert_true(
    redacted.contains("https://***@example.com/repo.git"),
    msg=redacted,
  )
}

///|
test "redact_userinfo keeps URLs without userinfo unchanged" {
  let text = "see https://example.com/repo.git and http://host:8080/x"
  assert_true(@git.redact_userinfo(text) == text, msg="unchanged")
}

///|
test "redact_userinfo leaves SCP-style references alone" {
  let text = "remote: git@github.com:org/repo.git"
  assert_true(@git.redact_userinfo(text) == text, msg="scp style is a username")
}

///|
test "redact_userinfo handles several URLs in one message" {
  let text = "a https://u1:p1@h1/x b https://u2:p2@h2/y"
  let redacted = @git.redact_userinfo(text)
  assert_true(!redacted.contains("p1"), msg=redacted)
  assert_true(!redacted.contains("p2"), msg=redacted)
  assert_true(redacted.contains("https://***@h1/x"), msg=redacted)
  assert_true(redacted.contains("https://***@h2/y"), msg=redacted)
}

///|
test "GitCommandOutput exposes raw bytes and the truncation flag" {
  let out = @git.GitCommandOutput::make(
    1,
    @encoding/utf8.encode("out"),
    @encoding/utf8.encode("err"),
    true,
  )
  assert_true(out.stdout().length() == 3, msg="stdout byte length")
  assert_true(out.stderr().length() == 3, msg="stderr byte length")
  assert_true(out.stdout_truncated(), msg="truncation flag")
}

///|
test "system adapter can be constructed without running git" {
  let access = @git.GitCliAccess::system()
  assert_true(access.prepared_count() == 0, msg="no snapshots yet")
}

///|
test "system runner reports a missing program without panicking" {
  // A program that cannot exist; this exercises the native capture path
  // without depending on the developer's git state or any network access.
  let built = @git.GitCommand::make(
    "moonwiki-no-such-executable-xyz",
    ["--version"],
    "",
  )
  let cmd = match built {
    Ok(c) => c
    Err(e) => abort("command fixture: " + e.message())
  }
  match @git.GitRunner::system().run(cmd) {
    Ok(out) =>
      assert_true(out.exit_code() != 0, msg="missing program exits nonzero")
    Err(_) => ()
  }
}
