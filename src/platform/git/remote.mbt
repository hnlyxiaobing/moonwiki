///|
/// Remote `prepare` for the platform/git adapter (architecture §9.2).
///
/// The remote path is deliberately narrow:
///
/// 1. validate the `Source` selector and URL against the protocol whitelist;
/// 2. derive a per-repository bare cache under the user OS cache directory
///    (`platform/local`'s `UserDirs`), never inside the analyzed repository;
/// 3. `git clone --bare` into a private temporary directory and atomically move
///    it into place, or `git fetch` into an existing, re-validated cache;
/// 4. enforce the cache caps, quarantine the cache on failure, and resolve the
///    requested branch / tag / commit with plumbing;
/// 5. publish the snapshot through the shared `ls-tree` path, so remote and
///    local snapshots have the same shape.
///
/// Every git child gets a hardened environment (`git_remote_environment_policy`)
/// plus explicit askpass/proxy/CA/protocol values, a wall-clock cap and
/// process-tree termination. Credentials only travel in the child environment;
/// child diagnostics are scrubbed of configured secrets before surfacing.
///
/// No retry happens here: a failed fetch/clone is returned once (an explicit
/// commit resolution may issue one extra *distinct* fetch, which is a
/// resolution step, not a retry of the failed operation).

// ---------------------------------------------------------------------------
// Revision selection
// ---------------------------------------------------------------------------

///|
/// The revision a remote prepare targets.
priv enum RemoteRevision {
  Default
  Branch(String)
  Tag(String)
  Commit(String)
}

///|
/// Validate the `Source` selector: at most one of branch/tag/commit, each a
/// bounded, control-free, option-injection-free git ref fragment.
fn select_remote_revision(
  source : @spi.Source,
) -> Result[RemoteRevision, @spi.SpiError] {
  let branch = source.branch()
  let tag = source.tag()
  let commit = source.commit()
  let mut selected = 0
  match branch {
    Some(_) => selected = selected + 1
    None => ()
  }
  match tag {
    Some(_) => selected = selected + 1
    None => ()
  }
  match commit {
    Some(_) => selected = selected + 1
    None => ()
  }
  if selected > 1 {
    return Err(
      @spi.InvalidSource("at most one of branch / tag / commit may be set"),
    )
  }
  match branch {
    Some(value) => {
      match validate_revision_text("branch", value) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      Ok(Branch(value))
    }
    None =>
      match tag {
        Some(value) => {
          match validate_revision_text("tag", value) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          Ok(Tag(value))
        }
        None =>
          match commit {
            Some(value) => {
              match validate_revision_text("commit", value) {
                Ok(_) => ()
                Err(e) => return Err(e)
              }
              Ok(Commit(value))
            }
            None => Ok(Default)
          }
      }
  }
}

///|
/// Validate a branch / tag / commit selector. Rejects empty, over-long,
/// whitespace / control-bearing values and the characters that give
/// `rev-parse` a different meaning (`~ ^ : ? * [ \`), plus a leading `-` so the
/// value can never be mistaken for an option.
fn validate_revision_text(
  kind : String,
  value : String,
) -> Result[Unit, @spi.SpiError] {
  if value.length() == 0 {
    return Err(@spi.InvalidArgument(kind + " is empty"))
  }
  if value.length() > 255 {
    return Err(@spi.InvalidArgument(kind + " is longer than 255 characters"))
  }
  if has_control_or_nul(value) {
    return Err(@spi.InvalidArgument(kind + " contains a control character"))
  }
  let mut i = 0
  while i < value.length() {
    let c = value.at(i).to_int()
    if c <= 32 || c == 127 {
      return Err(@spi.InvalidArgument(kind + " contains whitespace"))
    }
    if c == 126 ||
      c == 94 ||
      c == 58 ||
      c == 63 ||
      c == 42 ||
      c == 91 ||
      c == 92 {
      return Err(
        @spi.InvalidArgument(
          kind + " contains a reserved git revision character",
        ),
      )
    }
    i = i + 1
  }
  if value.at(0) == '-' {
    return Err(@spi.InvalidArgument(kind + " must not start with '-'"))
  }
  if value.contains("..") {
    return Err(@spi.InvalidArgument(kind + " must not contain '..'"))
  }
  if kind != "commit" && value.has_suffix(".lock") {
    return Err(@spi.InvalidArgument(kind + " must not end with '.lock'"))
  }
  Ok(())
}

