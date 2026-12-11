// Blackbox L1/L4 security tests for api:session@v2 (task-1).
//
// These cover the *write-out* half of architecture §9.3 double rejection and
// the API-level malicious-output gate:
//   1. the durable publish transaction rejects traversal / absolute / reserved /
//      trailing-dot targets and NUL-bearing content BEFORE creating a workspace
//      (nothing is written anywhere);
//   2. a pre-existing symlink/reparse point on the target path is not followed;
//   3. Session::validate rejects forged evidence ids and raw HTML from a model;
//   4. mermaid_fence_errors rejects click/directive/unsupported charts;
//   5. mask_secret never reconstructs a credential.
//
// Offline and deterministic: fake git/model providers plus real temporary
// directories; no network, no real model, no clock.

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

///|
fn sec_artifact(
  relative : String,
  content : String,
) -> @session.PublishArtifact {
  @session.PublishArtifact::{ relative, content, }
}

///|
async fn sec_mkdir(path : String) -> Unit {
  @fs.mkdir(path, recursive=true, allow_existing=true) catch {
    err => fail("cannot create " + path + ": " + err.to_string())
  }
}

// ---------------------------------------------------------------------------
// 1. Write-out path/content rejection (nothing is written)
// ---------------------------------------------------------------------------

///|
async test "publish rejects traversal, absolute, reserved and NUL targets" {
  let work = @fs.tmpdir(prefix="moonwiki-api-security-")
  defer @fs.remove(work, recursive=true, allow_missing=true)
  // The workspace root deliberately does not exist yet: an invalid publish is
  // validated before the transaction exists, so it must not create it.
  let root = work + "/workspace"
  let state = ".moonwiki/state.json"
  let cases : Array[(Array[@session.PublishArtifact], String)] = [
    (
      [sec_artifact("../escape.md", "# escape\n"), sec_artifact(state, "{}")],
      state,
    ),
    (
      [
        sec_artifact("/absolute.md", "# abs\n"),
        sec_artifact("report.json", "{}"),
      ],
      "report.json",
    ),
    (
      [
        sec_artifact("wiki/../../escape.md", "# escape\n"),
        sec_artifact("report.json", "{}"),
      ],
      "report.json",
    ),
    (
      [
        sec_artifact("wiki/CON/page.md", "# device\n"),
        sec_artifact("report.json", "{}"),
      ],
      "report.json",
    ),
    (
      [
        sec_artifact("wiki/notes./page.md", "# dot\n"),
        sec_artifact("report.json", "{}"),
      ],
      "report.json",
    ),
    (
      [
        sec_artifact("wiki.md", "nul\u{0}byte\n"),
        sec_artifact("report.json", "{}"),
      ],
      "report.json",
    ),
    ([sec_artifact("wiki.md", "# ok\n")], "../state.json"),
  ]
  for case in cases {
    match
      @session.commit_generation_artifacts_async(
        root,
        "run-bad",
        case.0,
        case.1,
      ) {
      Ok(_) => fail("an invalid publish must be rejected")
      Err(e) =>
        assert_true(
          e is @session.SessionError::InvalidInput(_),
          msg="invalid publish maps to InvalidInput: " + e.message(),
        )
    }
    // Rejected before the transaction exists: no workspace, no artifacts.
    assert_false(
      @fs.exists(root),
      msg="a rejected publish must not touch the workspace",
    )
  }
}

// ---------------------------------------------------------------------------
// 2. symlink / reparse point on the target path is not followed
// ---------------------------------------------------------------------------

///|
async test "publish refuses to write through a symlink/reparse point" {
  let work = @fs.tmpdir(prefix="moonwiki-api-security-link-")
  defer @fs.remove(work, recursive=true, allow_missing=true)
  let root = work + "/workspace"
  let outside = work + "/outside"
  sec_mkdir(root)
  sec_mkdir(outside)
  // On Windows this creates an NTFS junction (no admin privilege needed); if
  // the platform refuses, the fixture cannot run here and is skipped.
  @fs.symlink(target=outside, root + "/wiki") catch {
    _ => return
  }
  let artifacts : Array[@session.PublishArtifact] = [
    sec_artifact("wiki/page.md", "# Page\n\nescape attempt\n"),
    sec_artifact(".moonwiki/state.json", "{}"),
  ]
  match
    @session.commit_generation_artifacts_async(
      root, "run-link", artifacts, ".moonwiki/state.json",
    ) {
    Ok(_) => fail("a write through a symlink/reparse point must fail")
    Err(_) => ()
  }
  assert_false(
    @fs.exists(outside + "/page.md"),
    msg="nothing may be written outside the workspace",
  )
}

