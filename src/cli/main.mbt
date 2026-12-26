///|
pub fn run_main() -> Unit {
  let argv = @env.args()
  let io = real_stdio()
  let code = run_cli(argv, io)
  @env.exit(code)
}

///|
fn run_cli(argv : Array[String], io : Stdio) -> Int32 {
  if argv.length() > 1 && argv[1] == "__worker" {
    return @session.run_worker_main()
  }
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
    Init => exit_code_of(run_init(real_file_system(), io))
    InitCi(template) =>
      exit_code_of(run_init_ci(real_file_system(), io, template))
    Validate(f) => run_validate_defaulted(f, real_file_system(), io)
    Search(f) => run_search_defaulted(f, io)
    Index(f) => run_rebuild_index_defaulted(f, io)
    Config(f) => exit_code_of(run_config(f, real_file_system(), io))
    Doctor(f) => exit_code_of(run_doctor(f, real_file_system(), io))
    Mcp(f) => run_mcp_defaulted(f, io)
    WorkspaceSearch(f) => run_workspace_search_defaulted(f, io)
    WorkspaceCoverage(f) => run_workspace_coverage_defaulted(f, io)
  }
}
