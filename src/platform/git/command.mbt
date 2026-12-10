///|
/// The platform/git adapter's synchronous command execution boundary.
///
/// This is **not** a public SPI: it lives entirely inside `platform/git` so the
/// `GitAccess` implementation can be exercised offline with a scripted runner.
/// Adapters never retry, never read the clock, and never write credentials to
/// `argv`, `cwd`, logs or error text.

// ---------------------------------------------------------------------------
// GitCommand
// ---------------------------------------------------------------------------

///|
/// One synchronous command invocation: the program, its argument vector (no
/// shell interpretation), and the working directory.
///
/// `program` / `args` / `cwd` are validated: they must be non-empty where
/// required and must not contain NUL or ASCII control characters, so a value
/// can never be silently truncated by the OS or forged into a log line.
struct GitCommand {
  program : String
  args : Array[String]
  cwd : String
}

///|
/// Construct a command. `program` must be non-empty; `args` and `program`
/// must not contain NUL or ASCII control characters; `cwd` may be empty
/// (meaning "inherit the current directory") but must not contain NUL.
pub fn GitCommand::make(
  program : String,
  args : Array[String],
  cwd : String,
) -> Result[GitCommand, @spi.SpiError] {
  if program.length() == 0 {
    return Err(@spi.InvalidArgument("program is empty"))
  }
  if has_control_or_nul(program) {
    return Err(@spi.InvalidArgument("program contains a control character"))
  }
  if has_control_or_nul(cwd) {
    return Err(@spi.InvalidArgument("cwd contains a NUL or control character"))
  }
  let mut i = 0
  while i < args.length() {
    if has_control_or_nul(args[i]) {
      return Err(
        @spi.InvalidArgument(
          "argument " + i.to_string() + " contains a control character",
        ),
      )
    }
    i = i + 1
  }
  Ok(GitCommand::{ program, args: args.copy(), cwd, })
}

///|
pub fn GitCommand::program(self : GitCommand) -> String {
  self.program
}

///|
pub fn GitCommand::args(self : GitCommand) -> ArrayView[String] {
  self.args.clamped_view()
}

///|
pub fn GitCommand::cwd(self : GitCommand) -> String {
  self.cwd
}

///|
/// `true` if any code unit is NUL or an ASCII control character
/// (`0x00`-`0x1F`, `0x7F`).
fn has_control_or_nul(s : String) -> Bool {
  let n = s.length()
  let mut i = 0
  while i < n {
    let c = s.at(i).to_int()
    if c < 32 || c == 127 {
      return true
    }
    i = i + 1
  }
  false
}

// ---------------------------------------------------------------------------
// GitCommandOutput
// ---------------------------------------------------------------------------

///|
/// The captured result of one command: exit code plus stdout/stderr bytes.
/// `stdout_truncated` is `true` only when the hard capture cap (8 MiB) was hit;
/// the adapter maps that to an explicit error where a full parse is required.
struct GitCommandOutput {
  exit_code : Int32
  stdout : Bytes
  stderr : Bytes
  stdout_truncated : Bool
}

///|
/// Build an output from raw bytes.
pub fn GitCommandOutput::make(
  exit_code : Int32,
  stdout : Bytes,
  stderr : Bytes,
  stdout_truncated : Bool,
) -> GitCommandOutput {
  GitCommandOutput::{ exit_code, stdout, stderr, stdout_truncated, }
}

///|
/// Build an output from UTF-8 text (test fixture convenience).
pub fn GitCommandOutput::from_text(
  exit_code : Int32,
  stdout_text : String,
  stderr_text : String,
) -> GitCommandOutput {
  GitCommandOutput::make(
    exit_code,
    @encoding/utf8.encode(stdout_text),
    @encoding/utf8.encode(stderr_text),
    false,
  )
}

///|
pub fn GitCommandOutput::exit_code(self : GitCommandOutput) -> Int32 {
  self.exit_code
}

///|
pub fn GitCommandOutput::stdout(self : GitCommandOutput) -> Bytes {
  self.stdout
}