// ---------------------------------------------------------------------------
// Command helpers
// ---------------------------------------------------------------------------

///|
/// Build one remote git command: explicit environment policy, explicit limits,
/// no shell.
fn remote_git_command(
  args : Array[String],
  env : GitEnvPolicy,
  limits : GitCommandLimits,
) -> Result[GitCommand, @spi.SpiError] {
  match GitCommand::with_environment("git", args, "", env) {
    Ok(command) => Ok(command.with_limits(limits))
    Err(e) => Err(e)
  }
}

///|
/// Run one remote git command and normalize the two execution-level failures:
/// a wall-clock timeout is a classified `TimedOut` (with the cap in the
/// message), and a stderr truncation is a classified `LimitExceeded`. Exit-code
/// interpretation is left to the caller.
fn run_remote_git(
  self : GitCliAccess,
  args : Array[String],
  env : GitEnvPolicy,
  limits : GitCommandLimits,
  operation : String,
) -> Result[GitCommandOutput, @spi.SpiError] {
  let command = match remote_git_command(args, env, limits) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  match self.runner.run(command) {
    Ok(output) =>
      if output.timed_out() {
        Err(
          make_remote_failure(
            TimedOut,
            operation +
            " exceeded the wall-clock limit of " +
            limits.timeout_ms().to_string() +
            " ms",
          ),
        )
      } else {
        Ok(output)
      }
    Err(e) =>
      if e.message().contains("exceeded the capture limit") {
        Err(make_remote_failure(LimitExceeded, operation + ": " + e.message()))
      } else {
        Err(e)
      }
  }
}

///|
/// Classify a git child's stderr into a remote failure class.
fn classify_git_stderr(stderr : String) -> RemoteFailure {
  let text = stderr.to_lower()
  if text.contains("timed out") || text.contains("timeout") {
    TimedOut
  } else if text.contains("authentication failed") ||
    text.contains("could not read username") ||
    text.contains("could not read password") ||
    text.contains("invalid username or password") ||
    text.contains("permission denied") ||
    text.contains("access denied") ||
    text.contains("terminal prompts disabled") ||
    text.contains("401") ||
    text.contains("403") {
    AuthenticationFailed
  } else if text.contains("repository not found") ||
    text.contains("does not appear to be a git repository") ||
    text.contains("couldn't find remote ref") ||
    text.contains("no such file or directory") ||
    text.contains("404") ||
    text.contains("not found") {
    RepositoryNotFound
  } else if text.contains("could not resolve host") ||
    text.contains("connection refused") ||
    text.contains("connection timed out") ||
    text.contains("network is unreachable") ||
    text.contains("failed to connect") ||
    text.contains("unable to access") ||
    text.contains("proxy") ||
    text.contains("ssl certificate") ||
    text.contains("certificate") ||
    text.contains("tls") {
    NetworkUnreachable
  } else if text.contains("not allowed") || text.contains("protocol") {
    ProtocolRejected
  } else {
    Other
  }
}

///|
/// Build a classified failure for a failed git child, scrubbing every
/// configured secret from the (bounded, flattened) stderr before it is stored
/// in the error message.
fn remote_command_failure(
  operation : String,
  output : GitCommandOutput,
  secrets : Array[String],
) -> @spi.SpiError {
  let stderr = match output.stderr_text() {
    Ok(text) => text
    Err(_) => ""
  }
  let kind = classify_git_stderr(stderr)
  let detail = scrub_secrets(redact_userinfo(stderr), secrets)
  if detail.trim().length() == 0 {
    make_remote_failure(
      kind,
      operation + " failed with exit code " + output.exit_code().to_string(),
    )
  } else {
    make_remote_failure(kind, operation + " failed: " + detail)
  }
}

