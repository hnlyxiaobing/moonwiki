// ADR-019 C0 end-to-end CLI regression: a real temporary directory containing
// 24 unknown-extension `.txt` files (plus mixed extensions) must rebuild a
// complete index (`partial=false`, files_indexed == files_eligible) whose
// chunks carry the deterministic `text` language instead of being skipped.

///|
test "C0 cli index rebuild includes unknown-extension txt files as text" {
  let rfs = @cli.real_file_system()
  let root = pub_temp_root("moonwiki-c0-txt-e2e")
  let src = root + "/repo"
  let ws = root + "/ws"
  assert_true(@cli.real_fs_mkdir_p(rfs, ws), msg="workspace root")
  assert_true(@cli.real_fs_mkdir_p(rfs, src), msg="source root")
  let mut i = 0
  while i < 24 {
    ld_write(
      rfs,
      src + "/notes/note_" + i.to_string() + ".txt",
      "note body " + i.to_string() + "\nsecond line\n",
    )
    i = i + 1
  }
  ld_write(rfs, src + "/README.md", "# readme\n")
  ld_write(rfs, src + "/src/a.mbt", "fn a() {}\n")
  let git_access = match
    @session.make_git_access(
      ld_local_source(src, ""),
      @session.RemoteSettings::none(),
    ) {
    Ok(g) => g
    Err(e) => abort("local git access: " + e.message())
  }
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "openai-compatible", "zh"),
    git_access,
    @session.make_offline_model(),
    @session.make_offline_embedding(),
  )
  let (io, out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_rebuild_index_persist_real(
    ld_index_flags(["mw", "index", "rebuild", src, "--json"]),
    session,
    rfs,
    io,
    ws,
  )
  session.close()
  assert_true(
    @cli.exit_code_of(outcome) == 0,
    msg="index rebuild exits 0, got " +
      @cli.exit_code_of(outcome).to_string() +
      " err=" +
      ac_dump(err),
  )
  let summary = ac_dump(out)
  assert_true(
    summary.contains("\"files_indexed\":26"),
    msg="all eligible files indexed: " + summary,
  )
  assert_true(
    summary.contains("\"files_eligible\":26"),
    msg="eligible count matches: " + summary,
  )
  assert_true(
    summary.contains("\"partial\":false"),
    msg="no unknown-extension file was silently skipped: " + summary,
  )
  let chunks = match
    @cli.real_fs_read(rfs, ws + "/.moonwiki/index/chunks.jsonl") {
    Some(text) => text
    None => abort("chunks.jsonl missing")
  }
  let mut txt_chunks = 0
  for raw in chunks.split("\n") {
    let line = raw.to_owned()
    if line.length() == 0 {
      continue
    }
    if line.contains("\"path\":\"notes/note_") {
      txt_chunks = txt_chunks + 1
      assert_true(
        line.contains("\"language\":\"text\""),
        msg="txt chunk language is text: " + line,
      )
    }
  }
  assert_true(
    txt_chunks == 24,
    msg="24 txt chunks exported: " + txt_chunks.to_string(),
  )
  let manifest = match
    @cli.real_fs_read(rfs, ws + "/.moonwiki/index/manifest.json") {
    Some(text) => text
    None => abort("index manifest missing")
  }
  assert_true(
    manifest.contains("\"complete\":true"),
    msg="manifest complete true: " + manifest,
  )
  assert_true(
    manifest.contains("\"languages\":[\"markdown\",\"moonbit\",\"text\"]"),
    msg="manifest records the text language: " + manifest,
  )
}
