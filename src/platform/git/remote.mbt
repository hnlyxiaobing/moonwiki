///|
priv enum RemoteRevision {
  Default
  Branch(String)
  Tag(String)
  Commit(String)
}

///|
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

///|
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

///|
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
fn remote_fetch_refspecs() -> Array[String] {
  ["+refs/heads/*:refs/heads/*", "+refs/tags/*:refs/tags/*"]
}

///|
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

///|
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

///|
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
      fs_remove_tree(repo_dir)
    }
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  if need_clone {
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
