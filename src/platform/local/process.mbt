///|
#derive(Eq, Debug)
pub enum ProcessError {
  Spawn(String)
  Io(String)
  InvalidLimit(Int32)
}

///|
pub fn ProcessError::message(self : ProcessError) -> String {
  match self {
    Spawn(detail) => "cannot spawn process: " + detail
    Io(detail) => "process output error: " + detail
    InvalidLimit(limit) =>
      "process output limit must be positive, got " + limit.to_string()
  }
}

///|
#derive(Eq, Debug)
pub struct CommandOutput {
  exit_code : Int32
  stdout : String
  stderr : String
  stdout_truncated : Bool
  stderr_truncated : Bool
}

///|
pub fn CommandOutput::succeeded(self : CommandOutput) -> Bool {
  self.exit_code == 0
}

///|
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
#derive(Eq, Debug)
pub(all) enum ProcessJobError {
  WorkerSpawnFailed(String)
  WorkerCrashed(Int32)
  WorkerTimeout(Int32)
  WorkerCancelled
  WorkerOutputTooLarge(Int32)
}

///|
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
const WORKER_STDOUT_LIMIT : Int32 = 8 * 1024 * 1024

///|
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
        group.spawn_bg(async fn() {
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
