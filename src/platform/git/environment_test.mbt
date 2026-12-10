// Blackbox L0 tests for child-environment sanitization.

///|
test "git environment policy drops GIT_* and forces prompt=0" {
  let (prefixes, overrides) = @git.git_environment_policy()
  assert_true(prefixes.length() == 1, msg="one dropped prefix")
  assert_true(prefixes[0] == "GIT_", msg=prefixes[0])
  assert_true(overrides.length() == 1, msg="one override")
  assert_true(overrides[0] == "GIT_TERMINAL_PROMPT=0", msg=overrides[0])
}

///|
test "git environment names are matched case-insensitively" {
  assert_true(@git.is_git_env_name("GIT_DIR"), msg="upper GIT_DIR")
  assert_true(@git.is_git_env_name("git_work_tree"), msg="lower GIT_WORK_TREE")
  assert_true(
    @git.is_git_env_name("Git_Config_Global"),
    msg="mixed GIT_CONFIG_*",
  )
  assert_true(
    @git.is_git_env_name("GIT_TERMINAL_PROMPT"),
    msg="GIT_TERMINAL_PROMPT",
  )
  assert_true(!@git.is_git_env_name("PATH"), msg="PATH is not git-owned")
  assert_true(!@git.is_git_env_name("GIT"), msg="short prefix is not a match")
}

///|
fn restore_env(name : String, previous : String?) -> Unit {
  match previous {
    Some(value) => @env.set_env_var(name, value)
    None => @env.unset_env_var(name)
  }
}

///|
test "spawned child cannot observe repository-redirection variables" {
  let names = [
    "GIT_DIR", "GIT_WORK_TREE", "GIT_CONFIG_GLOBAL", "GIT_TERMINAL_PROMPT",
  ]
  let previous = names.map(fn(name) { @env.get_env_var(name) })
  @env.set_env_var("GIT_DIR", "moonwiki-poison-dir")
  @env.set_env_var("GIT_WORK_TREE", "moonwiki-poison-worktree")
  @env.set_env_var("GIT_CONFIG_GLOBAL", "moonwiki-poison-config")
  @env.set_env_var("GIT_TERMINAL_PROMPT", "1")
  let is_windows = match @env.get_env_var("OS") {
    Some(value) => value == "Windows_NT"
    None => false
  }
  let built = if is_windows {
    let shell = match @env.get_env_var("ComSpec") {
      Some(value) => value
      None => "cmd.exe"
    }
    @git.GitCommand::make(
      shell,
      [
        "/c", "echo [%GIT_DIR%] [%GIT_WORK_TREE%] [%GIT_CONFIG_GLOBAL%] [%GIT_TERMINAL_PROMPT%]",
      ],
      "",
    )
  } else {
    @git.GitCommand::make(
      "/bin/sh",
      [
        "-c", "echo \"[$GIT_DIR] [$GIT_WORK_TREE] [$GIT_CONFIG_GLOBAL] [$GIT_TERMINAL_PROMPT]\"",
      ],
      "",
    )
  }
  let command = match built {
    Ok(c) => c
    Err(e) => abort("command fixture: " + e.message())
  }
  let result = @git.GitRunner::system().run(command)
  let mut i = 0
  while i < names.length() {
    restore_env(names[i], previous[i])
    i = i + 1
  }
  match result {
    Ok(out) =>
      match out.stdout_text() {
        Ok(text) => {
          assert_true(!text.contains("moonwiki-poison"), msg=text)
          assert_true(text.contains("0"), msg="prompt disabled: " + text)
        }
        Err(e) => assert_true(false, msg=e.message())
      }
    Err(e) => assert_true(false, msg=e.message())
  }
}