// ---------------------------------------------------------------------------
// Cache management
// ---------------------------------------------------------------------------

///|
/// Allocate a private per-invocation slot (run directory + clone temp path)
/// avoiding collisions with leftovers from a crashed earlier run.
fn allocate_remote_slot(
  self : GitCliAccess,
  cache_root : String,
) -> (String, String) {
  let mut slot = self.remote_counter[0] + 1
  self.remote_counter[0] = slot
  let mut run_dir = cache_root + "/run-" + slot.to_string()
  let mut tmp_dir = cache_root + "/tmp/clone-" + slot.to_string()
  while fs_exists(run_dir) || fs_exists(tmp_dir) {
    slot = slot + 1
    self.remote_counter[0] = slot
    run_dir = cache_root + "/run-" + slot.to_string()
    tmp_dir = cache_root + "/tmp/clone-" + slot.to_string()
  }
  (run_dir, tmp_dir)
}

///|
/// Global `-c` hardening arguments shared by every remote clone/fetch:
///
/// - `core.hooksPath=` — no hook can run from the (fresh or cached) repository;
/// - `credential.helper=` — no ambient credential helper is consulted (the
///   askpass helper is the only credential source);
/// - redirects: when a credential is configured they are **disabled**
///   (`http.followRedirects=false`) so the credential can never be replayed to
///   a cross-origin redirect target; otherwise the redirect chain is bounded
///   (`http.maxRedirects=5`). No credential is ever pre-set as a header, so a
///   redirect without a challenge cannot forward it either.
fn remote_hardening_args(config : RemoteGitConfig) -> Array[String] {
  let args = ["-c", "core.hooksPath=", "-c", "credential.helper="]
  if config.credential is Some(_) {
    args.push("-c")
    args.push("http.followRedirects=false")
  } else {
    args.push("-c")
    args.push("http.maxRedirects=5")
  }
  args
}

///|
/// `true` when the existing cache directory is a usable bare repository.
///
/// A cache is never trusted just because it exists: it must answer
/// `rev-parse --is-bare-repository` with `true`, otherwise it is quarantined
/// (removed) and re-cloned. A spawn-level error is propagated; a git-level
/// rejection simply means "not usable".
fn probe_remote_cache(
  self : GitCliAccess,
  repo_dir : String,
  env : GitEnvPolicy,
  limits : GitCommandLimits,
) -> Result[Bool, @spi.SpiError] {
  let args = [
    "-C", repo_dir, "-c", "core.hooksPath=", "rev-parse", "--is-bare-repository",
  ]
  let output = match
    run_remote_git(
      self, args, env, limits, "git rev-parse --is-bare-repository",
    ) {
    Ok(out) => out
    Err(e) => return Err(e)
  }
  if output.exit_code() != 0 {
    return Ok(false)
  }
  match output.stdout_text() {
    Ok(text) => Ok(text.trim() == "true")
    Err(_) => Ok(false)
  }
}

///|
/// Ref-regexps fetched into the cache: every branch and every tag.
fn remote_fetch_refspecs() -> Array[String] {
  ["+refs/heads/*:refs/heads/*", "+refs/tags/*:refs/tags/*"]
}