///|
pub fn GitCommandOutput::stderr(self : GitCommandOutput) -> Bytes {
  self.stderr
}

///|
pub fn GitCommandOutput::stdout_truncated(self : GitCommandOutput) -> Bool {
  self.stdout_truncated
}

///|
/// Decode stdout as UTF-8; invalid bytes are an explicit provider error.
pub fn GitCommandOutput::stdout_text(
  self : GitCommandOutput,
) -> Result[String, @spi.SpiError] {
  match decode_utf8(self.stdout) {
    Some(text) => Ok(text)
    None => Err(@spi.Provider("command stdout is not valid UTF-8"))
  }
}

///|
/// Decode stderr as UTF-8; invalid bytes are an explicit provider error.
pub fn GitCommandOutput::stderr_text(
  self : GitCommandOutput,
) -> Result[String, @spi.SpiError] {
  match decode_utf8(self.stderr) {
    Some(text) => Ok(text)
    None => Err(@spi.Provider("command stderr is not valid UTF-8"))
  }
}

///|
fn decode_utf8(bytes : Bytes) -> String? {
  Some(@encoding/utf8.decode(bytes)) catch {
    _ => None
  }
}

// ---------------------------------------------------------------------------
// GitRunner
// ---------------------------------------------------------------------------

///|
/// A synchronous command runner. Production code uses `GitRunner::system`;
/// L0 tests inject a scripted runner so no test depends on the developer's real
/// git state.
struct GitRunner {
  run_fn : (GitCommand) -> Result[GitCommandOutput, @spi.SpiError]
}

///|
/// Build a runner from a function. The function must not retry, and must
/// report expected failures as `Err` instead of panicking.
pub fn GitRunner::make(
  run_fn : (GitCommand) -> Result[GitCommandOutput, @spi.SpiError],
) -> GitRunner {
  GitRunner::{ run_fn, }
}

///|
/// Run one command.
pub fn GitRunner::run(
  self : GitRunner,
  command : GitCommand,
) -> Result[GitCommandOutput, @spi.SpiError] {
  (self.run_fn)(command)
}

///|
/// The production runner: executes the program directly (never through a
/// shell) and captures stdout/stderr synchronously.
///
/// The child environment is filtered with `git_environment_policy`: every
/// `GIT_*` variable inherited from the parent (GIT_DIR, GIT_WORK_TREE,
/// GIT_CONFIG_*, ...) is dropped and `GIT_TERMINAL_PROMPT=0` is forced. A
/// repository can therefore only be selected through the explicit `-C`
/// argument, and the ambient environment cannot redirect the target repository,
/// config or credential prompts.
pub fn GitRunner::system() -> GitRunner {
  GitRunner::make(fn(command) { run_without_shell(command) })
}

///|
/// Environment variable prefix reserved for git. Any variable with this prefix
/// is dropped from the child environment; see `git_environment_policy`.
const GIT_ENV_PREFIX : String = "GIT_"

