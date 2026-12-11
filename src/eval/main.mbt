// CLI entry for the offline eval binary.
//
// stdout carries ONLY machine-parseable output: the report JSON object (one per
// line) in run/replay mode, or the recording JSON array in record mode. All
// diagnostics, usage text, and error objects go to stderr. The mapping from a
// domain EvalError to a process exit code lives ONLY here (architecture red
// line: cli is the sole owner of error -> exit-code translation).

///|
struct Args {
  mode : String
  fixture : String
  replay_file : String?
  runs : Int32
  help : Bool
}

///|
fn print_usage() -> Unit {
  eprintln("moonwiki-eval: offline Recording/Replay and L3 evaluator")
  eprintln("")
  eprintln("USAGE:")
  eprintln(
    "  moonwiki-eval [--mode run|record|replay|rubric|support|localization] [--fixture NAME] [--replay-file PATH] [--runs N] [--json]",
  )
  eprintln("  moonwiki-eval --help")
  eprintln("")
  eprintln("MODES:")
  eprintln(
    "  run           (default) assess an offline fixture: record + replay + determinism",
  )
  eprintln(
    "  record        run the fixture and print the recording JSON array to stdout",
  )
  eprintln(
    "  replay        load --replay-file and verify every pipeline request hits it",
  )
  eprintln(
    "  rubric        L3 fixed-rubric judge report (offline calibration fixture)",
  )
  eprintln(
    "  support       L3 assertion-support report (offline calibration fixture)",
  )
  eprintln(
    "  localization  reference-localization report (offline calibration fixture)",
  )
  eprintln("")
  eprintln("OPTIONS:")
  eprintln("  --fixture NAME      fixture name (default depends on mode)")
  eprintln(
    "  --replay-file PATH  recording JSON to replay (required for --mode replay)",
  )
  eprintln(
    "  --runs N            judge repetitions per page for --mode rubric (default: 3)",
  )
  eprintln(
    "  --json              emit machine-parseable output (always on for reports)",
  )
  eprintln("  --help              show this help and exit 0")
}

///|
/// The builtin default fixture name for a mode (used when --fixture is absent).
fn default_fixture_for_mode(mode : String) -> String {
  if mode == "rubric" {
    "rubric-calibration"
  } else if mode == "support" {
    "support-full"
  } else if mode == "localization" {
    "support-full"
  } else {
    "default"
  }
}

///|
fn parse_args(argv : Array[String]) -> Result[Args, String] {
  // Accumulate into local mutable bindings; MoonBit struct fields are immutable
  // by default, so we build the Args record at the end.
  let mut mode = "run"
  let mut fixture = ""
  let mut replay_file : String? = None
  let mut runs = default_rubric_runs()
  let mut help = false
  let n = argv.length()
  let mut i : Int32 = 1 // skip argv[0] (program path)
  while i < n {
    let a = argv[i]
    if a == "--help" || a == "-h" {
      help = true
    } else if a == "--json" {
      // Output is always machine-parseable; accept the flag for compatibility.
      ()
    } else if a == "--mode" {
      if i + 1 >= n {
        return Err("--mode requires a value")
      }
      mode = argv[i + 1]
      i = i + 1
    } else if a == "--fixture" {
      if i + 1 >= n {
        return Err("--fixture requires a value")
      }
      fixture = argv[i + 1]
      i = i + 1
    } else if a == "--replay-file" {
      if i + 1 >= n {
        return Err("--replay-file requires a value")
      }
      replay_file = Some(argv[i + 1])
      i = i + 1
    } else if a == "--runs" {
      if i + 1 >= n {
        return Err("--runs requires a value")
      }
      runs = match int_of_string(argv[i + 1]) {
        Some(value) => value
        None => return Err("--runs requires an integer")
      }
      if runs < 1 || runs > 100 {
        return Err("--runs must be in [1, 100]")
      }
      i = i + 1
    } else {
      return Err("unknown argument: " + a)
    }
    i = i + 1
  }
  if mode != "run" &&
    mode != "record" &&
    mode != "replay" &&
    mode != "rubric" &&
    mode != "support" &&
    mode != "localization" {
    return Err("unknown mode: " + mode)
  }
  if mode == "replay" {
    match replay_file {
      Some(_) => ()
      None => return Err("--mode replay requires --replay-file")
    }
  }
  let resolved_fixture = if fixture.length() == 0 {
    default_fixture_for_mode(mode)
  } else {
    fixture
  }
  Ok(Args::{ mode, fixture: resolved_fixture, replay_file, runs, help, })
}

///|
/// Parse a non-negative decimal integer without relying on any environment or
/// locale state. Used only for the `--runs` CLI option.
fn int_of_string(text : String) -> Int32? {
  if text.length() == 0 {
    return None
  }
  let mut value = 0
  for c in text {
    if c < '0' || c > '9' {
      return None
    }
    if value > 1000 {
      return None
    }
    value = value * 10 + (c.to_int() - '0'.to_int())
  }
  Some(value)
}

// Print the machine-parseable error object to stderr and exit non-zero. Generic
// return type so it can be used in any expression position (it never returns).

///|
fn[T] fail(e : EvalError) -> T {
  eprintln(e.to_json())
  @env.exit(1)
}

///|
fn[T] fail_judge(e : JudgeError) -> T {
  eprintln(e.to_json())
  @env.exit(1)
}

///|
async fn main {
  let argv = @env.args()
  let args = match parse_args(argv) {
    Ok(a) => a
    Err(msg) => {
      eprintln("error: " + msg)
      print_usage()
      @env.exit(2)
    }
  }
  if args.help {
    print_usage()
    return
  }
  if args.mode == "run" {
    match assess_fixture(args.fixture) {
      Ok(report) => println(report.to_json())
      Err(e) => fail(e)
    }
  } else if args.mode == "record" {
    match make_exchanges() {
      Ok(exchanges) => println(exchanges_to_json(exchanges))
      Err(e) => fail(e)
    }
  } else if args.mode == "replay" {
    let path : String = match args.replay_file {
      Some(p) => p
      None => fail(RecordingFile("--mode replay requires --replay-file"))
    }
    let text = @fs.read_text(path) catch {
      _ => fail(RecordingFile("cannot read recording file: " + path))
    }
    let exchanges = match parse_recording(text) {
      Ok(x) => x
      Err(e) => fail(e)
    }
    match assess_replay(exchanges) {
      Ok(report) => println(report.to_json())
      Err(e) => fail(e)
    }
  } else if args.mode == "rubric" {
    let config = default_rubric_judge_config()
    let fixture = match rubric_fixture(args.fixture) {
      Ok(value) => value
      Err(e) => fail_judge(e)
    }
    let provider = @spi.RecordingModelProvider::make(
      model_caps(),
      rubric_fixture_script(fixture, args.runs),
    )
    match
      run_rubric_with_provider(
        fixture,
        builtin_rubric(),
        config,
        args.runs,
        provider,
        JudgeCache::make(),
      ) {
      Ok(report) => println(report.to_json())
      Err(e) => fail_judge(e)
    }
  } else if args.mode == "support" {
    match assess_support(args.fixture) {
      Ok(report) => println(report.to_json())
      Err(e) => fail_judge(e)
    }
  } else {
    match assess_localization(args.fixture) {
      Ok(report) => println(report.to_json())
      Err(e) => fail_judge(e)
    }
  }
}