///|
/// `git clone --bare` into a private temp directory, then atomically move it
/// to the final cache path. A failed clone removes its partial temp tree; a
/// failed rename removes the temp tree and returns a classified cache error.
fn clone_remote_cache(
  self : GitCliAccess,
  url : String,
  tmp_dir : String,
  repo_dir : String,
  env : GitEnvPolicy,
  limits : GitCommandLimits,
  secrets : Array[String],
  config : RemoteGitConfig,
) -> Result[Unit, @spi.SpiError] {
  let args = remote_hardening_args(config)
  args.push("clone")
  args.push("--bare")
  args.push("--no-recurse-submodules")
  args.push("--quiet")
  args.push("--")
  args.push(url)
  args.push(tmp_dir)
  let output = match run_remote_git(self, args, env, limits, "git clone") {
    Ok(out) => out
    Err(e) => {
      fs_remove_tree(tmp_dir)
      return Err(e)
    }
  }
  if output.stdout_truncated() {
    fs_remove_tree(tmp_dir)
    return Err(
      make_remote_failure(
        LimitExceeded,
        "git clone output exceeded the capture limit",
      ),
    )
  }
  if output.exit_code() != 0 {
    fs_remove_tree(tmp_dir)
    return Err(remote_command_failure("git clone", output, secrets))
  }
  match fs_rename(tmp_dir, repo_dir) {
    Ok(_) => Ok(())
    Err(e) => {
      fs_remove_tree(tmp_dir)
      Err(e)
    }
  }
}

///|
/// `git fetch` into an existing cache: updates every branch and tag ref.
///
/// A failed fetch leaves the existing (valid) cache in place — git ref updates
/// are atomic per ref, and the cache was validated by `probe_remote_cache`
/// first. Only over-limit content is quarantined.
fn fetch_remote_cache(
  self : GitCliAccess,
  repo_dir : String,
  env : GitEnvPolicy,
  limits : GitCommandLimits,
  secrets : Array[String],
  config : RemoteGitConfig,
) -> Result[Unit, @spi.SpiError] {
  let args = ["-C", repo_dir]
  for arg in remote_hardening_args(config) {
    args.push(arg)
  }
  args.push("fetch")
  args.push("--no-recurse-submodules")
  args.push("--prune")
  args.push("--quiet")
  args.push("--no-tags")
  args.push("origin")
  for refspec in remote_fetch_refspecs() {
    args.push(refspec)
  }
  let output = match run_remote_git(self, args, env, limits, "git fetch") {
    Ok(out) => out
    Err(e) => return Err(e)
  }
  if output.stdout_truncated() {
    return Err(
      make_remote_failure(
        LimitExceeded,
        "git fetch output exceeded the capture limit",
      ),
    )
  }
  if output.exit_code() != 0 {
    return Err(remote_command_failure("git fetch", output, secrets))
  }
  Ok(())
}

///|
/// Enforce the configured cache byte / file caps. Exceeding one quarantines the
/// cache (removes it) and returns a classified `LimitExceeded`, so a "clone
/// bomb" can never leave a half-trusted cache behind.
fn check_remote_cache_limits(
  repo_dir : String,
  config : RemoteGitConfig,
) -> Result[Unit, @spi.SpiError] {
  if config.max_cache_bytes() == 0L && config.max_cache_files() == 0 {
    return Ok(())
  }
  let usage = match fs_measure_tree(repo_dir) {
    Ok(usage) => usage
    Err(e) => return Err(e)
  }
  if config.max_cache_bytes() > 0L && usage.bytes > config.max_cache_bytes() {
    fs_remove_tree(repo_dir)
    return Err(
      make_remote_failure(
        LimitExceeded,
        "remote cache exceeds max_cache_bytes=" +
        config.max_cache_bytes().to_string(),
      ),
    )
  }
  if config.max_cache_files() > 0 && usage.files > config.max_cache_files() {
    fs_remove_tree(repo_dir)
    return Err(
      make_remote_failure(
        LimitExceeded,
        "remote cache exceeds max_cache_files=" +
        config.max_cache_files().to_string(),
      ),
    )
  }
  Ok(())
}

// ---------------------------------------------------------------------------
// Revision resolution
// ---------------------------------------------------------------------------

