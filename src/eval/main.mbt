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
  fixture_file : String?
  replay_file : String?
  runs : Int32
  help : Bool
  /// Manual L3 live-judge mode: constructs a REAL provider. Never used by the
  /// offline fixtures, the L0 tests or CI; requires explicit flags.
  live : Bool
  provider : String
  model : String
  base_url : String
  /// Environment variable NAME that holds the credential (never the value).
  token_env : String
  timeout_ms : Int32
  /// Hard judge token budget for `--live` (must be > 0 with `--live`).
  max_tokens : Int64
  index_dir : String
  qrels_file : String
  markdown : Bool
  bm25_profile : String
}

///|
fn print_usage() -> Unit {
  eprintln("moonwiki-eval: offline Recording/Replay and L3 evaluator")
  eprintln("")
  eprintln("USAGE:")
  eprintln(
    "  moonwiki-eval [--mode run|record|replay|rubric|support|localization|bench] [--fixture NAME] [--replay-file PATH] [--runs N] [--json]",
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
  eprintln(
    "  bench         L4 offline benchmark: fixed metrics + quality thresholds (exit 1 on violation)",
  )
  eprintln(
    "  perf          offline zero-model phase profiler (--fixture <repo-path>)",
  )
  eprintln(
    "  deterministic-shadow  offline deterministic block compiler shadow summary (--fixture <repo-path>)",
  )
  eprintln(
    "  generator-ab  offline fake A/B/C + cache-reuse + slot-ablation summary",
  )
  eprintln(
    "  bm25-qrels  offline BM25 qrels relevance baseline (ADR-044, --index-dir / --qrels-file / --markdown)",
  )
  eprintln("")
  eprintln("OPTIONS:")
  eprintln("  --fixture NAME      fixture name (default depends on mode)")
  eprintln(
    "  --fixture-file PATH real-page fixture JSON (requires --live with --mode rubric|support)",
  )
  eprintln(
    "  --replay-file PATH  recording JSON to replay (required for --mode replay)",
  )
  eprintln(
    "  --runs N            judge repetitions per page for --mode rubric (default: 3)",
  )
  eprintln(
    "  --live              manual L3 only: judge with a REAL provider (offline tests/CI never use it)",
  )
  eprintln(
    "  --provider NAME     live provider kind (default: openai-compatible)",
  )
  eprintln("  --model NAME        live judge model (required with --live)")
  eprintln(
    "  --base-url URL      live provider base URL (required with --live)",
  )
  eprintln(
    "  --token-env NAME    env var NAME holding the credential (never the value)",
  )
  eprintln(
    "  --timeout-ms N      live request timeout in ms (default: 300000; connect/TLS 15000)",
  )
  eprintln(
    "  --max-tokens N      hard judge token cap including failed/unknown attempts (required with --live)",
  )
  eprintln(
    "  --index-dir DIR     BM25 index dir for --mode bm25-qrels (default: .moonwiki/index/bm25)",
  )
  eprintln(
    "  --qrels-file PATH   qrels JSON for --mode bm25-qrels (default: benchmarks/bm25_qrels.json)",
  )
  eprintln(
    "  --bm25-profile baseline|path-code  BM25 ranking profile for --mode bm25-qrels (default: baseline)",
  )
  eprintln("  --markdown          emit Markdown summary for --mode bm25-qrels")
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
  let mut fixture_file : String? = None
  let mut replay_file : String? = None
  let mut runs = default_rubric_runs()
  let mut help = false
  let mut live = false
  let mut provider = "openai-compatible"
  let mut model = ""
  let mut base_url = ""
  let mut token_env = ""
  let mut timeout_ms = 0
  let mut max_tokens : Int64 = 0L
  let mut index_dir = ".moonwiki/index/bm25"
  let mut qrels_file = "benchmarks/bm25_qrels.json"
  let mut markdown = false
  let mut bm25_profile = "baseline"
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
    } else if a == "--fixture-file" {
      if i + 1 >= n {
        return Err("--fixture-file requires a value")
      }
      fixture_file = Some(argv[i + 1])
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
    } else if a == "--live" {
      live = true
    } else if a == "--provider" {
      if i + 1 >= n {
        return Err("--provider requires a value")
      }
      provider = argv[i + 1]
      i = i + 1
    } else if a == "--model" {
      if i + 1 >= n {
        return Err("--model requires a value")
      }
      model = argv[i + 1]
      i = i + 1
    } else if a == "--base-url" {
      if i + 1 >= n {
        return Err("--base-url requires a value")
      }
      base_url = argv[i + 1]
      i = i + 1
    } else if a == "--token-env" {
      if i + 1 >= n {
        return Err("--token-env requires a value")
      }
      token_env = argv[i + 1]
      i = i + 1
    } else if a == "--timeout-ms" {
      if i + 1 >= n {
        return Err("--timeout-ms requires a value")
      }
      timeout_ms = match int_of_string(argv[i + 1]) {
        Some(value) => value
        None => return Err("--timeout-ms requires an integer")
      }
      if timeout_ms < 1 || timeout_ms > 3600000 {
        return Err("--timeout-ms must be in [1, 3600000]")
      }
      i = i + 1
    } else if a == "--max-tokens" {
      if i + 1 >= n {
        return Err("--max-tokens requires a value")
      }
      max_tokens = match int_of_string(argv[i + 1]) {
        Some(value) => value.to_int64()
        None => return Err("--max-tokens requires a positive integer")
      }
      i = i + 1
    } else if a == "--index-dir" {
      if i + 1 >= n {
        return Err("--index-dir requires a value")
      }
      index_dir = argv[i + 1]
      i = i + 1
    } else if a == "--qrels-file" {
      if i + 1 >= n {
        return Err("--qrels-file requires a value")
      }
      qrels_file = argv[i + 1]
      i = i + 1
    } else if a == "--bm25-profile" {
      if i + 1 >= n {
        return Err("--bm25-profile requires a value")
      }
      bm25_profile = argv[i + 1]
      i = i + 1
    } else if a == "--markdown" {
      markdown = true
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
    mode != "localization" &&
    mode != "bench" &&
    mode != "perf" &&
    mode != "deterministic-shadow" &&
    mode != "generator-ab" &&
    mode != "bm25-qrels" {
    return Err("unknown mode: " + mode)
  }
  if markdown && mode != "bm25-qrels" {
    return Err("--markdown is only supported with --mode bm25-qrels")
  }
  if bm25_profile != "baseline" && bm25_profile != "path-code" {
    return Err("--bm25-profile must be baseline or path-code")
  }
  if mode != "bm25-qrels" && bm25_profile != "baseline" {
    return Err("--bm25-profile is only supported with --mode bm25-qrels")
  }
  if mode == "replay" {
    match replay_file {
      Some(_) => ()
      None => return Err("--mode replay requires --replay-file")
    }
  }
  if live {
    if mode != "rubric" && mode != "support" {
      return Err("--live is only supported with --mode rubric|support")
    }
    if model.length() == 0 {
      return Err("--live requires --model")
    }
    if base_url.length() == 0 {
      return Err("--live requires --base-url")
    }
    if max_tokens <= 0L {
      return Err("--live requires --max-tokens > 0 (hard judge token budget)")
    }
  }
  match fixture_file {
    Some(path) => {
      if mode != "rubric" && mode != "support" {
        return Err(
          "--fixture-file is only supported with --mode rubric|support",
        )
      }
      if !live {
        return Err("--fixture-file requires --live")
      }
      if path.length() == 0 {
        return Err("--fixture-file requires a non-empty path")
      }
    }
    None => ()
  }
  let resolved_fixture = if fixture.length() == 0 {
    default_fixture_for_mode(mode)
  } else {
    fixture
  }
  Ok(Args::{
    mode,
    fixture: resolved_fixture,
    fixture_file,
    replay_file,
    runs,
    help,
    live,
    provider,
    model,
    base_url,
    token_env,
    timeout_ms,
    max_tokens,
    index_dir,
    qrels_file,
    markdown,
    bm25_profile,
  })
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
    if value > 3600000 {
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
fn main {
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
    let text = match read_text_sync(path) {
      Ok(value) => value
      Err(message) => fail(RecordingFile(message))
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
    if args.live {
      let fixture = match args.fixture_file {
        Some(path) =>
          match read_text_sync(path) {
            Ok(text) =>
              match parse_rubric_fixture_json(text) {
                Ok(value) => value
                Err(e) => fail_judge(e)
              }
            Err(message) => fail_judge(InvalidFixture(message))
          }
        None =>
          match rubric_fixture(args.fixture) {
            Ok(value) => value
            Err(e) => fail_judge(e)
          }
      }
      let config = match
        live_judge_config(args.model, rubric_prompt_version()) {
        Ok(value) => value
        Err(message) => fail_judge(InvalidConfig(message))
      }
      let budget = match JudgeBudget::make(args.max_tokens) {
        Ok(value) => value
        Err(e) => fail_judge(e)
      }
      let provider = match live_provider(args) {
        Ok(value) => value
        Err(message) => fail_judge(InvalidConfig(message))
      }
      match
        run_rubric_with_provider(
          fixture,
          builtin_rubric(),
          config,
          args.runs,
          provider,
          JudgeCache::make(),
          budget~,
        ) {
        Ok(report) => println(measured_rubric_report(report, args).to_json())
        Err(e) => fail_judge(e)
      }
    } else {
      let fixture = match rubric_fixture(args.fixture) {
        Ok(value) => value
        Err(e) => fail_judge(e)
      }
      let config = default_rubric_judge_config()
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
    }
  } else if args.mode == "support" {
    if args.live {
      let fixtures : Array[SupportFixture] = match args.fixture_file {
        Some(path) =>
          match read_text_sync(path) {
            Ok(text) =>
              match parse_support_fixtures_json(text) {
                Ok(value) => value
                Err(e) => fail_judge(e)
              }
            Err(message) => fail_judge(InvalidFixture(message))
          }
        None =>
          match support_fixture(args.fixture) {
            Ok(value) => [value]
            Err(e) => fail_judge(e)
          }
      }
      let config_r = live_judge_config(args.model, support_prompt_version())
      let config = match config_r {
        Ok(value) => value
        Err(message) => fail_judge(InvalidConfig(message))
      }
      let budget = match JudgeBudget::make(args.max_tokens) {
        Ok(value) => value
        Err(e) => fail_judge(e)
      }
      let provider = match live_provider(args) {
        Ok(value) => value
        Err(message) => fail_judge(InvalidConfig(message))
      }
      for fixture in fixtures {
        match run_support_with_provider(fixture, config, provider, budget~) {
          Ok(report) => println(measured_support_report(report, args).to_json())
          Err(e) => fail_judge(e)
        }
      }
    } else {
      match assess_support(args.fixture) {
        Ok(report) => println(report.to_json())
        Err(e) => fail_judge(e)
      }
    }
  } else if args.mode == "bench" {
    match run_offline_benchmark() {
      Ok((json, ok)) => {
        println(json)
        if !ok {
          @env.exit(1)
        }
      }
      Err(e) => fail(e)
    }
  } else if args.mode == "perf" {
    let target = if args.fixture == "default" || args.fixture.length() == 0 {
      "."
    } else {
      args.fixture
    }
    match run_perf_profile(target) {
      Ok(report) => println(report)
      Err(e) => fail(e)
    }
  } else if args.mode == "deterministic-shadow" {
    let target = if args.fixture == "default" || args.fixture.length() == 0 {
      "."
    } else {
      args.fixture
    }
    match run_deterministic_shadow(target) {
      Ok(report) => println(report)
      Err(e) => fail(e)
    }
  } else if args.mode == "generator-ab" {
    match run_generator_ab() {
      Ok(report) => println(report)
      Err(e) => fail(e)
    }
  } else if args.mode == "bm25-qrels" {
    let qrels_text = match read_text_sync(args.qrels_file) {
      Ok(text) => text
      Err(message) => {
        eprintln("error: " + message)
        @env.exit(1)
      }
    }
    let names = ["manifest.json", "docs.jsonl", "postings.jsonl"]
    let files : Array[(String, String)] = []
    for name in names {
      match read_text_sync(args.index_dir + "/" + name) {
        Ok(text) => files.push((name, text))
        Err(message) => {
          eprintln("error: " + message)
          @env.exit(1)
        }
      }
    }
    match
      run_bm25_qrels_files_with_profile(files, qrels_text, args.bm25_profile) {
      Ok(report) =>
        if args.markdown {
          println(report.to_markdown())
        } else {
          println(report.to_json())
        }
      Err(message) => {
        eprintln("error: " + message)
        @env.exit(1)
      }
    }
  } else {
    match assess_localization(args.fixture) {
      Ok(report) => println(report.to_json())
      Err(e) => fail_judge(e)
    }
  }
}

// ---------------------------------------------------------------------------
// Manual L3 live-judge plumbing (never used by offline fixtures / tests / CI)
// ---------------------------------------------------------------------------

///|
/// Build the judge config for a real provider model. `revision` is a fixed
/// `live` marker so the fingerprint cannot collide with offline recordings.
fn live_judge_config(
  model : String,
  prompt_version : String,
) -> Result[JudgeConfig, String] {
  match JudgeConfig::make(model, "live", 0.0, prompt_version) {
    Ok(config) => Ok(config)
    Err(e) => Err(e.message())
  }
}

///|
/// Build the real model provider from explicit CLI flags. The credential is
/// read by the api assembly from the environment variable NAMED by
/// `--token-env`; no value ever enters argv, a URL or a report.
fn live_provider(args : Args) -> Result[@session.ModelDispatcher, String] {
  let kind = match @session.ProviderKind::parse(args.provider) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let mut network = @session.NetworkSettings::make(args.base_url)
  if args.timeout_ms > 0 {
    network = network.with_timeout_ms(args.timeout_ms)
  }
  let mut settings = @session.ProviderSettings::make(kind, args.model, network)
  if args.token_env.length() > 0 {
    settings = settings.with_token_env(args.token_env)
  }
  match @session.ModelDispatcher::make(settings) {
    Ok(value) => Ok(value)
    Err(e) => Err(e.message())
  }
}

///|
/// Relabel a live-measured rubric report: the offline-calibration status must
/// never be claimed for a real measurement (and vice versa).
fn measured_rubric_report(report : RubricReport, args : Args) -> RubricReport {
  RubricReport::{
    ..report,
    status: "measured_live",
    notes: [
      "manual live measurement: the judge is a real provider over fixture pages; no offline calibration claim is made",
      "live judge: provider=" + args.provider + " model=" + args.model,
      "baseline comparison is unverified; publicly published competitor numbers are single runs and are not treated as an industry average",
    ],
  }
}

///|
/// Relabel a live-measured assertion-support report.
fn measured_support_report(
  report : SupportReport,
  args : Args,
) -> SupportReport {
  SupportReport::{
    ..report,
    status: "measured_live",
    notes: [
      "manual live measurement: the support judge is a real provider over fixture pages; no offline calibration claim is made",
      "live judge: provider=" + args.provider + " model=" + args.model,
      "assertion support is reported independently from reference localization; the two rates are never combined",
    ],
  }
}
