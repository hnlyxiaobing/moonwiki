// Blackbox L0/L1 tests for the persisted workspace state schema v1
// (architecture sections 7.1 and 7.2, product-spec sections 5.2 and 11.1).
//
// Offline only: the builder is exercised through the same spi fakes the session
// tests use (no network, no real model, no clock), and the read/publish entry
// cases use the real durable transaction in a system temporary directory. No
// real process is killed; interrupted transactions are modelled with the
// platform crash-injection points (that deeper matrix lives in
// workspace_txn_test.mbt).

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
/// A minimal canonical-shaped state document with no pages.
fn state_min_json() -> String {
  "{\"schema_version\":1,\"commit\":null,\"snapshot_id\":\"snap-1\"," +
  "\"last_complete_commit\":null,\"complete\":false," +
  "\"plan_hash\":\"plan-1\",\"generation_policy_hash\":\"policy-1\"," +
  "\"prompt_version\":\"page-json@1\",\"index_schema\":1," +
  // ADR-016: canonical state now emits the additive citation_policy member
  // (null when no policy was recorded); older files without it still decode.
  "\"citation_policy\":null," +
  // ADR-015: canonical state also emits the additive commit_reason member
  // (null when the reason is unknown/not recorded); older files still decode.
  "\"commit_reason\":null,\"pages\":{}}"
}

///|
/// Replace the only occurrence of needle with replacement (test fixture only).
fn state_replace(
  text : String,
  needle : String,
  replacement : String,
) -> String {
  let parts = text.split(needle)
  let mut out = ""
  let mut first = true
  for part in parts {
    if !first {
      out = out + replacement
    }
    first = false
    out = out + part.to_owned()
  }
  out
}

///|
async fn state_write(dir : String, text : String) -> Unit {
  @fs.mkdir(dir + "/.moonwiki", recursive=true, allow_existing=true) catch {
    err => fail("cannot create .moonwiki: " + err.to_string())
  }
  @fs.write_text(
    dir + "/.moonwiki/state.json",
    text,
    create_mode=@fs.CreateOrTruncate,
  ) catch {
    err => fail("cannot write state fixture: " + err.to_string())
  }
}

///|
async fn state_read_opt(dir : String) -> String? {
  let raw = @fs.read_binary(dir + "/.moonwiki/state.json") catch {
    _ => return None
  }
  Some(@encoding/utf8.decode_lossy(raw))
}

// ---------------------------------------------------------------------------
// Contract constants
// ---------------------------------------------------------------------------

///|
test "workspace state contract constants are stable and agree across zones" {
  inspect(@session.workspace_state_relative, content=".moonwiki/state.json")
  assert_true(
    @session.workspace_state_relative == @local.workspace_state_relative,
    msg="api and platform pin the same location",
  )
  assert_true(
    @session.workspace_state_relative == @runner.state_file_relative,
    msg="api and the pure policy pin the same location",
  )
  assert_true(@session.workspace_state_schema_version == 1, msg="schema v1")
  // ADR-013/ADR-014: the state protocol token also carries structure@2.
  assert_true(
    @session.workspace_state_prompt_version ==
    "page-json@1+citation-render@1+structure@2",
    msg="prompt version combines PageJson schema + citation-render contract + structure@2",
  )
  assert_true(
    @session.workspace_state_prompt_version ==
    @session.OutputFormat::PageJson.protocol_version(),
    msg="workspace state protocol is derived from the PageJson protocol",
  )
  assert_true(@session.workspace_state_index_schema == 1, msg="index schema v1")
}

// ---------------------------------------------------------------------------
// Decoder: corruption and versioning
// ---------------------------------------------------------------------------

///|
test "the minimal canonical state document decodes" {
  let state = match @session.parse_workspace_state(state_min_json()) {
    Ok(state) => state
    Err(e) => fail("minimal state must decode: " + e.message())
  }
  assert_true(state.schema_version == 1, msg="schema version")
  assert_true(state.snapshot_id == "snap-1", msg="snapshot id")
  assert_true(!state.complete, msg="not complete")
  assert_true(state.pages.length() == 0, msg="no pages")
  inspect(state.to_json(), content=state_min_json())
}

