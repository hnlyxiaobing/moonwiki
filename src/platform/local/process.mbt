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

// ---------------------------------------------------------------------------
// Bounded concurrent process batch (ADR-029 worker transport)
// ---------------------------------------------------------------------------

///|
/// Failure of one native worker job. Carries no child stderr/prompt content so
/// a crashed worker cannot leak repository text or credentials into warnings.
#derive(Eq, Debug)
pub(all) enum ProcessJobError {
  /// The child could not be spawned or the parent pipe failed.
  WorkerSpawnFailed(String)
  /// The child exited without producing a protocol response.
  WorkerCrashed(Int32)
  /// The parent wall-clock supervision deadline expired.
  WorkerTimeout(Int32)
  /// The caller cancelled before/during the job.
  WorkerCancelled
  /// The child response exceeded the bounded capture limit.
  WorkerOutputTooLarge(Int32)
}

///|
/// Stable, content-free diagnostic for a failed worker process.
pub fn ProcessJobError::message(self : ProcessJobError) -> String {
  match self {
    WorkerSpawnFailed(detail) => "worker spawn failed: " + detail
    WorkerCrashed(code) => "worker process exited with code " + code.to_string()
    WorkerTimeout(ms) => "worker timed out after " + ms.to_string() + " ms"
    WorkerCancelled => "worker cancelled"
    WorkerOutputTooLarge(limit) =>
      "worker output exceeded " + limit.to_string() + " bytes"
  }
}

///|
/// Maximum captured stdout for one worker response (8 MiB).
const WORKER_STDOUT_LIMIT : Int32 = 8 * 1024 * 1024

///|
/// Run up to `concurrency` independent child processes in parallel, each
/// receiving one `stdin_jobs[i]` payload on stdin and returning its stdout.
///
/// This is the synchronous seam used by the assembly root for ADR-029 native
/// worker processes. Parent state is never shared with children; only explicit
/// argv/env/stdin are passed. Child stdout/stderr are captured and never
/// inherited onto the parent's channels.
pub fn run_process_batch(
  program : String,
  args : Array[String],
  stdin_jobs : Array[String],
  extra_env : Map[String, String],
  timeout_ms : Int32,
  concurrency : Int32,
  is_cancelled : () -> Bool,
) -> Array[Result[String, ProcessJobError]] {
  let n = stdin_jobs.length()
  let results : Array[Result[String, ProcessJobError]?] = []
  let mut i = 0
  while i < n {
    results.push(None)
    i = i + 1
  }
  if n == 0 {
    return []
  }
  let slots = if concurrency < 1 {
    1
  } else if concurrency > n {
    n
  } else {
    concurrency
  }
  @async.run_async_main(async fn() {
    let next : Ref[Int32] = Ref(0)
    @async.with_task_group(fn(group) {
      let mut slot = 0
      while slot < slots {
        group.spawn_bg(no_wait=true, async fn() {
          let mut running = true
          while running {
            if is_cancelled() {
              running = false
              break
            }
            let idx = next.val
            if idx >= n {
              running = false
              break
            }
            next.val = idx + 1
            let outcome = run_one_process_job(
              program,
              args,
              stdin_jobs[idx],
              extra_env,
              timeout_ms,
              is_cancelled,
            )
            results[idx] = Some(outcome)
            match outcome {
              Err(ProcessJobError::WorkerCancelled) => {
                running = false
                break
              }
              _ => ()
            }
          }
        })
        slot = slot + 1
      }
    })
  })
  let out : Array[Result[String, ProcessJobError]] = []
  let mut j = 0
  while j < n {
    match results[j] {
      Some(value) => out.push(value)
      None => out.push(Err(ProcessJobError::WorkerCancelled))
    }
    j = j + 1
  }
  out
}

