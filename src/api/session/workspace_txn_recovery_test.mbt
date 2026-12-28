///|
async fn wtr_write_old(root : String, version : String) -> Unit {
  @fs.mkdir(root + "/out", recursive=true, allow_existing=true) catch {
    err => fail("mkdir failed: " + err.to_string())
  }
  @fs.write_text(
    root + "/out/a.txt",
    "old a " + version + "\n",
    create_mode=@fs.CreateOrTruncate,
  ) catch {
    err => fail("write a failed: " + err.to_string())
  }
  @fs.write_text(
    root + "/out/state.json",
    "{\"v\":\"" + version + "\"}\n",
    create_mode=@fs.CreateOrTruncate,
  ) catch {
    err => fail("write state failed: " + err.to_string())
  }
}

///|
async fn wtr_read_text(path : String) -> String {
  let raw = @fs.read_binary(path) catch { _ => fail("missing file: " + path) }
  @encoding/utf8.decode_lossy(raw)
}

///|
async test "commit_generation_artifacts_async fails closed when recovery requires a full rebuild" {
  let root = @fs.tmpdir(prefix="moonwiki-session-rebuild-")
  defer @fs.remove(root, recursive=true, allow_missing=true)
  wtr_write_old(root, "v1")
  let marker = "out/state.json"
  let crash = match
    @local.WorkspaceTxn::begin(
      root,
      "run-crash",
      fault=@local.CrashBeforeStateRename,
    ) {
    Ok(tx) => tx
    Err(e) => fail("crash tx begin: " + e.message())
  }
  match crash.stage("out/a.txt", "new a v2\n") {
    Ok(_) => ()
    Err(e) => fail("stage a: " + e.message())
  }
  match crash.stage(marker, "{\"v\":\"v2\"}\n") {
    Ok(_) => ()
    Err(e) => fail("stage state: " + e.message())
  }
  match crash.commit(marker) {
    Ok(_) => fail("injected crash must not commit")
    Err(e) => assert_true(e is @local.SimulatedCrash(_), msg=e.message())
  }
  let staging_state = root + "/.moonwiki/txn/staging/out/state.json"
  let backup_a = root + "/.moonwiki/txn/backup/out/a.txt"
  @fs.remove(staging_state, allow_missing=true) catch {
    err => fail("remove staged state: " + err.to_string())
  }
  @fs.remove(backup_a, allow_missing=true) catch {
    err => fail("remove backup a: " + err.to_string())
  }
  let state_before = wtr_read_text(root + "/" + marker)
  let recovery = match @session.recover_workspace_async(root) {
    Ok(view) => view
    Err(e) => fail("recovery classification failed: " + e.message())
  }
  assert_true(
    recovery.outcome
    is @session.WorkspaceRecoveryOutcome::FullRebuildRequired(_),
    msg="recovery reports full rebuild required",
  )
  assert_true(
    recovery.full_rebuild_reason() != None,
    msg="reason accessor surfaces the detail",
  )
  let artifacts : Array[@session.PublishArtifact] = [
    @session.PublishArtifact::{ relative: "out/a.txt", content: "run3 a\n", },
    @session.PublishArtifact::{ relative: marker, content: "{\"v\":\"v3\"}\n", },
  ]
  match
    @session.commit_generation_artifacts_async(root, "run-3", artifacts, marker) {
    Ok(_) => fail("publish must fail closed when a full rebuild is required")
    Err(e) =>
      assert_true(
        e.message().contains("full rebuild required"),
        msg=e.message(),
      )
  }
  assert_eq(
    wtr_read_text(root + "/" + marker),
    state_before,
    msg="state is preserved when recovery fails closed",
  )
  assert_true(
    @fs.exists(root + "/.moonwiki/txn/journal.log"),
    msg="recovery evidence is preserved",
  )
}
