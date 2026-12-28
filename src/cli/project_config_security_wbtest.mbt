///|
test "wbtest: project.output into .git/.moonwiki is rejected at load and not applied" {
  let hostile : Array[String] = [
    ".git", ".git/refs/heads", ".GIT/hooks", "foo/.git/objects", ".moonwiki", ".moonwiki/state.json",
  ]
  for value in hostile {
    let (fs, files, _dirs) = fake_file_system()
    files.push((".moonwiki.toml", "[project]\noutput = \"" + value + "\"\n"))
    let cfg = load_project_config(fs)
    assert_false(cfg.valid, msg="hostile output invalidates config: " + value)
    match cfg.output {
      None => ()
      Some(applied) =>
        abort(
          "hostile project.output must not be applied: " +
          value +
          " -> " +
          applied,
        )
    }
    let mut warned = false
    for w in cfg.warnings {
      if w.contains("project.output") {
        warned = true
      }
    }
    assert_true(warned, msg="a diagnostic names project.output for " + value)
  }
  let (fs, files, _dirs) = fake_file_system()
  files.push((".moonwiki.toml", "[project]\noutput = \"docs/wiki\"\n"))
  let cfg = load_project_config(fs)
  assert_true(cfg.valid, msg="ordinary nested output stays valid")
  match cfg.output {
    Some("docs/wiki") => ()
    Some(v) => abort("benign project.output applied with wrong value: " + v)
    None => abort("benign project.output was not applied")
  }
}