///|
test "invalid JSON and duplicate keys are explicit corruption errors" {
  for
    text in [
      "not json at all",
      "",
      "{",
      "{\"schema_version\":1,]",
      state_min_json() + " trailing",
      "{\"schema_version\":1,\"schema_version\":1}",
    ] {
    match @session.parse_workspace_state(text) {
      Ok(_) => fail("invalid state must not decode: " + text)
      Err(@session.WorkspaceStateError::InvalidJson(detail)) =>
        assert_true(detail.length() > 0, msg="diagnostic detail present")
      Err(e) =>
        fail("expected InvalidJson for '" + text + "', got " + e.message())
    }
  }
}

///|
test "a missing schema_version is reported explicitly" {
  let text = state_replace(state_min_json(), "\"schema_version\":1,", "")
  match @session.parse_workspace_state(text) {
    Ok(_) => fail("a state without schema_version must be rejected")
    Err(@session.WorkspaceStateError::MissingSchemaVersion) => ()
    Err(e) => fail("expected MissingSchemaVersion, got " + e.message())
  }
}

///|
test "future schema majors are rejected, never reinterpreted" {
  let text = state_replace(
    state_min_json(),
    "\"schema_version\":1",
    "\"schema_version\":2",
  )
  match @session.parse_workspace_state(text) {
    Ok(_) => fail("a future major must be rejected")
    Err(@session.WorkspaceStateError::FutureSchemaVersion(version)) =>
      assert_true(version == 2, msg="reported version")
    Err(e) => fail("expected FutureSchemaVersion, got " + e.message())
  }
  let zero = state_replace(
    state_min_json(),
    "\"schema_version\":1",
    "\"schema_version\":0",
  )
  match @session.parse_workspace_state(zero) {
    Ok(_) => fail("schema version 0 must be rejected")
    Err(@session.WorkspaceStateError::InvalidSchemaVersion(version)) =>
      assert_true(version == 0, msg="reported version")
    Err(e) => fail("expected InvalidSchemaVersion, got " + e.message())
  }
}

///|
test "missing required fields and violated invariants are invalid-field errors" {
  let cases : Array[String] = [
    // Missing required identity.
    state_replace(state_min_json(), "\"plan_hash\":\"plan-1\",", ""),
    state_replace(state_min_json(), "\"snapshot_id\":\"snap-1\",", ""),
    state_replace(state_min_json(), "\"prompt_version\":\"page-json@1\",", ""),
    // complete=true with no pages.
    state_replace(state_min_json(), "\"complete\":false", "\"complete\":true"),
    // A wrong field type.
    state_replace(state_min_json(), "\"complete\":false", "\"complete\":\"no\""),
    // A wrong index schema.
    state_replace(state_min_json(), "\"index_schema\":1", "\"index_schema\":2"),
  ]
  for text in cases {
    match @session.parse_workspace_state(text) {
      Ok(_) => fail("invalid state must not decode: " + text)
      Err(@session.WorkspaceStateError::InvalidField(detail)) =>
        assert_true(detail.length() > 0, msg="diagnostic detail present")
      Err(e) =>
        fail("expected InvalidField for '" + text + "', got " + e.message())
    }
  }
}

