// Command execution: translate a parsed Command into a Session facade call and
// a classified CliOutcome. This layer owns NO business rules -- it only builds
// DTOs from parsed flags (through the @session re-export wall), drives the
// Session facade, and formats human-readable output. Exit-code translation is
// delegated to exit_codes.mbt (the sole owner of that mapping).

///|
/// Output sink abstraction so the command runner is testable: main wires the
/// real stdout/stderr, tests capture into arrays. In --json mode (M2) `out`
/// carries ONLY NDJSON lines; `err` carries every diagnostic.
pub struct Stdio {
  out : (String) -> Unit
  err : (String) -> Unit
}

///|
fn Stdio::out(self : Stdio, s : String) -> Unit {
  (self.out)(s)
}

///|
fn Stdio::err(self : Stdio, s : String) -> Unit {
  (self.err)(s)
}

///|
pub fn real_stdio() -> Stdio {
  Stdio::{
    out: fn(s : String) { println(s) },
    err: fn(s : String) { eprintln(s) },
  }
}

///|
/// Capture sink for L0 tests: returns the Stdio plus the two backing arrays so
/// tests can read what was written. (Blackbox tests of an executable package
/// cannot construct Stdio / flags directly, so these builders expose them.)
pub fn capturing_stdio() -> (Stdio, Array[String], Array[String]) {
  let out : Array[String] = []
  let err : Array[String] = []
  let io = Stdio::{
    out: fn(s : String) { out.push(s) },
    err: fn(s : String) { err.push(s) },
  }
  (io, out, err)
}

///|
/// Offline-safe generate flags: dry-run (no file writes, no model call) against
/// a local source. Used by L0 e2e tests.
pub fn dry_generate_flags(source : String) -> GenerateFlags {
  GenerateFlags::{
    source: Some(source),
    out: "wiki",
    lang: "en",
    dry_run: true,
    model: "model-x",
    provider: "provider-x",
    json: false,
    verbose: false,
    allow_partial: false,
    subdir: "",
    max_pages: None,
    max_tokens: None,
    max_cost: None,
    scope: None,
    source_links: None,
  }
}

///|
/// Generate flags with no source -- triggers the arg-error path (exit 2).
pub fn no_source_generate_flags() -> GenerateFlags {
  GenerateFlags::{ ..dry_generate_flags("/tmp/repo"), source: None, }
}

///|
/// Offline-safe update flags (dry-run).
pub fn dry_update_flags(source : String) -> UpdateFlags {
  UpdateFlags::{
    source: Some(source),
    snapshot: None,
    lang: "en",
    dry_run: true,
    model: "model-x",
    provider: "provider-x",
    json: false,
    verbose: false,
    allow_partial: false,
    subdir: "",
  }
}

///|
const CLI_VERSION : String = "0.1.0"

///|
fn make_control() -> @session.RunControl[
  @spi.RecordingProgressSink,
  @spi.FakeCancellationToken,
] {
  @session.RunControl::make(
    @spi.RecordingProgressSink::make(),
    @spi.FakeCancellationToken::make(),
  )
}

///|
fn is_remote(root : String) -> Bool {
  root.has_prefix("http://") ||
  root.has_prefix("https://") ||
  root.has_prefix("git@") ||
  root.has_prefix("ssh://")
}

///|
fn build_source(
  root : String,
  subdir : String,
) -> Result[@spi.Source, CliOutcome] {
  if is_remote(root) {
    match @spi.Source::make_git(root, None, None, None, subdir) {
      Ok(s) => Ok(s)
      Err(e) =>
        Err(
          SessionFailed(
            @session.SessionError::UseCase(@session.UseCaseError::Spi(e)),
          ),
        )
    }
  } else {
    match @session.make_local_source(root, subdir) {
      Ok(s) => Ok(s)
      Err(e) => Err(SessionFailed(e))
    }
  }
}

///|
fn build_inventory_policy() -> Result[@spi.InventoryPolicy, CliOutcome] {
  // product-spec §6.5 defaults: max_files 50000, max_size 1 GiB.
  match @spi.InventoryPolicy::make([], [], 50000, 1_073_741_824) {
    Ok(p) => Ok(p)
    Err(e) =>
      Err(
        SessionFailed(
          @session.SessionError::UseCase(@session.UseCaseError::Spi(e)),
        ),
      )
  }
}