///|
/// Resolve a ref to a commit id in the cache (`None` when the ref is absent).
fn rev_parse_commit(
  self : GitCliAccess,
  repo_dir : String,
  revision : String,
  env : GitEnvPolicy,
  limits : GitCommandLimits,
) -> Result[String?, @spi.SpiError] {
  let args = [
    "-C",
    repo_dir,
    "-c",
    "core.hooksPath=",
    "rev-parse",
    "--verify",
    revision + "^{commit}",
  ]
  let output = match run_remote_git(self, args, env, limits, "git rev-parse") {
    Ok(out) => out
    Err(e) => return Err(e)
  }
  if output.exit_code() != 0 {
    return Ok(None)
  }
  let text = match output.stdout_text() {
    Ok(text) => text.trim().to_owned()
    Err(e) => return Err(e)
  }
  if !is_commit_hex(text) {
    return Err(@spi.Provider("git rev-parse returned a non-hex commit id"))
  }
  Ok(Some(text))
}

///|
/// `true` for a SHA-1 (40) or SHA-256 (64) lowercase/uppercase hex object id.
fn is_commit_hex(text : String) -> Bool {
  if text.length() != 40 && text.length() != 64 {
    return false
  }
  let mut i = 0
  while i < text.length() {
    let c = text.at(i).to_int()
    let hex = (c >= 48 && c <= 57) ||
      (c >= 65 && c <= 70) ||
      (c >= 97 && c <= 102)
    if !hex {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// Resolve the requested revision after the cache has been cloned/fetched.
///
/// - branch / tag / default: the ref must already be present after
///   clone/fetch; its absence is `RepositoryNotFound`.
/// - commit: if the object is not already in the cache, one **distinct**
///   `git fetch origin <commit>` is attempted (an explicit object request, not
///   a retry of a failed fetch); if it is still missing the failure is
///   `RepositoryNotFound`.
fn resolve_remote_commit(
  self : GitCliAccess,
  repo_dir : String,
  revision : RemoteRevision,
  env : GitEnvPolicy,
  limits : GitCommandLimits,
  secrets : Array[String],
  config : RemoteGitConfig,
) -> Result[String, @spi.SpiError] {
  let (ref_name, label) = match revision {
    Default => ("HEAD", "HEAD")
    Branch(name) => ("refs/heads/" + name, "branch '" + name + "'")
    Tag(name) => ("refs/tags/" + name, "tag '" + name + "'")
    Commit(name) => (name, "commit '" + name + "'")
  }
  match rev_parse_commit(self, repo_dir, ref_name, env, limits) {
    Ok(Some(commit)) => return Ok(commit)
    Ok(None) => ()
    Err(e) => return Err(e)
  }
  match revision {
    Commit(name) => {
      let args = ["-C", repo_dir]
      for arg in remote_hardening_args(config) {
        args.push(arg)
      }
      args.push("fetch")
      args.push("--no-recurse-submodules")
      args.push("--quiet")
      args.push("origin")
      args.push(name)
      let output = match
        run_remote_git(self, args, env, limits, "git fetch <commit>") {
        Ok(out) => out
        Err(e) => return Err(e)
      }
      if output.exit_code() != 0 {
        return Err(
          remote_command_failure("git fetch <commit>", output, secrets),
        )
      }
      match rev_parse_commit(self, repo_dir, name, env, limits) {
        Ok(Some(commit)) => Ok(commit)
        Ok(None) =>
          Err(
            make_remote_failure(
              RepositoryNotFound,
              label + " is not present on the remote",
            ),
          )
        Err(e) => Err(e)
      }
    }
    _ =>
      Err(
        make_remote_failure(
          RepositoryNotFound,
          label + " is not present on the remote",
        ),
      )
  }
}

// ---------------------------------------------------------------------------
// prepare_remote
// ---------------------------------------------------------------------------

///|
/// Materialize a snapshot for a remote `Source`.
fn[T : @spi.CancellationToken] GitCliAccess::prepare_remote(
  self : GitCliAccess,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  cancel : T,
  config : RemoteGitConfig,
) -> Result[@spi.SnapshotHandle, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let revision = match select_remote_revision(source) {
    Ok(revision) => revision
    Err(e) => return Err(e)
  }
  let subdir = source.subdir()
  if subdir.length() > 0 {
    match @model.RepoPath::parse(subdir) {
      Ok(_) => ()
      Err(e) => return Err(@spi.InvalidSource(e.message()))
    }
  }
  match validate_policy_patterns(policy) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let url = match source.url() {
    Some(url) => url
    None => return Err(@spi.InvalidSource("source has no url"))
  }
  let scheme = match validate_remote_url(url, config) {
    Ok(scheme) => scheme
    Err(e) => return Err(e)
  }
  match scheme {
    Http => {
      self.warnings.push("remote access uses plaintext HTTP (explicit opt-in)")
      match config.credential {
        Some(_) =>
          self.warnings.push(
            "credential is sent over plaintext HTTP (explicit opt-in)",
          )
        None => ()
      }
    }
    _ => ()
  }
  let cache_root = match resolved_cache_root(config) {
    Ok(root) => root
    Err(e) => return Err(e)
  }
  let repo_dir = match remote_cache_path(cache_root, url) {
    Ok(path) => path
    Err(e) => return Err(e)
  }
  let secrets = secret_values(config)
  let (run_dir, tmp_dir) = allocate_remote_slot(self, cache_root)
  // Private per-run dirs: the askpass helper and the empty git config live
  // here and are removed on every exit path (success, failure, cancellation).
  match fs_ensure_dir(cache_root) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match fs_ensure_dir(cache_root + "/repos") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match fs_ensure_dir(cache_root + "/tmp") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match fs_ensure_dir(run_dir) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  defer fs_remove_tree(run_dir)
  defer fs_remove_tree(tmp_dir)
  let empty_config = run_dir + "/empty.gitconfig"
  match fs_write_file(empty_config, "") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let askpass = match config.credential {
    Some(_) => {
      let path = run_dir + "/" + askpass_file_name()
      match fs_write_file(path, remote_askpass_script_source()) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      match fs_make_private_executable(path) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      Some(path)
    }
    None => None
  }
  let env = match build_remote_env(config, empty_config, askpass) {
    Ok(env) => env
    Err(e) => return Err(e)
  }
  let limits = match GitCommandLimits::make(config.command_timeout_ms()) {
    Ok(limits) => limits
    Err(e) => return Err(e)
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let mut need_clone = true
  if fs_exists(repo_dir) {
    let usable = match probe_remote_cache(self, repo_dir, env, limits) {
      Ok(usable) => usable
      Err(e) => return Err(e)
    }
    if usable {
      need_clone = false
    } else {
      // Corrupt / partial cache: quarantine it before re-cloning.
      fs_remove_tree(repo_dir)
    }
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  if need_clone {
    // Clone into an existing *empty* private directory so the atomic rename
    // below has a well-defined source on every platform (and so a scripted
    // runner without real filesystem effects behaves identically).
    match fs_ensure_dir(tmp_dir) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  let fetched = if need_clone {
    clone_remote_cache(
      self, url, tmp_dir, repo_dir, env, limits, secrets, config,
    )
  } else {
    fetch_remote_cache(self, repo_dir, env, limits, secrets, config)
  }
  match fetched {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  match check_remote_cache_limits(repo_dir, config) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let commit = match
    resolve_remote_commit(
      self, repo_dir, revision, env, limits, secrets, config,
    ) {
    Ok(commit) => commit
    Err(e) => return Err(e)
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  match snapshot_from_commit(self, repo_dir, commit, subdir, policy, cancel) {
    Ok(handle) => Ok(handle)
    Err(e) => Err(map_remote_snapshot_error(e))
  }
}

///|
/// Re-classify inventory over-limit failures of the shared snapshot builder as
/// `LimitExceeded` on the remote path (the local path keeps its historical
/// `Provider` message).
fn map_remote_snapshot_error(error : @spi.SpiError) -> @spi.SpiError {
  match error {
    @spi.Provider(message) =>
      if message.contains("max_files=") || message.contains("max_bytes=") {
        make_remote_failure(LimitExceeded, message)
      } else {
        error
      }
    _ => error
  }
}