///|
test "page-level invariants are enforced while decoding" {
  let generated_page = "\"pages\":{\"modules/auth\":{" +
    "\"status\":\"generated\",\"source_commit\":\"abc\"," +
    "\"last_generated_hash\":\"h1\",\"observed_hash\":\"h1\"," +
    "\"generation_fingerprint\":\"f1\",\"pending_regeneration\":false," +
    "\"deps\":[],\"summary_hash\":null}}"
  let good = state_replace(state_min_json(), "\"pages\":{}", generated_page)
  let state = match @session.parse_workspace_state(good) {
    Ok(state) => state
    Err(e) => fail("a fully specified page must decode: " + e.message())
  }
  assert_true(state.pages.length() == 1, msg="one page")
  assert_true(state.pages[0].last_generated_hash == Some("h1"), msg="hash kept")
  // Unknown status token.
  let unknown_status = state_replace(
    good, "\"status\":\"generated\"", "\"status\":\"preserved\"",
  )
  match @session.parse_workspace_state(unknown_status) {
    Ok(_) => fail("an unknown page status must be rejected")
    Err(@session.WorkspaceStateError::InvalidField(detail)) =>
      assert_true(detail.contains("status"), msg=detail)
    Err(e) => fail("expected InvalidField, got " + e.message())
  }
  // Generated page without its hash.
  let no_hash = state_replace(
    good, "\"last_generated_hash\":\"h1\",\"observed_hash\":\"h1\",", "",
  )
  match @session.parse_workspace_state(no_hash) {
    Ok(_) => fail("a generated page without a hash must be rejected")
    Err(@session.WorkspaceStateError::InvalidField(detail)) =>
      assert_true(detail.contains("last_generated_hash"), msg=detail)
    Err(e) => fail("expected InvalidField, got " + e.message())
  }
  // Inconsistent pending flag for a generated page.
  let pending = state_replace(
    good, "\"pending_regeneration\":false", "\"pending_regeneration\":true",
  )
  match @session.parse_workspace_state(pending) {
    Ok(_) => fail("an inconsistent pending flag must be rejected")
    Err(@session.WorkspaceStateError::InvalidField(detail)) =>
      assert_true(detail.contains("pending_regeneration"), msg=detail)
    Err(e) => fail("expected InvalidField, got " + e.message())
  }
  // Dependency order is canonicalized: deps have no semantic order, so an
  // additively re-ordered list decodes and re-renders sorted by path.
  let unsorted = state_replace(
    good, "\"deps\":[]", "\"deps\":[{\"path\":\"src/b.mbt\",\"hash\":\"hb\"},{\"path\":\"src/a.mbt\",\"hash\":\"ha\"}]",
  )
  let normalized = match @session.parse_workspace_state(unsorted) {
    Ok(state) => state
    Err(e) =>
      fail("unsorted deps must be canonicalized, not rejected: " + e.message())
  }
  assert_true(normalized.pages[0].deps.length() == 2, msg="both deps kept")
  inspect(normalized.pages[0].deps[0].path, content="src/a.mbt")
}

///|
test "unknown additive fields are ignored for minor-version compatibility" {
  let extended = state_replace(
    state_min_json(),
    "{\"schema_version\":1,",
    "{\"schema_version\":1,\"future_minor_field\":{\"nested\":[1,2,3]},",
  )
  let state = match @session.parse_workspace_state(extended) {
    Ok(state) => state
    Err(e) => fail("additive unknown fields must be ignored: " + e.message())
  }
  // The canonical re-render drops the unknown field: additive input stays
  // readable, canonical output stays stable.
  inspect(state.to_json(), content=state_min_json())
}

///|
test "hash mismatches are detected against the committed content digest" {
  let text = state_min_json()
  let digest = @local.state_file_digest(text)
  match @session.parse_workspace_state_checked(text, digest) {
    Ok(_) => ()
    Err(e) => fail("the matching digest must be accepted: " + e.message())
  }
  match @session.parse_workspace_state_checked(text, "0000000000000000") {
    Ok(_) => fail("a mismatched digest must be rejected")
    Err(@session.WorkspaceStateError::HashMismatch(detail)) =>
      assert_true(detail.contains("0000000000000000"), msg=detail)
    Err(e) => fail("expected HashMismatch, got " + e.message())
  }
}

// ---------------------------------------------------------------------------
// Builder: GenerateReport -> schema v1
// ---------------------------------------------------------------------------

