// platform/local: bounded child-process execution.
//
// One command is one attempt: this module never retries, never interprets the
// exit code as success/failure beyond passing it through, and never invokes a
// shell implicitly (the caller passes the program and argv explicitly).
//
// Output is redirected to per-run files in a private temporary directory and
// only the first `output_limit_bytes` of each stream is read back into memory,
// so a runaway child cannot exhaust the process memory. Truncation is flagged
// on the result instead of silently dropping output.

///|
/// Errors returned by [`run_command`].
#derive(Eq, Debug)
pub enum ProcessError {
  /// The child could not be spawned (missing program, permission, ...).
  Spawn(String)
  /// Reading the captured output failed.
  Io(String)
  /// The caller supplied a non-positive output budget.
  InvalidLimit(Int32)
}

///|
/// Render a stable, human-readable diagnostic for the error.
pub fn ProcessError::message(self : ProcessError) -> String {
  match self {
    Spawn(detail) => "cannot spawn process: " + detail
    Io(detail) => "process output error: " + detail
    InvalidLimit(limit) =>
      "process output limit must be positive, got " + limit.to_string()
  }
}

///|
/// Result of one bounded command execution.
///
/// `exit_code` is passed through unchanged (no retry, no reinterpretation).
/// `stdout`/`stderr` contain at most `output_limit_bytes` each; the matching
/// `*_truncated` flag is true when the child wrote more than that.
#derive(Eq, Debug)
pub struct CommandOutput {
  /// Exit code reported by the child.
  exit_code : Int32
  /// Captured standard output (bounded, UTF-8 lossy at the cut).
  stdout : String
  /// Captured standard error (bounded, UTF-8 lossy at the cut).
  stderr : String
  /// Whether standard output was cut at the limit.
  stdout_truncated : Bool
  /// Whether standard error was cut at the limit.
  stderr_truncated : Bool
}

///|
/// Whether the child exited with code 0.
pub fn CommandOutput::succeeded(self : CommandOutput) -> Bool {
  self.exit_code == 0
}

///|
/// Run one command and capture bounded `stdout`/`stderr`.
///
/// - `cwd` defaults to the inherited working directory;
/// - `output_limit_bytes` (default 1 MiB) caps each captured stream **in
///   memory and in the returned value**; excess output is not retained;
/// - a non-zero exit code is a normal result, not an error: the caller decides
///   what it means;
/// - only spawn/IO failures are `Err`.
///
/// L0 resource-bound statement (`unverified` for L2): child output is spooled
/// to per-run temporary files before the first N bytes are read back, so the
/// byte limit protects process memory and returned data but **not** disk
/// usage; a runaway child can still fill the temporary volume, and this layer
/// implements no timeout/kill. Disk-exhaustion and kill semantics are tracked
/// for L2 (report.md §5).
///
/// Every call uses its own temporary directory, removed before returning.
/// This function never retries, never blocks on a shell prompt and never
/// touches the network.
pub async fn run_command(
  program : String,
  args : Array[String],
  cwd? : String,
  output_limit_bytes~ : Int32 = 1048576,
) -> Result[CommandOutput, ProcessError] {
  if program.length() == 0 {
    return Err(Spawn("program name is empty"))
  }
  if output_limit_bytes <= 0 {
    return Err(InvalidLimit(output_limit_bytes))
  }
  let dir = @fs.tmpdir(prefix="moonwiki-proc-") catch {
    err => return Err(Io(err.to_string()))
  }
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let stdout_path = dir + "/stdout"
  let stderr_path = dir + "/stderr"
  let result = match cwd {
    Some(dir_path) =>
      @process.run(
        program,
        args,
        stdout=@process.ToFile(stdout_path),
        stderr=@process.ToFile(stderr_path),
        cwd=dir_path,
        accepted_exit_code=fn(_) { true },
      ) catch {
        err => return Err(Spawn(err.to_string()))
      }
    None =>
      @process.run(
        program,
        args,
        stdout=@process.ToFile(stdout_path),
        stderr=@process.ToFile(stderr_path),
        accepted_exit_code=fn(_) { true },
      ) catch {
        err => return Err(Spawn(err.to_string()))
      }
  }
  let out = match capture_file(stdout_path, output_limit_bytes) {
    Ok(pair) => pair
    Err(e) => return Err(e)
  }
  let err = match capture_file(stderr_path, output_limit_bytes) {
    Ok(pair) => pair
    Err(e) => return Err(e)
  }
  Ok(CommandOutput::{
    exit_code: result.exit_code,
    stdout: out.0,
    stderr: err.0,
    stdout_truncated: out.1,
    stderr_truncated: err.1,
  })
}

///|
/// Read a captured stream, treating a missing file as "no output".
async fn capture_file(
  path : String,
  limit : Int32,
) -> Result[(String, Bool), ProcessError] {
  let exists = @fs.exists(path) catch { err => return Err(Io(err.to_string())) }
  if !exists {
    return Ok(("", false))
  }
  match read_text_head(path, limit) {
    Ok(pair) => Ok(pair)
    Err(e) => Err(Io(e.message()))
  }
}