///|
fn resolve_model(flag : String) -> String {
  if flag.length() > 0 {
    flag
  } else {
    "gpt-4o-mini"
  }
}

///|
fn resolve_provider(flag : String) -> String {
  if flag.length() > 0 {
    flag
  } else {
    "openai-compatible"
  }
}

///|
fn build_generate_options(
  f : GenerateFlags,
  run_id : String,
  generated_at : String,
) -> Result[@session.GenerateOptions, CliOutcome] {
  let root = match f.source {
    Some(s) => s
    None => return Err(ArgError("generate requires a source argument"))
  }
  let source = match build_source(root, f.subdir) {
    Ok(s) => s
    Err(c) => return Err(c)
  }
  let policy = match build_inventory_policy() {
    Ok(p) => p
    Err(c) => return Err(c)
  }
  let base = @session.GenerateOptions::default(
    run_id,
    source,
    policy,
    resolve_model(f.model),
    resolve_provider(f.provider),
    f.lang,
    generated_at,
  )
  Ok(@session.GenerateOptions::{ ..base, dry_run: f.dry_run, })
}

///|
fn print_warnings(warnings : Array[String], io : Stdio) -> Unit {
  for w in warnings {
    io.err("warning: " + w)
  }
}

///|
fn print_generate_summary(report : @session.GenerateReport, io : Stdio) -> Unit {
  let mut acc : Int32 = 0
  for p in report.pages {
    if p.success {
      acc = acc + 1
    }
  }
  let fail = report.pages.length() - acc
  io.out("run_id: " + report.run_id)
  io.out(
    "pages: " + acc.to_string() + " accepted, " + fail.to_string() + " failed",
  )
  io.out("chunks_built: " + report.chunks_built.to_string())
  io.out("partial: " + report.partial.to_string())
  if report.committed_tokens > 0L {
    io.out(
      "tokens: " +
      report.committed_tokens.to_string() +
      " cost_cents: " +
      report.committed_cost_cents.to_string(),
    )
  }
  print_warnings(report.warnings, io)
}

///|
fn print_update_summary(report : @session.UpdateReport, io : Stdio) -> Unit {
  let mut acc : Int32 = 0
  for p in report.regenerated {
    if p.success {
      acc = acc + 1
    }
  }
  io.out("run_id: " + report.run_id)
  io.out("regenerated: " + acc.to_string() + " succeeded")
  io.out("carried_forward: " + report.carried_forward.to_string())
  io.out("chunks_built: " + report.chunks_built.to_string())
  io.out("partial: " + report.partial.to_string())
  io.out("no_change: " + report.no_change.to_string())
  print_warnings(report.warnings, io)
}

///|
fn report_outcome(c : CliOutcome, io : Stdio) -> Unit {
  match c {
    ArgError(msg) => io.err("error: " + msg)
    SessionFailed(e) => io.err("error: " + e.message())
    _ => ()
  }
}