///|
test "a complete generate builds a complete, deterministic canonical state" {
  let (session, _model) = fake_session()
  let report = must(
    session.generate(base_opts("run-state-complete"), rc()),
    "generate",
  )
  assert_true(!report.partial, msg="the fake run is complete")
  let state = match
    @session.generate_workspace_state(
      report,
      "model-x",
      "provider-x",
      "en",
      None,
    ) {
    Ok(state) => state
    Err(e) => fail("building the state failed: " + e.message())
  }
  assert_true(state.complete, msg="complete run -> complete state")
  assert_true(state.last_complete_commit == None, msg="local dir has no commit")
  assert_true(state.commit == None, msg="local dir has no commit")
  // ADR-015: the state records the explicit missing-commit reason additively.
  assert_true(
    state.commit_reason == Some("local-directory-no-commit"),
    msg="local dir state records commit_reason=local-directory-no-commit",
  )
  assert_true(
    report.output_format == @session.OutputFormat::PageJson,
    msg="the default generate runs the PageJson protocol",
  )
  assert_true(
    state.prompt_version == "page-json@1+citation-render@1+structure@2",
    msg="PageJson state records the combined protocol token including structure@2 (ADR-013/014)",
  )
  assert_true(
    state.generation_policy_hash ==
    @usecases.generation_policy_hash_for(
      @session.OutputFormat::PageJson,
      "model-x",
      "provider-x",
      "en",
    ),
    msg="state policy hash uses the PageJson protocol",
  )
  let mut saw_fallback = false
  for warning in report.warnings {
    if warning.contains("output format markdown fallback") {
      saw_fallback = true
    }
  }
  assert_true(
    !saw_fallback,
    msg="PageJson run emits no retired Markdown-fallback warning",
  )
  assert_true(
    state.snapshot_id == report.snapshot.snapshot_id(),
    msg="snapshot id",
  )
  assert_true(state.pages.length() > 0, msg="pages recorded")
  let json = state.to_json()
  // Deterministic canonical form: parse -> render is byte-identical.
  let reparsed = match @session.parse_workspace_state(json) {
    Ok(state) => state
    Err(e) => fail("the built state must decode: " + e.message())
  }
  inspect(reparsed.to_json(), content=json)
  // No machine state / secrets / absolute paths in the committed artifact.
  for
    forbidden in [
      "C:\\", "/home/", "/tmp/", "password", "api_key", "token=", "run-id",
    ] {
    assert_false(
      json.contains(forbidden),
      msg="state must not contain '" + forbidden + "': " + json,
    )
  }
  assert_true(
    json.contains("\"schema_version\":1") &&
    json.contains("\"generation_policy_hash\"") &&
    json.contains("\"pages\":{"),
    msg="canonical keys present: " + json,
  )
  // Page provenance is real: generated pages carry their content hash.
  for page in state.pages {
    assert_true(
      page.status == @runner.StatePageStatus::Generated,
      msg="every page generated",
    )
    assert_true(
      page.last_generated_hash == page.observed_hash,
      msg="freshly published pages observe their generated content",
    )
    assert_true(page.last_generated_hash != None, msg="hash recorded")
    assert_true(page.generation_fingerprint != None, msg="fingerprint recorded")
    assert_false(page.pending_regeneration, msg="nothing pending")
  }
  session.close()
}

