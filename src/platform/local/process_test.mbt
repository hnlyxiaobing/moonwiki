// Blackbox L0 tests for platform:local bounded process execution.
//
// The commands below are platform shell built-ins only; no test starts a
// network client and no test depends on an external binary.

///|
#cfg(platform="windows")
fn shell_program() -> String {
  "cmd.exe"
}

///|
#cfg(not(platform="windows"))
fn shell_program() -> String {
  "sh"
}

///|
#cfg(platform="windows")
fn shell_args(command : String) -> Array[String] {
  ["/c", command]
}

///|
#cfg(not(platform="windows"))
fn shell_args(command : String) -> Array[String] {
  ["-c", command]
}

///|
fn echo_command(text : String) -> String {
  "echo " + text
}

///|
fn stderr_command(text : String) -> String {
  "echo " + text + " 1>&2"
}

///|
fn exit_command(code : Int32) -> String {
  "exit " + code.to_string()
}

///|
#cfg(platform="windows")
fn noisy_command() -> String {
  "for /L %i in (1,1,500) do @echo 0123456789"
}

///|
#cfg(not(platform="windows"))
fn noisy_command() -> String {
  "i=0; while [ $i -lt 500 ]; do echo 0123456789; i=$((i+1)); done"
}

///|
#cfg(platform="windows")
fn noisy_stderr_command() -> String {
  "for /L %i in (1,1,500) do @echo 0123456789 1>&2"
}

///|
#cfg(not(platform="windows"))
fn noisy_stderr_command() -> String {
  "i=0; while [ $i -lt 500 ]; do echo 0123456789 1>&2; i=$((i+1)); done"
}

///|
#cfg(platform="windows")
fn pwd_command() -> String {
  "cd"
}

///|
#cfg(not(platform="windows"))
fn pwd_command() -> String {
  "pwd"
}

///|
fn basename(path : String) -> String {
  let unified = path.replace_all(old="\\", new="/")
  match unified.rev_find("/") {
    Some(index) => unified[index + 1:].to_owned()
    None => unified
  }
}

///|
async fn run_or_fail(
  program : String,
  args : Array[String],
  limit~ : Int32 = 1048576,
  cwd? : String,
) -> @local.CommandOutput {
  let result = match cwd {
    Some(dir) =>
      @local.run_command(program, args, cwd=dir, output_limit_bytes=limit)
    None => @local.run_command(program, args, output_limit_bytes=limit)
  }
  match result {
    Ok(output) => output
    Err(e) => fail("unexpected process error: " + e.message())
  }
}

///|
async test "process captures stdout and reports exit code 0" {
  let output = run_or_fail(
    shell_program(),
    shell_args(echo_command("moonwiki")),
  )
  assert_true(output.succeeded())
  assert_true(output.stdout.contains("moonwiki"), msg=output.stdout)
  assert_false(output.stdout_truncated)
  assert_false(output.stderr_truncated)
}

///|
async test "process passes a non-zero exit code through unchanged" {
  let output = run_or_fail(shell_program(), shell_args(exit_command(7)))
  inspect(output.exit_code, content="7")
  assert_false(output.succeeded())
}

///|
async test "process captures stderr separately from stdout" {
  let output = run_or_fail(shell_program(), shell_args(stderr_command("oops")))
  assert_true(output.stderr.contains("oops"), msg=output.stderr)
  assert_false(output.stdout.contains("oops"), msg=output.stdout)
}

///|
async test "process truncates output above the byte budget and flags it" {
  let limit = 1024
  let output = run_or_fail(shell_program(), shell_args(noisy_command()), limit~)
  assert_true(output.succeeded(), msg="noisy command must exit 0")
  assert_true(output.stdout_truncated, msg="truncation must be flagged")
  assert_true(
    @utf8.encode(output.stdout).length() <= limit,
    msg="captured stdout must respect the byte budget",
  )
  assert_true(
    output.stdout.length() > 0,
    msg="truncated output must not be empty",
  )
}

///|
async test "process honours the working directory" {
  let dir = temp_dir("moonwiki-proc-cwd-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let output = run_or_fail(shell_program(), shell_args(pwd_command()), cwd=dir)
  assert_true(
    output.stdout.contains(basename(dir)),
    msg="stdout: " + output.stdout + " dir: " + dir,
  )
}

///|
async test "process reports a missing program as an error" {
  match @local.run_command("moonwiki-missing-program-xyzzy", []) {
    Ok(_) => fail("missing program must not succeed")
    Err(e) => assert_true(e is @local.Spawn(_), msg=e.message())
  }
}

///|
async test "process rejects an empty program name" {
  match @local.run_command("", []) {
    Ok(_) => fail("empty program must be rejected")
    Err(e) => assert_true(e is @local.Spawn(_), msg=e.message())
  }
}

///|
async test "process rejects a non-positive output limit" {
  match
    @local.run_command(
      shell_program(),
      shell_args(echo_command("x")),
      output_limit_bytes=0,
    ) {
    Ok(_) => fail("zero limit must be rejected")
    Err(e) => assert_true(e is @local.InvalidLimit(0), msg=e.message())
  }
}

///|
async test "process truncates stderr independently and flags it" {
  let limit = 1024
  let output = run_or_fail(
    shell_program(),
    shell_args(noisy_stderr_command()),
    limit~,
  )
  assert_true(output.succeeded(), msg="noisy stderr command must exit 0")
  assert_true(output.stderr_truncated, msg="stderr truncation must be flagged")
  assert_true(
    @utf8.encode(output.stderr).length() <= limit,
    msg="captured stderr must respect the byte budget",
  )
  assert_false(output.stdout_truncated, msg="stdout must not be flagged")
  assert_true(output.stderr.length() > 0)
}

///|
async test "process reports an invalid working directory as a spawn error" {
  let dir = temp_dir("moonwiki-proc-bad-cwd-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let missing = dir + "/does-not-exist"
  match
    @local.run_command(
      shell_program(),
      shell_args(echo_command("x")),
      cwd=missing,
    ) {
    Ok(_) => fail("missing cwd must not succeed")
    Err(e) => assert_true(e is @local.Spawn(_), msg=e.message())
  }
}