///|
/// Drive `generate` against an injected session. Generic so L0 tests can supply
/// offline fakes; main supplies the default session via run_generate_defaulted.
pub fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] run_generate(
  f : GenerateFlags,
  session : @session.Session[G, M, E],
  io : Stdio,
) -> CliOutcome {
  let opts = match
    build_generate_options(f, "moonwiki-cli", "1970-01-01T00:00:00Z") {
    Ok(o) => o
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  match session.generate(opts, make_control()) {
    Ok(report) => {
      print_generate_summary(report, io)
      classify_generate_outcome(
        report.partial,
        report.warnings,
        report.plan.pages.length(),
        report.plan.included_count,
        f.allow_partial,
      )
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}

///|
/// Drive `update`. The frozen v2 contract exposes no previous-state loader, so
/// the baseline snapshot is obtained from a zero-model `rebuild_index` over the
/// same source; true incremental update from persisted state is a documented
/// deviation pending a contract addition (report.md).
pub fn[G : @spi.GitAccess, M : @spi.ModelProvider, E] run_update(
  f : UpdateFlags,
  session : @session.Session[G, M, E],
  io : Stdio,
) -> CliOutcome {
  let base = match
    build_generate_options(
      generate_flags_of_update(f),
      "moonwiki-cli",
      "1970-01-01T00:00:00Z",
    ) {
    Ok(o) => o
    Err(c) => {
      report_outcome(c, io)
      return c
    }
  }
  let idx_opts = @session.IndexOptions::{
    run_id: "moonwiki-cli",
    source: base.source,
    inventory_policy: base.inventory_policy,
  }
  let prev_snapshot = match session.rebuild_index(idx_opts, make_control()) {
    Ok(r) => r.snapshot
    Err(e) => {
      io.err("error: " + e.message())
      return SessionFailed(e)
    }
  }
  let opts = @session.UpdateOptions::make(base, prev_snapshot, [])
  match session.update(opts, make_control()) {
    Ok(report) => {
      print_update_summary(report, io)
      classify_generate_outcome(
        report.partial,
        report.warnings,
        report.plan.pages.length(),
        report.plan.included_count,
        f.allow_partial,
      )
    }
    Err(e) => {
      io.err("error: " + e.message())
      SessionFailed(e)
    }
  }
}

///|
fn generate_flags_of_update(f : UpdateFlags) -> GenerateFlags {
  GenerateFlags::{
    source: f.source,
    out: "wiki",
    lang: f.lang,
    dry_run: f.dry_run,
    model: f.model,
    provider: f.provider,
    json: f.json,
    verbose: f.verbose,
    allow_partial: f.allow_partial,
    subdir: f.subdir,
    max_pages: None,
    max_tokens: None,
    max_cost: None,
    scope: None,
    source_links: None,
  }
}

// --- main-path helpers: open the default (local, offline) session and run ---
//
// The default session's concrete type names platform provider types
// (GitCliAccess / Recording*Provider) that cli must not import. The type is
// therefore inferred on a local `let` binding (no top-level return annotation
// needed); the generic runners close over whatever it resolves to.

///|
fn[G, M, E] close_session(session : @session.Session[G, M, E]) -> Unit {
  let _ = session.close()
}

///|
fn require_source(flag : String?, io : Stdio) -> String? {
  match flag {
    Some(s) => Some(s)
    None => {
      io.err("error: command requires a source argument")
      None
    }
  }
}

///|
pub fn run_generate_defaulted(f : GenerateFlags, io : Stdio) -> Int32 {
  match require_source(f.source, io) {
    None => exit_code_of(ArgError("missing source"))
    Some(_) => {
      let session = @session.Session::open_default(
        "gpt-4o-mini",
        "openai-compatible",
        f.lang,
      )
      let outcome = run_generate(f, session, io)
      close_session(session)
      exit_code_of(outcome)
    }
  }
}

///|
pub fn run_update_defaulted(f : UpdateFlags, io : Stdio) -> Int32 {
  match require_source(f.source, io) {
    None => exit_code_of(ArgError("missing source"))
    Some(_) => {
      let session = @session.Session::open_default(
        "gpt-4o-mini",
        "openai-compatible",
        f.lang,
      )
      let outcome = run_update(f, session, io)
      close_session(session)
      exit_code_of(outcome)
    }
  }
}

///|
pub fn print_version(io : Stdio) -> Unit {
  io.out("moonwiki " + CLI_VERSION)
}

///|
pub fn print_usage(io : Stdio) -> Unit {
  io.err("moonwiki " + CLI_VERSION + " -- offline wiki generator (M1 skeleton)")
  io.err("")
  io.err("USAGE:")
  io.err("  moonwiki <command> [flags] [source]")
  io.err("")
  io.err("COMMANDS:")
  io.err("  generate <source>   generate a wiki from a source repo")
  io.err("  update <source>     incrementally update an existing wiki")
  io.err("  version             print version and exit")
  io.err("  help                show this help and exit")
  io.err("")
  io.err("FLAGS (generate/update):")
  io.err("  --out <dir>         output directory (default: wiki)")
  io.err("  --lang <zh|en>      language (default: zh)")
  io.err("  --dry-run           do not write files")
  io.err("  --allow-partial     allow a partial/scope-contracted run")
  io.err("  --subdir <path>     subdirectory inside the source")
  io.err("  --model, --provider override model/provider")
  io.err("  --json              machine-parseable NDJSON output (M2)")
  io.err("")
  io.err(
    "EXIT CODES (product-spec §6.4): 0 ok | 2 arg/config | 3 repo access |",
  )
  io.err(
    "  4 scope contracted | 5 budget cap | 6 validation | 7 model | 8 internal",
  )
}
