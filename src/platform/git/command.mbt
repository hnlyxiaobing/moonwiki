///|
const MAX_ENV_ENTRY : Int32 = 4096

///|
pub struct GitEnvPolicy {
  prefixes : Array[String]
  overrides : Array[String]
}

///|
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
pub fn GitEnvPolicy::prefixes(self : GitEnvPolicy) -> ArrayView[String] {
  self.prefixes.clamped_view()
}

///|
pub fn GitEnvPolicy::overrides(self : GitEnvPolicy) -> ArrayView[String] {
  self.overrides.clamped_view()
}

///|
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

///|
const MAX_COMMAND_TIMEOUT_MS : Int32 = 3600000

///|
pub struct GitCommandLimits {
  timeout_ms : Int32
}

///|
pub fn GitCommandLimits::none() -> GitCommandLimits {
  GitCommandLimits::{ timeout_ms: 0, }
}

///|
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
pub fn GitCommandLimits::timeout_ms(self : GitCommandLimits) -> Int32 {
  self.timeout_ms
}

///|
struct GitCommand {
  program : String
  args : Array[String]
  cwd : String
  env : GitEnvPolicy
  limits : GitCommandLimits
  stdin : Bytes
}

///|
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
pub fn GitCommand::with_environment(
  program : String,
  args : Array[String],
  cwd : String,
  env : GitEnvPolicy,
) -> Result[GitCommand, @spi.SpiError] {
  build_command(program, args, cwd, env, GitCommandLimits::none())
}

///|
pub fn GitCommand::with_limits(
  self : GitCommand,
  limits : GitCommandLimits,
) -> GitCommand {
  { ..self, limits, }
}

///|
pub fn GitCommand::with_stdin(self : GitCommand, stdin : Bytes) -> GitCommand {
  { ..self, stdin, }
}

///|
pub fn GitCommand::stdin(self : GitCommand) -> Bytes {
  self.stdin
}

///|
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

///|
struct GitCommandOutput {
  exit_code : Int32
  stdout : Bytes
  stderr : Bytes
  stdout_truncated : Bool
  timed_out : Bool
}

///|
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
pub fn GitCommandOutput::timed_out(self : GitCommandOutput) -> Bool {
  self.timed_out
}

///|
pub fn GitCommandOutput::stdout_text(
  self : GitCommandOutput,
) -> Result[String, @spi.SpiError] {
  match decode_utf8(self.stdout) {
    Some(text) => Ok(text)
    None => Err(@spi.Provider("command stdout is not valid UTF-8"))
  }
}

///|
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

///|
struct GitRunner {
  run_fn : (GitCommand) -> Result[GitCommandOutput, @spi.SpiError]
}

///|
pub fn GitRunner::make(
  run_fn : (GitCommand) -> Result[GitCommandOutput, @spi.SpiError],
) -> GitRunner {
  GitRunner::{ run_fn, }
}

///|
pub fn GitRunner::run(
  self : GitRunner,
  command : GitCommand,
) -> Result[GitCommandOutput, @spi.SpiError] {
  (self.run_fn)(command)
}

///|
pub fn GitRunner::system() -> GitRunner {
  GitRunner::make(fn(command) { run_without_shell(command) })
}

///|
const GIT_ENV_PREFIX : String = "GIT_"

///|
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
pub fn git_environment_policy() -> (Array[String], Array[String]) {
  (["GIT_"], ["GIT_TERMINAL_PROMPT=0"])
}

///|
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

///|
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
const FRAME_HEADER : Int32 = 28

///|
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
fn i32_at(bytes : Bytes, offset : Int32) -> Int32 {
  let b0 = bytes[offset].to_int()
  let b1 = bytes[offset + 1].to_int()
  let b2 = bytes[offset + 2].to_int()
  let b3 = bytes[offset + 3].to_int()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}
