// Repository `.moonwiki.toml` narrowing must apply consistently to the
// read-only commands (`validate`, `search`, `index rebuild`) just like
// generate/update: a repository may only narrow its inventory, and an excluded
// oversized file must never be read or reject the snapshot.

///|
fn vc_big_text() -> String {
  let buf = StringBuilder()
  let chunk = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n"
  let mut i = 0
  while i < 35_000 {
    buf.write_string(chunk)
    i = i + 1
  }
  buf.to_string()
}

///|
test "validate/search/index rebuild apply repository exclude narrowing" {
  let rfs = @cli.real_file_system()
  let root = pub_temp_root("moonwiki-cli-config-e2e")
  let src = root + "/repo"
  assert_true(@cli.real_fs_mkdir_p(rfs, src + "/src"), msg="create src")
  assert_true(@cli.real_fs_mkdir_p(rfs, src + "/big"), msg="create big")
  assert_true(
    @cli.real_fs_write(rfs, src + "/src/a.mbt", "pub fn a() -> Int { 1 }\n"),
    msg="write small source",
  )
  let big = vc_big_text()
  assert_true(big.length() > 2 * 1024 * 1024, msg="fixture exceeds 2 MiB")
  assert_true(
    @cli.real_fs_write(rfs, src + "/big/big.txt", big),
    msg="write oversized file",
  )
  let (fs, files, _dirs) = @cli.fake_file_system()
  files.push((".moonwiki.toml", "[repository]\nexclude = [\"big/**\"]\n"))
  let source = match @session.make_local_source(src, "") {
    Ok(s) => s
    Err(e) => abort("local source: " + e.message())
  }
  let git_access = match
    @session.make_git_access(source, @session.RemoteSettings::none()) {
    Ok(g) => g
    Err(e) => abort("git access: " + e.message())
  }
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    git_access,
    @session.make_offline_model(),
    @session.make_offline_embedding(),
  )
  // validate rebuilds a snapshot before reading wiki pages; the excluded
  // oversized file must not reject the snapshot (exit 4 before the fix).
  let (vio, _vout, verr) = @cli.capturing_stdio()
  let val_outcome = @cli.run_validate_fake(
    ld_validate_flags(["mw", "validate", src, "--out", "wiki"]),
    fs,
    session,
    vio,
  )
  assert_true(
    @cli.exit_code_of(val_outcome) == 0,
    msg="validate applies repository.exclude, exit=" +
      @cli.exit_code_of(val_outcome).to_string() +
      " err=" +
      ac_dump(verr),
  )
  // search fallback build must apply the same narrowing.
  let (sio, sout, serr) = @cli.capturing_stdio()
  let (search_outcome, _lines) = @cli.run_search_json_capture(
    ld_search_flags(["mw", "search", "pub", src, "--json"]),
    fs,
    session,
    sio,
  )
  assert_true(
    @cli.exit_code_of(search_outcome) == 0,
    msg="search applies repository.exclude, exit=" +
      @cli.exit_code_of(search_outcome).to_string() +
      " out=" +
      ac_dump(sout) +
      " err=" +
      ac_dump(serr),
  )
  // index rebuild must not read the excluded oversized file either.
  let (iio, _iout, ierr) = @cli.capturing_stdio()
  let index_outcome = @cli.run_rebuild_index_persist_fake(
    ld_index_flags(["mw", "index", "rebuild", src]),
    session,
    fs,
    iio,
  )
  assert_true(
    @cli.exit_code_of(index_outcome) == 0,
    msg="index rebuild applies repository.exclude, exit=" +
      @cli.exit_code_of(index_outcome).to_string() +
      " err=" +
      ac_dump(ierr),
  )
  session.close()
}
