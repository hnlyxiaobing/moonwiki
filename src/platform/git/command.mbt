///|
/// The platform/git adapter's synchronous command execution boundary.
///
/// This is **not** a public SPI: it lives entirely inside `platform/git` so the
/// `GitAccess` implementation can be exercised offline with a scripted runner.
/// Adapters never retry, never read the clock, and never write credentials to
/// `argv`, `cwd`, logs or error text.
///
/// Two execution seams are exposed for the remote path:
///
/// - `GitEnvPolicy` — which inherited environment names are dropped and which
///   `NAME=VALUE` overrides are forced for the child (the same policy list is
///   also what lets a secret reach git through the *environment* instead of
///   `argv`).
/// - `GitCommandLimits` — the wall-clock cap enforced by the native capture
///   stub, which terminates the whole process tree when the cap is hit.

// ---------------------------------------------------------------------------
// GitEnvPolicy
// ---------------------------------------------------------------------------

///|
/// Maximum accepted length (in UTF-16 code units) of one environment override.
const MAX_ENV_ENTRY : Int32 = 4096

///|
/// Child-environment policy: dropped inherited name prefixes plus forced
/// `NAME=VALUE` overrides.
///
/// Prefix matching and override application both live in the native stub; the
/// policy itself is data so L0 tests can pin it without forking a process. A
/// dropped prefix means "remove every inherited variable whose name starts with
/// this string" (case-insensitive, matching Windows environment semantics), and
/// an override means "replace or append exactly this `NAME=VALUE` entry".
pub struct GitEnvPolicy {
  prefixes : Array[String]
  overrides : Array[String]
}

///|
/// Build a policy from explicit lists. Prefixes must be non-empty names without
/// `=`; overrides must be well-formed `NAME=VALUE` entries. NUL / control
/// characters are rejected so a value can never truncate the native env block.
pub fn GitEnvPolicy::make(
  prefixes : Array[String],
  overrides : Array[String],
) -> Result[GitEnvPolicy, @spi.SpiError] {
  let mut i = 0
  while i < prefixes.length() {
    let prefix = prefixes[i]
    if prefix.length() == 0 {
      return Err(@spi.InvalidArgument("environment prefix is empty"))
    }
    if has_control_or_nul(prefix) {
      return Err(
        @spi.InvalidArgument("environment prefix contains a control character"),
      )
    }
    if prefix.contains_char('=') {
      return Err(
        @spi.InvalidArgument("environment prefix must not contain '='"),
      )
    }
    i = i + 1
  }
  let mut j = 0
  while j < overrides.length() {
    match validate_env_override(overrides[j]) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    j = j + 1
  }
  Ok(GitEnvPolicy::{ prefixes: prefixes.copy(), overrides: overrides.copy(), })
}

///|
/// The dropped inherited environment name prefixes.
pub fn GitEnvPolicy::prefixes(self : GitEnvPolicy) -> ArrayView[String] {
  self.prefixes.clamped_view()
}

///|
/// The forced `NAME=VALUE` overrides.
pub fn GitEnvPolicy::overrides(self : GitEnvPolicy) -> ArrayView[String] {
  self.overrides.clamped_view()
}

///|
/// Return a copy of the policy with `extra` overrides applied.
///
/// An override replaces any existing entry with the same (case-insensitive)
/// name, so the native environment block never carries duplicate names. This is
/// how the remote path injects per-invocation values (askpass path, proxy, CA
/// bundle, protocol allow-list) without touching `argv`.
pub fn GitEnvPolicy::with_overrides(
  self : GitEnvPolicy,
  extra : Array[String],
) -> Result[GitEnvPolicy, @spi.SpiError] {
  let overrides = self.overrides.copy()
  for entry in extra {
    match validate_env_override(entry) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    let name = match env_override_name(entry) {
      Some(name) => name
      None =>
        return Err(@spi.InvalidArgument("environment override has no name"))
    }
    let kept : Array[String] = []
    for old in overrides {
      let same = match env_override_name(old) {
        Some(old_name) => env_name_eq(old_name, name)
        None => false
      }
      if !same {
        kept.push(old)
      }
    }
    kept.push(entry)
    overrides.clear()
    for item in kept {
      overrides.push(item)
    }
  }
  Ok({ ..self, overrides, })
}

