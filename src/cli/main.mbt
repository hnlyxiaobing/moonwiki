// CLI entry point. Thin: parse args, dispatch to command runners, and exit with
// the mapped code. The ONLY place @env.exit is called; the ONLY place a domain
// condition is turned into a process exit code is exit_codes.mbt (via the
// CliOutcome -> Int table). This file contains no business rules.

///|
fn main {
  let argv = @env.args()
  let io = real_stdio()
  let code = run_cli(argv, io)
  @env.exit(code)
}

///|
fn run_cli(argv : Array[String], io : Stdio) -> Int32 {
  let cmd = match parse_args(argv) {
    Ok(c) => c
    Err(msg) => {
      io.err("error: " + msg)
      print_usage(io)
      return exit_code_of(ArgError(msg))
    }
  }
  match cmd {
    Version => {
      print_version(io)
      0
    }
    Help => {
      print_usage(io)
      0
    }
    Generate(f) => run_generate_defaulted(f, io)
    Update(f) => run_update_defaulted(f, io)
  }
}