// ---------------------------------------------------------------------------
// 3. Malicious model output is rejected by the validate gate
// ---------------------------------------------------------------------------

///|
fn sec_page_code(
  report : @usecases.ValidateReport,
  code : @document.ValidationCode,
) -> Bool {
  for issue in report.merged.errors() {
    if issue.code() == code {
      return true
    }
  }
  false
}

///|
test "validate gate rejects forged evidence ids and raw HTML" {
  let (session, _model) = fake_session()
  let snapshot = match
    session.rebuild_index(index_opts("sec-validate-idx"), rc()) {
    Ok(report) => report.snapshot
    Err(e) => abort("fixture index: " + e.message())
  }
  let forged = "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[\"ev-forged\"]}]}"
  let pages : Array[@usecases.ValidatePageInput] = [
    {
      page_id: "forged.md",
      markdown: "# Forged\n\nclaim",
      ir_json: Some(forged),
    },
    {
      page_id: "html.md",
      markdown: "# H\n\n<script>alert(1)</script>",
      ir_json: None,
    },
  ]
  // Reference validation only runs when an evidence pool is supplied; a single
  // (non-forged) entry is enough to enable the whitelist check.
  let real_path = match @model.RepoPath::parse("README.md") {
    Ok(p) => p
    Err(e) => abort("fixture path: " + e.message())
  }
  let real_evidence = match
    @model.Evidence::make("ev-real", real_path, 1, 2, "h", "fp") {
    Ok(e) => e
    Err(e) => abort("fixture evidence: " + e.message())
  }
  let opts = @usecases.ValidateOptions::{
    run_id: "sec-validate",
    pages,
    snapshot: Some(snapshot),
    evidence: [real_evidence],
    allowed_paths: [],
  }
  let report = match session.validate(opts, rc()) {
    Ok(r) => r
    Err(e) => abort("validate: " + e.message())
  }
  assert_true(!report.is_ok, msg="malicious pages block the wiki")
  for page in report.page_results {
    assert_true(!page.is_ok, msg="every malicious page is rejected")
  }
  assert_true(
    sec_page_code(report, @document.UnknownEvidenceId),
    msg="forged evidence id reported",
  )
  assert_true(
    sec_page_code(report, @document.UnsafeLink),
    msg="raw HTML reported",
  )
  session.close()
}

// ---------------------------------------------------------------------------
// 4. Restricted Mermaid charts are rejected at the API boundary
// ---------------------------------------------------------------------------

///|
test "mermaid_fence_errors rejects click, directives and unsupported kinds" {
  let rejected : Array[String] = [
    "# t\n\n```mermaid\npie\n  \"a\": 1\n```\n", "# t\n\n```mermaid\nflowchart TD\n  A --> B\n  click A \"javascript:alert(1)\"\n```\n",
    "# t\n\n```mermaid\nflowchart TD\n  A --> B\n  %%{init: {theme: dark}}%%\n```\n",
    "# t\n\n```mermaid\nflowchart TD\n  A[<script>alert(1)</script>]\n```\n", "# t\n\n```mermaid\nflowchart TD\n  A --> B\n",
  ]
  for markdown in rejected {
    assert_true(
      @session.mermaid_fence_errors(markdown).length() > 0,
      msg="chart must be rejected: " + markdown,
    )
  }
  assert_true(
    @session.mermaid_fence_errors(
      "# t\n\n```mermaid\nflowchart TD\n  A --> B\n```\n",
    ).length() ==
    0,
    msg="supported chart accepted",
  )
}

// ---------------------------------------------------------------------------
// 5. Credential masking never reconstructs the secret
// ---------------------------------------------------------------------------

///|
test "mask_secret keeps only a non-reconstructable suffix" {
  let secret = "sk-live-0123456789abcdef"
  let masked = @session.mask_secret(secret)
  assert_true(masked.has_prefix("***"), msg="mask marker present")
  assert_true(!masked.contains("sk-live-0123"), msg="prefix hidden")
  assert_true(!masked.contains(secret), msg="secret not present")
  assert_true(
    @session.mask_secret("abc") == "***",
    msg="short secrets are fully hidden",
  )
}
