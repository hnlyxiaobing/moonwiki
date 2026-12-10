// Shared offline fixtures for the platform/git blackbox test package.

///|
/// One scripted command response. `expect` is a substring the recorded command
/// line must contain (so a wrong plumbing call fails loudly).
struct ScriptStep {
  expect : String
  stdout : String
  stderr : String
  exit_code : Int32
  stdout_truncated : Bool
  on_call : (() -> Unit)?
}

///|
fn step(expect : String, stdout : String) -> ScriptStep {
  ScriptStep::{
    expect,
    stdout,
    stderr: "",
    exit_code: 0,
    stdout_truncated: false,
    on_call: None,
  }
}

///|
fn fail_step(expect : String, stderr : String, exit_code : Int32) -> ScriptStep {
  ScriptStep::{
    expect,
    stdout: "",
    stderr,
    exit_code,
    stdout_truncated: false,
    on_call: None,
  }
}

///|
fn truncated_step(expect : String, stdout : String) -> ScriptStep {
  ScriptStep::{
    expect,
    stdout,
    stderr: "",
    exit_code: 0,
    stdout_truncated: true,
    on_call: None,
  }
}

///|
fn cancelling_step(
  expect : String,
  stdout : String,
  cancel : @spi.FakeCancellationToken,
) -> ScriptStep {
  ScriptStep::{
    expect,
    stdout,
    stderr: "",
    exit_code: 0,
    stdout_truncated: false,
    on_call: Some(fn() { cancel.cancel() }),
  }
}

///|
fn join_command(command : @git.GitCommand) -> String {
  let mut out = command.program()
  for a in command.args() {
    out = out + " " + a
  }
  out
}

///|
/// Build a scripted runner plus the recorded command lines.
fn scripted(steps : Array[ScriptStep]) -> (@git.GitRunner, Array[String]) {
  let calls : Array[String] = []
  let cursor : Array[Int32] = [0]
  let runner = @git.GitRunner::make(fn(command) {
    let line = join_command(command)
    calls.push(line)
    if cursor[0] >= steps.length() {
      return Err(@spi.Provider("unexpected command: " + line))
    }
    let s = steps[cursor[0]]
    cursor[0] = cursor[0] + 1
    if !line.contains(s.expect) {
      return Err(
        @spi.Provider(
          "command mismatch: expected `" + s.expect + "`, got `" + line + "`",
        ),
      )
    }
    match s.on_call {
      Some(f) => f()
      None => ()
    }
    Ok(
      @git.GitCommandOutput::make(
        s.exit_code,
        @encoding/utf8.encode(s.stdout),
        @encoding/utf8.encode(s.stderr),
        s.stdout_truncated,
      ),
    )
  })
  (runner, calls)
}

///|
fn scripted_access(
  steps : Array[ScriptStep],
) -> (@git.GitCliAccess, Array[String]) {
  let (runner, calls) = scripted(steps)
  (@git.GitCliAccess::make(runner), calls)
}

///|
fn local_source(path : String, subdir : String) -> @spi.Source {
  match @spi.Source::make_local(path, subdir) {
    Ok(s) => s
    Err(e) => abort("local source fixture: " + e.message())
  }
}

///|
fn policy(
  includes : Array[String],
  exclude : Array[String],
  max_files : Int32,
  max_bytes : Int32,
) -> @spi.InventoryPolicy {
  match @spi.InventoryPolicy::make(includes, exclude, max_files, max_bytes) {
    Ok(p) => p
    Err(e) => abort("policy fixture: " + e.message())
  }
}

///|
fn allow_all() -> @spi.InventoryPolicy {
  policy([], [], 100, 1000000)
}

///|
/// A fresh, uncancelled token.
fn token() -> @spi.FakeCancellationToken {
  @spi.FakeCancellationToken::make()
}

///|
fn prepare_ok(
  access : @git.GitCliAccess,
  source : @spi.Source,
  pol : @spi.InventoryPolicy,
) -> @spi.SnapshotHandle {
  match access.prepare(source, pol, token()) {
    Ok(h) => h
    Err(e) => abort("prepare fixture: " + e.message())
  }
}

///|
/// Collect every manifest entry in pull order (batch size 2 exercises batching).
fn manifest_entries(stream : @spi.ManifestStream) -> Array[@spi.FileMetadata] {
  let out : Array[@spi.FileMetadata] = []
  let mut done = false
  while !done {
    match stream.next_batch(2) {
      Ok(batch) =>
        if batch.length() == 0 {
          done = true
        } else {
          for item in batch {
            out.push(item)
          }
        }
      Err(e) => abort("manifest pull: " + e.message())
    }
  }
  out
}

///|
fn manifest_paths(stream : @spi.ManifestStream) -> Array[String] {
  let items = manifest_entries(stream)
  let paths : Array[String] = []
  for item in items {
    paths.push(item.entry().path().to_string())
  }
  paths
}

///|
fn tree_line(
  mode : String,
  oid : String,
  size : String,
  path : String,
) -> String {
  let kind = if mode == "160000" { "commit" } else { "blob" }
  mode + " " + kind + " " + oid + " " + size + "\t" + path + "\u{0}"
}

///|
/// Standard fixture tree: 3 regular blobs, 1 symlink, 1 submodule.
fn standard_tree() -> String {
  tree_line("100644", "h-readme", "5", "README.md") +
  tree_line("100644", "h-a", "10", "src/a.mbt") +
  tree_line("100644", "h-b", "1", "docs/b.md") +
  tree_line("120000", "h-link", "5", "link.txt") +
  tree_line("160000", "h-sub", "-", "vendor/lib")
}

///|
/// Script steps for one successful prepare of the standard tree.
fn prepare_steps(commit : String) -> Array[ScriptStep] {
  [
    step("rev-parse --verify HEAD^{commit}", commit + "\n"),
    step("ls-tree -r -l -z --full-tree", standard_tree()),
  ]
}

///|
/// One prepared adapter over the standard tree plus its handle and calls.
fn prepared_fixture() -> (@git.GitCliAccess, @spi.SnapshotHandle, Array[String]) {
  let steps = prepare_steps("commit-1")
  let (access, calls) = scripted_access(steps)
  let handle = prepare_ok(access, local_source("repo", ""), allow_all())
  (access, handle, calls)
}
