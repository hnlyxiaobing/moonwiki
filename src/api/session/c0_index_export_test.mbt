// Blackbox L0 tests for ADR-019 C0 / G-HANDOFF at the session boundary:
//   * export_index normalises an empty FakeGit language to `text`;
//   * empty eligible files are recorded as explicit `empty-text` skips with
//     counts in IndexExport + manifest.json (partial stays truthful);
//   * export_index applies the same inventory policy as rebuild_index /
//     generate (user includes/excludes narrowing is no longer dropped).

///|
fn c0_session_file(path : String, content : String) -> @spi.FakeFile {
  @spi.FakeFile::{ path, content: @encoding/utf8.encode(content).to_array(), }
}

///|
fn c0_session_git(files : Array[@spi.FakeFile]) -> @spi.FakeGitAccess {
  must_spi(@spi.FakeGitAccess::make(files, None, None), "fake git")
}

///|
fn c0_open_session(
  git : @spi.FakeGitAccess,
) -> @session.Session[
  @spi.FakeGitAccess,
  @spi.RecordingModelProvider,
  @spi.RecordingEmbeddingProvider,
] {
  let model = @spi.RecordingModelProvider::make(model_caps(), [])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let cfg = @session.SessionConfig::make("model-x", "provider-x", "en")
  @session.Session::open(cfg, git, model, embedding)
}

///|
test "C0 export_index marks empty FakeGit language as text and counts skips" {
  let files : Array[@spi.FakeFile] = [
    c0_session_file("README.md", "# readme\n"),
    c0_session_file("notes/a.txt", "alpha text\nsecond line\n"),
    c0_session_file("notes/empty.txt", ""),
    c0_session_file("src/a.mbt", "fn a() {}\n"),
  ]
  let session = c0_open_session(c0_session_git(files))
  let index_report = must(
    session.rebuild_index(index_opts("run-c0-rebuild"), rc()),
    "rebuild index",
  )
  let exported = must(
    session.export_index(index_opts("run-c0-export"), rc()),
    "export index",
  )
  session.close()
  assert_true(exported.partial, msg="empty eligible file makes export partial")
  assert_true(
    exported.files_eligible == 4,
    msg=exported.files_eligible.to_string(),
  )
  assert_true(
    exported.files_indexed == 3,
    msg=exported.files_indexed.to_string(),
  )
  assert_true(exported.skipped_files == 1, msg="one skipped file")
  assert_eq(exported.skipped_reasons.length(), 1)
  assert_eq(exported.skipped_reasons[0].0, "empty-text")
  assert_eq(exported.skipped_reasons[0].1, 1)
  // The `.txt` file produced a valid chunk with deterministic `text` language.
  let mut found_txt = false
  for line in exported.chunks_jsonl.split("\n") {
    let text = line.to_owned()
    if text.contains("\"path\":\"notes/a.txt\"") {
      found_txt = true
      assert_true(
        text.contains("\"language\":\"text\""),
        msg="unknown-extension chunk language is text: " + text,
      )
    }
  }
  assert_true(found_txt, msg=".txt chunk exported, not silently dropped")
  assert_true(
    exported.manifest_json.contains("\"complete\":false,\"bm25_index\":"),
    msg="manifest complete is false for a partial index: " +
      exported.manifest_json,
  )
  assert_true(
    exported.manifest_json.has_suffix(
      "\"commit_reason\":\"local-directory-no-commit\",\"skipped_files\":1,\"skipped_reasons\":[{\"reason\":\"empty-text\",\"count\":1}]}",
    ),
    msg="manifest records explicit skip counts: " + exported.manifest_json,
  )
  // rebuild_index and export_index agree on counts and skip categories.
  assert_eq(index_report.chunk_count, exported.chunk_count)
  assert_eq(index_report.files_indexed, exported.files_indexed)
  assert_eq(index_report.files_eligible, exported.files_eligible)
  assert_eq(index_report.skipped_files, exported.skipped_files)
  assert_eq(index_report.partial, exported.partial)
}

///|
test "C0 export_index is complete when all unknown-extension files chunk" {
  let files : Array[@spi.FakeFile] = []
  let mut i = 0
  while i < 20 {
    files.push(
      c0_session_file(
        "notes/n" + i.to_string() + ".txt",
        "note " + i.to_string() + "\n",
      ),
    )
    i = i + 1
  }
  let session = c0_open_session(c0_session_git(files))
  let exported = must(
    session.export_index(index_opts("run-c0-complete"), rc()),
    "export txt index",
  )
  session.close()
  assert_true(!exported.partial, msg="no skipped file")
  assert_true(
    exported.files_indexed == 20,
    msg=exported.files_indexed.to_string(),
  )
  assert_true(
    exported.files_eligible == 20,
    msg=exported.files_eligible.to_string(),
  )
  assert_true(exported.skipped_files == 0, msg="no skipped files")
  assert_eq(exported.skipped_reasons.length(), 0)
  assert_true(
    exported.manifest_json.contains("\"complete\":true"),
    msg="manifest complete true",
  )
  assert_true(
    exported.manifest_json.has_suffix(
      "\"skipped_files\":0,\"skipped_reasons\":[]}",
    ),
    msg="zero skip summary in manifest",
  )
}

///|
test "G-HANDOFF export_index applies the same user inventory policy as generate" {
  let files : Array[@spi.FakeFile] = [
    c0_session_file("README.md", "# readme\n"),
    c0_session_file("notes/secret.txt", "hidden text\n"),
  ]
  let session = c0_open_session(c0_session_git(files))
  let source = must_spi(@spi.Source::make_local("/tmp/repo", ""), "source")
  let policy = must_spi(
    @spi.InventoryPolicy::make([], ["notes/**"], 100, 1_000_000),
    "policy",
  )
  let options = @usecases.IndexOptions::{
    run_id: "run-c0-policy",
    source,
    inventory_policy: policy,
  }
  let exported = must(session.export_index(options, rc()), "policy export")
  session.close()
  assert_true(
    exported.files_eligible == 1,
    msg="only README is eligible after exclude: " +
      exported.files_eligible.to_string(),
  )
  assert_true(
    !exported.chunks_jsonl.contains("notes/secret.txt"),
    msg="excluded path must not be exported (policy narrowing applied)",
  )
  assert_true(
    exported.manifest_json.contains("\"file_count\":1"),
    msg="manifest file_count reflects narrowed inventory: " +
      exported.manifest_json,
  )
}
