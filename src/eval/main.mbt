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
  help : Bool
}

///|
fn print_usage() -> Unit {
  eprintln("moonwiki-eval: offline Recording/Replay evaluator")
  eprintln("")
  eprintln("USAGE:")
  eprintln(
    "  moonwiki-eval [--mode run|record|replay] [--fixture NAME] [--replay-file PATH] [--json]",
  )
  eprintln("  moonwiki-eval --help")
  eprintln("")
  eprintln("MODES:")
  eprintln(
    "  run     (default) assess an offline fixture: record + replay + determinism",
  )
  eprintln(
    "  record  run the fixture and print the recording JSON array to stdout",
  )
  eprintln(
    "  replay  load --replay-file and verify every pipeline request hits it",
  )
  eprintln("")
  eprintln("OPTIONS:")
  eprintln("  --fixture NAME      fixture name (default: default)")
  eprintln(
    "  --replay-file PATH  recording JSON to replay (required for --mode replay)",
  )
  eprintln(
    "  --json              emit machine-parseable output (always on for reports)",
  )
  eprintln("  --help              show this help and exit 0")
}

///|
fn parse_args(argv : Array[String]) -> Result[Args, String] {
  // Accumulate into local mutable bindings; MoonBit struct fields are immutable
  // by default, so we build the Args record at the end.
  let mut mode = "run"
  let mut fixture = "default"
  let mut replay_file : String? = None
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
    } else {
      return Err("unknown argument: " + a)
    }
    i = i + 1
  }
  if mode != "run" && mode != "record" && mode != "replay" {
    return Err("unknown mode: " + mode)
  }
  if mode == "replay" {
    match replay_file {
      Some(_) => ()
      None => return Err("--mode replay requires --replay-file")
    }
  }
  Ok(Args::{ mode, fixture, replay_file, help, })
}

// Print the machine-parseable error object to stderr and exit non-zero. Generic
// return type so it can be used in any expression position (it never returns).

///|
fn[T] fail(e : EvalError) -> T {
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
  } else {
    // replay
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
  }
}