///|
/// One bounded worker exchange: feed stdin, run to completion under the
/// supervision timeout, capture stdout, and map timeouts/cancellation/crashes
/// onto content-free outcomes.
async fn run_one_process_job(
  program : String,
  args : Array[String],
  stdin_text : String,
  extra_env : Map[String, String],
  timeout_ms : Int32,
  is_cancelled : () -> Bool,
) -> Result[String, ProcessJobError] {
  if is_cancelled() {
    return Err(ProcessJobError::WorkerCancelled)
  }
  let outcome : Ref[Result[String, ProcessJobError]?] = Ref(None)
  let done : Ref[Bool] = Ref(false)
  let cancelled : Ref[Bool] = Ref(false)
  @async.with_task_group(async fn(group) {
    group.spawn_bg(no_wait=true, async fn() {
      while !done.val && !is_cancelled() {
        @async.sleep(25)
      }
      if !done.val && is_cancelled() {
        cancelled.val = true
        group.return_immediately()
      }
    })
    let job_result = @async.with_timeout(timeout_ms, async fn() {
      let (input, writer) = @process.write_to_process() catch {
        e =>
          return Err(
            ProcessJobError::WorkerSpawnFailed(
              sanitize_process_detail(e.to_string()),
            ),
          )
      }
      let run_ref : Ref[Result[@process.ProcessResult, ProcessJobError]?] = Ref(
        None,
      )
      @async.with_task_group(async fn(inner) {
        inner.spawn_bg(no_wait=true, async fn() {
          writer.write(@utf8.encode(stdin_text)) catch {
            _ => ()
          }
          writer.close()
        })
        let r = @process.run(
          program,
          args,
          extra_env~,
          inherit_env=true,
          stdin=@process.Shared(input),
          stdout=Collect,
          stderr=Collect,
          no_console_window=true,
          cancel_handler=@process.hard_cancel(),
          accepted_exit_code=fn(_code) { true },
        ) catch {
          e => {
            run_ref.val = Some(
              Err(
                ProcessJobError::WorkerSpawnFailed(
                  sanitize_process_detail(e.to_string()),
                ),
              ),
            )
            return
          }
        }
        run_ref.val = Some(Ok(r))
      })
      match run_ref.val {
        Some(Ok(result)) =>
          if result.exit_code != 0 {
            Err(ProcessJobError::WorkerCrashed(result.exit_code))
          } else {
            let stdout = result.stdout_text() catch {
              _ =>
                return Err(
                  ProcessJobError::WorkerSpawnFailed(
                    "worker stdout is not utf-8",
                  ),
                )
            }
            if stdout.length() > WORKER_STDOUT_LIMIT {
              Err(ProcessJobError::WorkerOutputTooLarge(WORKER_STDOUT_LIMIT))
            } else {
              Ok(stdout)
            }
          }
        Some(Err(error)) => Err(error)
        None =>
          Err(ProcessJobError::WorkerSpawnFailed("worker produced no result"))
      }
    }) catch {
      @async.TimeoutError => Err(ProcessJobError::WorkerTimeout(timeout_ms))
      err =>
        Err(
          ProcessJobError::WorkerSpawnFailed(
            sanitize_process_detail(err.to_string()),
          ),
        )
    }
    outcome.val = Some(job_result)
    done.val = true
  })
  done.val = true
  if cancelled.val {
    Err(ProcessJobError::WorkerCancelled)
  } else {
    match outcome.val {
      Some(result) => result
      None =>
        Err(ProcessJobError::WorkerSpawnFailed("worker produced no result"))
    }
  }
}

///|
/// Bounded, content-free sanitization for process error details.
fn sanitize_process_detail(detail : String) -> String {
  let mut out = ""
  let mut count = 0
  for c in detail {
    if count >= 160 {
      break
    }
    let code = c.to_int()
    if code >= 0x20 && code != 0x7f && c != '|' {
      out = out + c.to_string()
    } else {
      out = out + " "
    }
    count = count + 1
  }
  out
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
