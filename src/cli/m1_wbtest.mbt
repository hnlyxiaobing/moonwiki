///|
test "M1-2 whitebox: https providers are remote while unsupported protocols fail early" {
  let urls : Array[String] = [
    "https://github.com/owner/repo.git", "https://gitlab.com/owner/repo.git", "https://gitee.com/owner/repo.git",
  ]
  for url in urls {
    assert_true(is_remote(url), msg="https url is remote: " + url)
    match build_source_spec(url, "", "", "", "") {
      Ok(source) => {
        assert_true(source.is_remote(), msg="source is remote: " + url)
        assert_true(source.url() == Some(url), msg="url kept: " + url)
      }
      Err(c) =>
        abort(
          "https remote rejected (" + exit_code_of(c).to_string() + "): " + url,
        )
    }
  }
  let unsupported : Array[String] = [
    "ssh://git@github.com/owner/repo.git", "git@github.com:owner/repo.git", "git://github.com/owner/repo.git",
    "http://github.com/owner/repo.git",
  ]
  for url in unsupported {
    assert_true(is_remote(url), msg="unsupported form is still remote: " + url)
    match build_source_spec(url, "", "", "", "") {
      Err(ArgError(message)) => {
        assert_true(exit_code_of(ArgError(message)) == 2, msg="exit 2")
        assert_true(message.contains("HTTPS"), msg=message)
        assert_true(message.contains("SSH"), msg=message)
        assert_true(message.contains("not supported"), msg=message)
        assert_true(!message.contains("git@github.com"), msg="no address echo")
      }
      Err(other) =>
        abort("expected ArgError, got exit " + exit_code_of(other).to_string())
      Ok(_) => abort("unsupported remote must be rejected: " + url)
    }
  }
  match build_source_spec("/tmp/local-repo", "", "", "", "") {
    Ok(source) => assert_true(source.is_local(), msg="local path stays local")
    Err(_) => abort("local path rejected")
  }
}

///|
test "M1-2 whitebox: remote settings carry custom username and flag conversion preserves it" {
  let flags = GenerateFlags::{
    ..dry_generate_flags("https://github.com/owner/repo.git"),
    source_token_env: "MOONWIKI_SOURCE_TOKEN",
    source_username: "alice",
  }
  let remote = remote_settings_of_flags(flags)
  assert_true(
    remote.token_env == Some("MOONWIKI_SOURCE_TOKEN"),
    msg="token env name preserved",
  )
  assert_true(remote.username == Some("alice"), msg="custom username set")
  let update_flags = update_flags_of_generate(flags)
  assert_true(
    update_flags.source_username == "alice",
    msg="generate->update conversion keeps username",
  )
  let back = generate_flags_of_update(update_flags)
  assert_true(
    back.source_username == "alice",
    msg="update->generate conversion keeps username",
  )
  let default_flags = dry_generate_flags("https://github.com/owner/repo.git")
  assert_true(
    remote_settings_of_flags(default_flags).username == None,
    msg="no username keeps the default x-access-token path",
  )
  let local_source = match
    build_source_spec("/tmp/local-repo", "", "", "", "") {
    Ok(s) => s
    Err(_) => abort("local source fixture")
  }
  match @session.make_git_access(local_source, remote) {
    Ok(_) => ()
    Err(e) => abort("local source ignores remote settings: " + e.message())
  }
}