///|
/// The name part of a `NAME=VALUE` override.
fn env_override_name(entry : String) -> String? {
  match entry.find("=") {
    Some(index) =>
      if index == 0 {
        None
      } else {
        Some(entry[:index].to_owned())
      }
    None => None
  }
}

///|
/// Case-insensitive environment-name comparison (ASCII only, matching the
/// native policy list; non-ASCII names are compared verbatim).
fn env_name_eq(a : String, b : String) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut i = 0
  while i < a.length() {
    if ascii_upper(a.at(i).to_int()) != ascii_upper(b.at(i).to_int()) {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// Validate one `NAME=VALUE` override: non-empty, has a name, is bounded and
/// contains no NUL / control character.
fn validate_env_override(entry : String) -> Result[Unit, @spi.SpiError] {
  if entry.length() == 0 {
    return Err(@spi.InvalidArgument("environment override is empty"))
  }
  if entry.length() > MAX_ENV_ENTRY {
    return Err(
      @spi.InvalidArgument(
        "environment override is longer than " +
        MAX_ENV_ENTRY.to_string() +
        " characters",
      ),
    )
  }
  if has_control_or_nul(entry) {
    return Err(
      @spi.InvalidArgument("environment override contains a control character"),
    )
  }
  match env_override_name(entry) {
    Some(_) => Ok(())
    None =>
      Err(@spi.InvalidArgument("environment override has no NAME=VALUE form"))
  }
}

// ---------------------------------------------------------------------------
// GitCommandLimits
// ---------------------------------------------------------------------------

///|
/// Hard upper bound accepted for a child wall-clock cap (one hour).
const MAX_COMMAND_TIMEOUT_MS : Int32 = 3600000

///|
/// Execution limits for one spawned command. `timeout_ms == 0` means "no
/// wall-clock cap" (the legacy plumbing path); a positive value makes the
/// native stub terminate the whole process tree when the cap elapses.
pub struct GitCommandLimits {
  timeout_ms : Int32
}

///|
/// No wall-clock cap (the pre-existing plumbing behavior).
pub fn GitCommandLimits::none() -> GitCommandLimits {
  GitCommandLimits::{ timeout_ms: 0, }
}

///|
/// A positive wall-clock cap in milliseconds (`1..=3600000`).
pub fn GitCommandLimits::make(
  timeout_ms : Int32,
) -> Result[GitCommandLimits, @spi.SpiError] {
  if timeout_ms <= 0 || timeout_ms > MAX_COMMAND_TIMEOUT_MS {
    return Err(
      @spi.InvalidArgument(
        "command timeout must be within 1..=" +
        MAX_COMMAND_TIMEOUT_MS.to_string() +
        " ms",
      ),
    )
  }
  Ok(GitCommandLimits::{ timeout_ms, })
}

///|
/// The wall-clock cap in milliseconds (`0` = none).
pub fn GitCommandLimits::timeout_ms(self : GitCommandLimits) -> Int32 {
  self.timeout_ms
}

// ---------------------------------------------------------------------------
// GitCommand
// ---------------------------------------------------------------------------

///|
/// One synchronous command invocation: the program, its argument vector (no
/// shell interpretation), the working directory, the child environment policy
/// and the execution limits.
///
/// `program` / `args` / `cwd` are validated: they must be non-empty where
/// required and must not contain NUL or ASCII control characters, so a value
/// can never be silently truncated by the OS or forged into a log line.
///
/// The environment policy and limits are package-private: they carry the
/// per-invocation secret *names* (never values in `argv`) and are not part of
/// the public diagnostic surface.
struct GitCommand {
  program : String
  args : Array[String]
  cwd : String
  env : GitEnvPolicy
  limits : GitCommandLimits
  /// Optional stdin payload (empty for ordinary commands). Used by the
  /// `git cat-file --batch` request stream; never placed on argv.
  stdin : Bytes
}

///|
/// Construct a command with the classic (local plumbing) environment policy and
/// no wall-clock cap. This is the pre-existing local-snapshot path.
pub fn GitCommand::make(
  program : String,
  args : Array[String],
  cwd : String,
) -> Result[GitCommand, @spi.SpiError] {
  let (prefixes, overrides) = git_environment_policy()
  let env = GitEnvPolicy::{ prefixes, overrides, }
  build_command(program, args, cwd, env, GitCommandLimits::none())
}

///|
/// Construct a command with an explicit child-environment policy (used by the
/// remote path to drop `LD_*` / `DYLD_*` / `PYTHON*` / ambient proxy variables
/// and to inject `GIT_ASKPASS`, proxy, CA and protocol settings).
pub fn GitCommand::with_environment(
  program : String,
  args : Array[String],
  cwd : String,
  env : GitEnvPolicy,
) -> Result[GitCommand, @spi.SpiError] {
  build_command(program, args, cwd, env, GitCommandLimits::none())
}

///|
/// Attach execution limits to an already validated command.
pub fn GitCommand::with_limits(
  self : GitCommand,
  limits : GitCommandLimits,
) -> GitCommand {
  { ..self, limits, }
}

///|
/// Attach a stdin payload to an already validated command (additive; empty by
/// default). The bytes are staged by the native stub in a private temporary
/// file, never passed through a shell or argv.
pub fn GitCommand::with_stdin(self : GitCommand, stdin : Bytes) -> GitCommand {
  { ..self, stdin, }
}

///|
/// The stdin payload attached to this command (empty bytes by default).
pub fn GitCommand::stdin(self : GitCommand) -> Bytes {
  self.stdin
}

///|
/// Shared validation used by both constructors.
fn build_command(
  program : String,
  args : Array[String],
  cwd : String,
  env : GitEnvPolicy,
  limits : GitCommandLimits,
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
  Ok(GitCommand::{
    program,
    args: args.copy(),
    cwd,
    env,
    limits,
    stdin: Bytes::from_array([]),
  })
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
/// `timed_out` is `true` when the wall-clock limit fired and the process tree
/// was terminated; the exit code is then a kill artifact, not a git verdict.
struct GitCommandOutput {
  exit_code : Int32
  stdout : Bytes
  stderr : Bytes
  stdout_truncated : Bool
  timed_out : Bool
}

///|
/// Build an output from raw bytes (no timeout).
pub fn GitCommandOutput::make(
  exit_code : Int32,
  stdout : Bytes,
  stderr : Bytes,
  stdout_truncated : Bool,
) -> GitCommandOutput {
  GitCommandOutput::{
    exit_code,
    stdout,
    stderr,
    stdout_truncated,
    timed_out: false,
  }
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
/// Build a "wall-clock timeout" output (the process tree was terminated).
pub fn GitCommandOutput::from_timeout(
  stdout : Bytes,
  stderr : Bytes,
) -> GitCommandOutput {
  GitCommandOutput::{
    exit_code: -1,
    stdout,
    stderr,
    stdout_truncated: false,
    timed_out: true,
  }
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
/// `true` when the child exceeded its wall-clock limit and was terminated.
pub fn GitCommandOutput::timed_out(self : GitCommandOutput) -> Bool {
  self.timed_out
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
///
/// The runner is synchronous and never retries: a failed command is returned
/// once as `Err`; callers classify it and let the application decide.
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
/// Environment policy for every spawned child of the *local plumbing* path, as
/// a pair `(dropped name prefixes, forced NAME=VALUE overrides)`.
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
/// Hardened environment policy for *remote* git commands (clone/fetch/probe).
///
/// In addition to the whole `GIT_*` namespace it drops ambient loader
/// (`LD_*` / `DYLD_*`), Python (`PYTHON*`), proxy (`*_PROXY`, `NO_PROXY`),
/// TLS bundle (`CURL_CA_BUNDLE`, `SSL_CERT_*`) and `SSH_ASKPASS` variables, so
/// a caller cannot redirect the fetch through untrusted code or an unwanted
/// proxy. It forces:
///
/// - `GIT_TERMINAL_PROMPT=0` — no interactive credential prompt;
/// - `GIT_CONFIG_NOSYSTEM=1` / `GIT_ATTR_NOSYSTEM=1` — no system config/attributes.
///
/// Per-invocation values (askpass path, empty global config, proxy URL, CA
/// bundle, `GIT_ALLOW_PROTOCOL`) are appended with
/// `GitEnvPolicy::with_overrides`; the askpass credential value only ever
/// travels through the child environment, never through `argv`.
pub fn git_remote_environment_policy() -> GitEnvPolicy {
  GitEnvPolicy::{
    prefixes: [
      "GIT_", "LD_", "DYLD_", "PYTHON", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY",
      "NO_PROXY", "CURL_CA_BUNDLE", "SSL_CERT_FILE", "SSL_CERT_DIR", "SSH_ASKPASS",
    ],
    overrides: [
      "GIT_TERMINAL_PROMPT=0", "GIT_CONFIG_NOSYSTEM=1", "GIT_ATTR_NOSYSTEM=1",
    ],
  }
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
/// Runs `argv` with `cwd`, filters the inherited environment by `prefixes`,
/// applies `overrides` (both NUL-separated lists) and captures stdout/stderr
/// with a hard byte cap. `timeout_ms` > 0 bounds the wall clock; on expiry the
/// native stub terminates the whole process tree and flags the frame. The
/// native stub frames the result as documented in `stub.c`.
#borrow(cwd, argv, prefixes, overrides, stdin_data)
extern "c" fn moonwiki_git_capture(
  cwd : Bytes,
  cwd_len : Int32,
  argv : Bytes,
  argv_len : Int32,
  prefixes : Bytes,
  prefixes_len : Int32,
  overrides : Bytes,
  overrides_len : Int32,
  stdin_data : Bytes,
  stdin_len : Int32,
  timeout_ms : Int32,
) -> Bytes = "moonwiki_git_capture"

///|
fn run_without_shell(
  command : GitCommand,
) -> Result[GitCommandOutput, @spi.SpiError] {
  let argv = pack_argv(command.program, command.args)
  let cwd = @encoding/utf8.encode(command.cwd)
  let env = command.env
  let prefixes_bytes = pack_list(env.prefixes)
  let overrides_bytes = pack_list(env.overrides)
  let stdin_bytes = command.stdin
  let frame = moonwiki_git_capture(
    cwd,
    cwd.length(),
    argv,
    argv.length(),
    prefixes_bytes,
    prefixes_bytes.length(),
    overrides_bytes,
    overrides_bytes.length(),
    stdin_bytes,
    stdin_bytes.length(),
    command.limits.timeout_ms,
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
/// Size of the native result frame header (little-endian `int32` fields):
/// exit_code, spawn_err, timed_out, stdout_len, stdout_truncated, stderr_len,
/// stderr_truncated.
const FRAME_HEADER : Int32 = 28

///|
/// Decode the native frame; malformed frames and spawn failures are explicit
/// provider errors (never panics).
fn decode_frame(frame : Bytes) -> Result[GitCommandOutput, @spi.SpiError] {
  if frame.length() < FRAME_HEADER {
    return Err(@spi.Provider("process capture returned a truncated frame"))
  }
  let exit_code = i32_at(frame, 0)
  let spawn_err = i32_at(frame, 4)
  let timed_out = i32_at(frame, 8) != 0
  let out_len = i32_at(frame, 12)
  let out_truncated = i32_at(frame, 16) != 0
  let err_len = i32_at(frame, 20)
  let err_truncated = i32_at(frame, 24) != 0
  if out_len < 0 ||
    err_len < 0 ||
    FRAME_HEADER + out_len + err_len > frame.length() {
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
  let stdout = frame
    .clamped_view(start=FRAME_HEADER, end=FRAME_HEADER + out_len)
    .to_owned()
  let stderr = frame
    .clamped_view(
      start=FRAME_HEADER + out_len,
      end=FRAME_HEADER + out_len + err_len,
    )
    .to_owned()
  Ok(GitCommandOutput::{
    exit_code,
    stdout,
    stderr,
    stdout_truncated: out_truncated,
    timed_out,
  })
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