///|
/// `true` when `name` is a git-controlled variable (case-insensitive, because
/// Windows environment names are case-insensitive).
pub fn is_git_env_name(name : String) -> Bool {
  if name.length() < GIT_ENV_PREFIX.length() {
    return false
  }
  let mut i = 0
  while i < GIT_ENV_PREFIX.length() {
    if ascii_upper(name.at(i).to_int()) != GIT_ENV_PREFIX.at(i).to_int() {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// Environment policy for every spawned child, as a pair
/// `(dropped name prefixes, forced NAME=VALUE overrides)`.
///
/// The native stub removes inherited variables whose name starts with a prefix
/// (case-insensitive) and then applies the overrides. Dropping the whole `GIT_`
/// namespace covers GIT_DIR, GIT_WORK_TREE, GIT_CONFIG_* and the other
/// repository-redirection knobs; `GIT_TERMINAL_PROMPT=0` forbids credential
/// prompts. The policy lives in MoonBit (not the C stub) so L0 tests pin it
/// without forking a process.
pub fn git_environment_policy() -> (Array[String], Array[String]) {
  (["GIT_"], ["GIT_TERMINAL_PROMPT=0"])
}

///|
fn ascii_upper(c : Int32) -> Int32 {
  if c >= 97 && c <= 122 {
    c - 32
  } else {
    c
  }
}

// ---------------------------------------------------------------------------
// Native capture (no shell)
// ---------------------------------------------------------------------------

///|
/// Runs `argv` with `cwd`, filters the inherited environment by `prefixes` and
/// applies `overrides` (both NUL-separated lists), capturing stdout/stderr. The
/// native stub frames the result as documented in `stub.c`.
#borrow(cwd, argv, prefixes, overrides)
extern "c" fn moonwiki_git_capture(
  cwd : Bytes,
  cwd_len : Int32,
  argv : Bytes,
  argv_len : Int32,
  prefixes : Bytes,
  prefixes_len : Int32,
  overrides : Bytes,
  overrides_len : Int32,
) -> Bytes = "moonwiki_git_capture"

///|
fn run_without_shell(
  command : GitCommand,
) -> Result[GitCommandOutput, @spi.SpiError] {
  let argv = pack_argv(command.program, command.args)
  let cwd = @encoding/utf8.encode(command.cwd)
  let (prefixes, overrides) = git_environment_policy()
  let prefixes_bytes = pack_list(prefixes)
  let overrides_bytes = pack_list(overrides)
  let frame = moonwiki_git_capture(
    cwd,
    cwd.length(),
    argv,
    argv.length(),
    prefixes_bytes,
    prefixes_bytes.length(),
    overrides_bytes,
    overrides_bytes.length(),
  )
  decode_frame(frame)
}

///|
/// Pack a NUL-separated list of strings. The byte length is passed separately,
/// so no extra trailing NUL is required.
fn pack_list(items : Array[String]) -> Bytes {
  let buf : Array[Byte] = []
  for item in items {
    push_utf8_nul(buf, item)
  }
  Bytes::from_array(buf)
}

///|
fn pack_argv(program : String, args : Array[String]) -> Bytes {
  let buf : Array[Byte] = []
  push_utf8_nul(buf, program)
  for arg in args {
    push_utf8_nul(buf, arg)
  }
  Bytes::from_array(buf)
}

///|
fn push_utf8_nul(buf : Array[Byte], s : String) -> Unit {
  for c in @encoding/utf8.encode(s) {
    buf.push(c)
  }
  buf.push(b'\x00')
}

///|
/// Decode the native frame; malformed frames and spawn failures are explicit
/// provider errors (never panics).
fn decode_frame(frame : Bytes) -> Result[GitCommandOutput, @spi.SpiError] {
  if frame.length() < 24 {
    return Err(@spi.Provider("process capture returned a truncated frame"))
  }
  let exit_code = i32_at(frame, 0)
  let spawn_err = i32_at(frame, 4)
  let out_len = i32_at(frame, 8)
  let out_truncated = i32_at(frame, 12) != 0
  let err_len = i32_at(frame, 16)
  let err_truncated = i32_at(frame, 20) != 0
  if out_len < 0 || err_len < 0 || 24 + out_len + err_len > frame.length() {
    return Err(@spi.Provider("process capture frame is malformed"))
  }
  if err_truncated {
    return Err(@spi.Provider("command stderr exceeded the capture limit"))
  }
  if spawn_err != 0 {
    return Err(
      @spi.Provider(
        "failed to spawn process (os error " + spawn_err.to_string() + ")",
      ),
    )
  }
  let stdout = frame.clamped_view(start=24, end=24 + out_len).to_owned()
  let stderr = frame
    .clamped_view(start=24 + out_len, end=24 + out_len + err_len)
    .to_owned()
  Ok(GitCommandOutput::make(exit_code, stdout, stderr, out_truncated))
}

///|
/// Read a little-endian `int32` from `bytes` at `offset`.
fn i32_at(bytes : Bytes, offset : Int32) -> Int32 {
  let b0 = bytes[offset].to_int()
  let b1 = bytes[offset + 1].to_int()
  let b2 = bytes[offset + 2].to_int()
  let b3 = bytes[offset + 3].to_int()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}