///|
/// A multi-package fake repository (root manifest + two packages) so a partial
/// run can accept some pages and fail others.
fn state_multi_package_git() -> @spi.FakeGitAccess {
  let files : Array[@spi.FakeFile] = [
    @spi.FakeFile::{
      path: "README.md",
      content: @encoding/utf8.encode("# Demo\n\nRoot repository.\n").to_array(),
    },
    @spi.FakeFile::{
      path: "package.json",
      content: @encoding/utf8.encode("{\"name\":\"root-demo\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/package.json",
      content: @encoding/utf8.encode("{\"name\":\"a\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/a/src/a.mbt",
      content: @encoding/utf8.encode("pub fn a() -> Int { 1 }\n").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/package.json",
      content: @encoding/utf8.encode("{\"name\":\"b\"}").to_array(),
    },
    @spi.FakeFile::{
      path: "packages/b/src/b.mbt",
      content: @encoding/utf8.encode("pub fn b() -> Int { 2 }\n").to_array(),
    },
  ]
  match @spi.FakeGitAccess::make(files, None, None) {
    Ok(git) => git
    Err(e) => abort("multi-package fake git: " + e.message())
  }
}

///|
test "an incomplete generate records pending pages and keeps the last complete commit" {
  // One model response for a multi-page plan: the first page succeeds, the rest
  // fail, so the frozen use case returns a partial report with real provenance.
  let git = state_multi_package_git()
  let model = @spi.RecordingModelProvider::make(model_caps(), [
    model_resp("# Demo\n\nRoot page body"),
  ])
  let embedding = @spi.RecordingEmbeddingProvider::make(emb_caps(), [])
  let session = @session.Session::open(
    @session.SessionConfig::make("model-x", "provider-x", "en"),
    git,
    LjCompatModel::make(model),
    embedding,
  )
  let report = must(
    session.generate(base_opts("run-state-partial"), rc()),
    "generate",
  )
  assert_true(report.partial, msg="a mixed run is partial")
  assert_true(
    report.plan.included_count() > report.accepted_count(),
    msg="some planned pages did not get generated",
  )
  // A previous complete state whose last complete commit must be preserved.
  let previous = @session.WorkspaceState::make(
    1,
    Some("commit-old"),
    "snap-old",
    Some("commit-old"),
    true,
    "plan-old",
    "policy-old",
    "page-json@1",
    1,
    [
      @session.WorkspaceStatePage::{
        page_id: "old/page",
        status: @runner.StatePageStatus::Generated,
        source_commit: Some("commit-old"),
        last_generated_hash: Some("hash-old"),
        observed_hash: Some("hash-old"),
        generation_fingerprint: Some("fp-old"),
        pending_regeneration: false,
        deps: [],
        summary_hash: None,
        compact_min_chars: None,
      },
    ],
  )
  let previous_state = match previous {
    Ok(state) => state
    Err(e) => fail("previous state fixture: " + e.message())
  }
  let state = match
    @session.generate_workspace_state(
      report,
      "model-x",
      "provider-x",
      "en",
      Some(previous_state),
    ) {
    Ok(state) => state
    Err(e) => fail("building the partial state failed: " + e.message())
  }
  assert_false(state.complete, msg="a partial run is never complete")
  assert_true(
    state.last_complete_commit == Some("commit-old"),
    msg="the last complete commit survives a partial run",
  )
  assert_true(state.pages.length() > 0, msg="attempted pages are recorded")
  let mut generated = 0
  let mut failed = 0
  for page in state.pages {
    match page.status {
      @runner.StatePageStatus::Generated => {
        generated = generated + 1
        assert_false(page.pending_regeneration, msg="generated pages are done")
        assert_true(page.last_generated_hash != None, msg="generated hash")
      }
      _ => {
        failed = failed + 1
        assert_true(
          page.pending_regeneration,
          msg="unfinished pages are pending",
        )
        assert_true(page.last_generated_hash == None, msg="no published hash")
      }
    }
  }
  assert_true(generated >= 1, msg="at least one page was generated")
  assert_true(failed >= 1, msg="at least one page failed")
  session.close()
}

///|
test "state maker rejects internal inconsistencies" {
  let page = @session.WorkspaceStatePage::{
    page_id: "modules/auth",
    status: @runner.StatePageStatus::Failed,
    source_commit: None,
    last_generated_hash: None,
    observed_hash: None,
    generation_fingerprint: None,
    pending_regeneration: true,
    deps: [],
    summary_hash: None,
    compact_min_chars: None,
  }
  // complete=true with a pending page.
  match
    @session.WorkspaceState::make(
      1,
      None,
      "snap",
      None,
      true,
      "plan",
      "policy",
      "page-json@1",
      1,
      [page],
    ) {
    Ok(_) => fail("complete=true with a pending page must be rejected")
    Err(@session.WorkspaceStateError::InvalidField(detail)) =>
      assert_true(detail.contains("complete"), msg=detail)
    Err(e) => fail("expected InvalidField, got " + e.message())
  }
  // Duplicate page ids.
  match
    @session.WorkspaceState::make(
      1,
      None,
      "snap",
      None,
      false,
      "plan",
      "policy",
      "page-json@1",
      1,
      [page, page],
    ) {
    Ok(_) => fail("duplicate page ids must be rejected")
    Err(@session.WorkspaceStateError::InvalidField(detail)) =>
      assert_true(detail.contains("duplicate"), msg=detail)
    Err(e) => fail("expected InvalidField, got " + e.message())
  }
  // Missing snapshot identity.
  match
    @session.WorkspaceState::make(
      1,
      None,
      "",
      None,
      false,
      "plan",
      "policy",
      "page-json@1",
      1,
      [page],
    ) {
    Ok(_) => fail("an empty snapshot id must be rejected")
    Err(@session.WorkspaceStateError::InvalidField(detail)) =>
      assert_true(detail.contains("snapshot_id"), msg=detail)
    Err(e) => fail("expected InvalidField, got " + e.message())
  }
}

// ---------------------------------------------------------------------------
// Read entry: real file system
// ---------------------------------------------------------------------------

///|
async test "the read entry returns None on a fresh workspace" {
  let dir = @fs.tmpdir(prefix="moonwiki-state-read-fresh-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  match @session.read_workspace_state_async(dir) {
    Ok(None) => ()
    Ok(Some(_)) => fail("a fresh workspace has no state")
    Err(e) => fail("a fresh workspace must not fail: " + e.message())
  }
}

///|
async test "the read entry round-trips a published state and rejects corruption" {
  let dir = @fs.tmpdir(prefix="moonwiki-state-read-roundtrip-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  state_write(dir, state_min_json())
  let state = match @session.read_workspace_state_async(dir) {
    Ok(Some(state)) => state
    Ok(None) => fail("the written state was reported missing")
    Err(e) => fail("reading a valid state failed: " + e.message())
  }
  inspect(state.to_json(), content=state_min_json())
  // A corrupt state is an explicit error with a rebuild path, and the file is
  // left untouched for diagnosis.
  state_write(dir, "{ this is not json")
  match @session.read_workspace_state_async(dir) {
    Ok(_) => fail("a corrupt state must not be silently accepted")
    Err(@session.SessionError::InvalidInput(message)) => {
      assert_true(message.contains("state"), msg=message)
      assert_true(message.contains("rebuild"), msg=message)
      assert_true(
        message.contains(".moonwiki/state.json"),
        msg="the rebuild path names the file: " + message,
      )
    }
    Err(e) => fail("expected InvalidInput, got " + e.kind())
  }
  match state_read_opt(dir) {
    Some(text) =>
      assert_true(
        text == "{ this is not json",
        msg="the corrupt file must not be rewritten",
      )
    None => fail("the corrupt state file disappeared")
  }
}

///|
async test "the read entry rejects a future schema major with guidance" {
  let dir = @fs.tmpdir(prefix="moonwiki-state-read-future-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  state_write(
    dir,
    state_replace(
      state_min_json(),
      "\"schema_version\":1",
      "\"schema_version\":9",
    ),
  )
  match @session.read_workspace_state_async(dir) {
    Ok(_) => fail("a future major must be rejected")
    Err(@session.SessionError::InvalidInput(message)) => {
      assert_true(message.contains("9"), msg=message)
      assert_true(message.contains("newer"), msg=message)
      assert_true(message.contains("rebuild"), msg=message)
    }
    Err(e) => fail("expected InvalidInput, got " + e.kind())
  }
}

// ---------------------------------------------------------------------------
// Publish wiring: state is the terminal marker and is guarded
// ---------------------------------------------------------------------------

///|
async test "a generate publish writes the state as the last target and reads it back" {
  let dir = @fs.tmpdir(prefix="moonwiki-state-publish-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let state = match @session.parse_workspace_state(state_min_json()) {
    Ok(state) => state
    Err(e) => fail("state fixture: " + e.message())
  }
  let artifacts : Array[@session.PublishArtifact] = [
    @session.PublishArtifact::{
      relative: "wiki/00-overview.md",
      content: "# Overview\n",
    },
    @session.PublishArtifact::{
      relative: @session.workspace_state_relative,
      content: state.to_json(),
    },
  ]
  let report = match
    @session.commit_generation_artifacts_async(
      dir, "run-state-publish", artifacts, @session.workspace_state_relative,
    ) {
    Ok(report) => report
    Err(e) => fail("state publish failed: " + e.message())
  }
  assert_true(
    report.state_relative == @session.workspace_state_relative,
    msg="state is the terminal marker",
  )
  assert_true(report.target_count == 2, msg="both targets published")
  match @session.read_workspace_state_async(dir) {
    Ok(Some(actual)) => inspect(actual.to_json(), content=state_min_json())
    Ok(None) => fail("the published state is not readable")
    Err(e) => fail("reading the published state failed: " + e.message())
  }
}

///|
async test "a corrupt existing state stops a generate publish before it overwrites" {
  let dir = @fs.tmpdir(prefix="moonwiki-state-publish-guard-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  state_write(dir, "definitely not json")
  let artifacts : Array[@session.PublishArtifact] = [
    @session.PublishArtifact::{
      relative: "wiki/00-overview.md",
      content: "# Overview\n",
    },
    @session.PublishArtifact::{
      relative: @session.workspace_state_relative,
      content: state_min_json(),
    },
  ]
  match
    @session.commit_generation_artifacts_async(
      dir, "run-state-guard", artifacts, @session.workspace_state_relative,
    ) {
    Ok(_) => fail("a corrupt existing state must block the publish")
    Err(@session.SessionError::InvalidInput(message)) => {
      assert_true(message.contains("rebuild"), msg=message)
      assert_true(message.contains(".moonwiki/state.json"), msg=message)
    }
    Err(e) => fail("expected InvalidInput, got " + e.kind())
  }
  // Nothing was published and the corrupt file is preserved for diagnosis.
  assert_false(
    @fs.exists(dir + "/wiki/00-overview.md"),
    msg="no artifact written after the guard",
  )
  match state_read_opt(dir) {
    Some(text) =>
      assert_true(text == "definitely not json", msg="corrupt state preserved")
    None => fail("corrupt state file disappeared")
  }
  assert_false(
    @fs.exists(dir + "/.moonwiki/txn/staging"),
    msg="no transaction tree created by a guarded publish",
  )
}

///|
async test "an index publish keeps the manifest marker and never rewrites the state" {
  let dir = @fs.tmpdir(prefix="moonwiki-state-index-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  // A future-major state would block a generate publish, but index rebuild only
  // refreshes the retrieval index (architecture section 6.3): it must leave the
  // page-generation state untouched.
  state_write(
    dir,
    state_replace(
      state_min_json(),
      "\"schema_version\":1",
      "\"schema_version\":9",
    ),
  )
  let artifacts : Array[@session.PublishArtifact] = [
    @session.PublishArtifact::{
      relative: ".moonwiki/index/chunks.jsonl",
      content: "{}\n",
    },
    @session.PublishArtifact::{
      relative: ".moonwiki/index/manifest.json",
      content: "{\"index_mode\":\"bm25\"}",
    },
  ]
  match
    @session.commit_generation_artifacts_async(
      dir, "run-index-only", artifacts, ".moonwiki/index/manifest.json",
    ) {
    Ok(report) => assert_true(report.target_count == 2, msg="index published")
    Err(e) =>
      fail("an index publish must not touch the page state: " + e.message())
  }
  match state_read_opt(dir) {
    Some(text) =>
      assert_true(text.contains("\"schema_version\":9"), msg="state untouched")
    None => fail("the page state must not be removed by an index publish")
  }
}

// ---------------------------------------------------------------------------
// ADR-016: persisted citation policy
// ---------------------------------------------------------------------------

///|
test "citation policy is additive: old state decodes without it, canonical writer emits null" {
  // A pre-ADR-016 state has no citation_policy member at all.
  let legacy = state_replace(state_min_json(), "\"citation_policy\":null,", "")
  let state = match @session.parse_workspace_state(legacy) {
    Ok(state) => state
    Err(e) => fail("legacy state must still decode: " + e.message())
  }
  assert_true(
    state.citation_policy == None,
    msg="missing policy decodes to None",
  )
  // The canonical writer always emits the additive member (null when absent).
  let canonical = state.to_json()
  // ADR-015 adds the additive `commit_reason` member between citation_policy
  // and pages, so the canonical sequence now carries both members.
  assert_true(
    canonical.contains(
      ",\"citation_policy\":null,\"commit_reason\":null,\"pages\":{",
    ),
    msg="canonical state emits citation_policy:null and commit_reason:null: " +
      canonical,
  )
  let reparsed = match @session.parse_workspace_state(canonical) {
    Ok(value) => value
    Err(e) => fail("canonical state must round-trip: " + e.message())
  }
  assert_true(reparsed.citation_policy == None, msg="null policy stays None")
}

///|
test "citation policy round-trips with a fixed canonical key order" {
  let policy = match
    @session.WorkspaceCitationPolicy::make(
      "remote",
      2,
      Some("https://host/org/repo"),
      Some("abc123"),
      7500,
    ) {
    Ok(value) => value
    Err(e) => fail("valid policy rejected: " + e.message())
  }
  let state = match
    @session.WorkspaceState::make(
      1,
      Some("abc123"),
      "snap",
      None,
      false,
      "plan",
      "policy",
      "page-json@1",
      1,
      [],
      citation_policy=policy,
    ) {
    Ok(value) => value
    Err(e) => fail("state with citation policy rejected: " + e.message())
  }
  let expected = "{\"schema_version\":1,\"commit\":\"abc123\",\"snapshot_id\":\"snap\"," +
    "\"last_complete_commit\":null,\"complete\":false,\"plan_hash\":\"plan\"," +
    "\"generation_policy_hash\":\"policy\",\"prompt_version\":\"page-json@1\"," +
    "\"index_schema\":1,\"citation_policy\":{\"mode\":\"remote\"," +
    "\"output_dir_depth\":2,\"remote_base\":\"https://host/org/repo\"," +
    "\"resolved_commit\":\"abc123\",\"min_source_citation_ratio_bps\":7500}," +
    // ADR-015 additive commit_reason (null when a commit is present).
    "\"commit_reason\":null,\"pages\":{}}"
  inspect(state.to_json(), content=expected)
  let decoded = match @session.parse_workspace_state(expected) {
    Ok(value) => value
    Err(e) => fail("policy state must decode: " + e.message())
  }
  assert_true(
    decoded.citation_policy == Some(policy),
    msg="policy fields round-trip",
  )
}

///|
test "citation policy rejects credentials, unsafe bases, bad modes and bad ranges" {
  let cases : Array[(String, Int32, String?, String?, Int32, String)] = [
    (
      "remote",
      1,
      Some("https://user:pass@host/repo"),
      Some("abc"),
      6000,
      "credentials",
    ),
    (
      "remote",
      1,
      Some("https://host/repo?token=secret"),
      Some("abc"),
      6000,
      "query",
    ),
    (
      "remote",
      1,
      Some("https://host/repo/"),
      Some("abc"),
      6000,
      "trailing slash",
    ),
    ("remote", 1, Some("ftp://host/repo"), Some("abc"), 6000, "scheme"),
    ("remote", 1, None, Some("abc"), 6000, "missing base"),
    ("remote", 1, Some("https://host/repo"), None, 6000, "missing commit"),
    ("bogus", 1, None, None, 6000, "mode"),
    ("relative", -1, None, None, 6000, "negative depth"),
    ("relative", 1, None, None, 10001, "ratio"),
  ]
  for case in cases {
    match
      @session.WorkspaceCitationPolicy::make(
        case.0,
        case.1,
        case.2,
        case.3,
        case.4,
      ) {
      Ok(_) => fail("invalid policy accepted (" + case.5 + ")")
      Err(@session.WorkspaceStateError::InvalidField(detail)) =>
        assert_true(detail.length() > 0, msg="diagnostic present for " + case.5)
      Err(e) =>
        fail("expected InvalidField for " + case.5 + ", got " + e.message())
    }
  }
}

///|
test "ADR-027 state round-trips compact_min_chars and rejects non-positive values" {
  let state = match
    @session.WorkspaceState::make(
      1,
      None,
      "snap",
      None,
      true,
      "plan",
      "policy",
      "page-json@1+citation-render@1+structure@2",
      1,
      [
        @session.WorkspaceStatePage::{
          page_id: "architecture/widget",
          status: @runner.StatePageStatus::Generated,
          source_commit: None,
          last_generated_hash: Some("hash"),
          observed_hash: Some("hash"),
          generation_fingerprint: Some("fp"),
          pending_regeneration: false,
          deps: [],
          summary_hash: None,
          compact_min_chars: Some(5_792),
        },
      ],
    ) {
    Ok(state) => state
    Err(e) => fail("state fixture: " + e.message())
  }
  let json = state.to_json()
  assert_true(
    json.contains("\"compact_min_chars\":5792"),
    msg="compact_min_chars is serialized: " + json,
  )
  let reparsed = match @session.parse_workspace_state(json) {
    Ok(value) => value
    Err(e) => fail("compact state failed to parse: " + e.message())
  }
  assert_true(
    reparsed.pages[0].compact_min_chars == Some(5_792),
    msg="compact_min_chars round-trips",
  )
  let bad = json.replace_all(
    old="\"compact_min_chars\":5792",
    new="\"compact_min_chars\":0",
  )
  match @session.parse_workspace_state(bad) {
    Ok(_) => abort("zero compact_min_chars must be rejected")
    Err(_) => ()
  }
}
