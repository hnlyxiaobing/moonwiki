// Blackbox tests for `mw init --ci <template>` (ADR-066): additive parsing,
// offline rendering through the injected FileSystem, idempotency and credential
// boundaries. All tests are offline: no network, no model, no process spawn.

///|
fn ci_test_has_line(lines : Array[String], needle : String) -> Bool {
  for line in lines {
    if line.contains(needle) {
      return true
    }
  }
  false
}

///|
fn ci_test_file(files : Array[(String, String)], path : String) -> String? {
  for (p, content) in files {
    if p == path {
      return Some(content)
    }
  }
  None
}

///|
fn ci_test_version() -> String {
  let (io, out, _err) = @cli.capturing_stdio()
  @cli.print_version(io)
  let line = if out.length() > 0 { out[0] } else { "" }
  match line.find("moonwiki ") {
    Some(i) => line[i + 9:].to_owned().trim().to_owned()
    None => line.trim().to_owned()
  }
}

///|
fn ci_test_parse_init_ci(args : Array[String]) -> String? {
  match @cli.parse_args(args) {
    Ok(@cli.Command::InitCi(template)) => Some(template)
    Ok(_) => None
    Err(_) => None
  }
}

///|
test "ci init parse: github/gitlab valid, no args unchanged, globals compatible" {
  assert_eq(
    ci_test_parse_init_ci(["mw", "init", "--ci", "github"]),
    Some("github"),
  )
  assert_eq(
    ci_test_parse_init_ci(["mw", "init", "--ci", "gitlab"]),
    Some("gitlab"),
  )
  assert_eq(
    ci_test_parse_init_ci(["mw", "init", "--ci", "github-refresh"]),
    Some("github-refresh"),
  )
  assert_eq(
    ci_test_parse_init_ci(["mw", "init", "--ci", "gitlab-refresh"]),
    Some("gitlab-refresh"),
  )
  // Global flags before/after the subcommand still parse.
  assert_eq(
    ci_test_parse_init_ci(["mw", "--json", "init", "--ci", "github"]),
    Some("github"),
  )
  assert_eq(
    ci_test_parse_init_ci(["mw", "init", "--verbose", "--ci", "gitlab"]),
    Some("gitlab"),
  )
  // No --ci keeps the old unit variant.
  match @cli.parse_args(["mw", "init"]) {
    Ok(@cli.Command::Init) => ()
    _ => abort("expected Init without --ci")
  }
  match @cli.parse_args(["mw", "--json", "init"]) {
    Ok(@cli.Command::Init) => ()
    _ => abort("expected Init with global --json")
  }
}

///|
test "ci init parse: unknown/missing --ci values and unknown flags are ArgError (exit 2)" {
  for
    args in [
      ["mw", "init", "--ci", "circleci"],
      ["mw", "init", "--ci", "github-validate"],
      ["mw", "init", "--ci", "GitHub"],
      ["mw", "init", "--ci"],
      ["mw", "init", "--ci", "--json"],
      ["mw", "init", "--ci", "github", "--model", "m"],
      ["mw", "init", "--provider", "x"],
    ] {
    match @cli.parse_args(args) {
      Err(msg) =>
        if args.length() > 2 && args[2] == "--ci" && args.length() > 3 {
          assert_true(
            msg.contains("--ci") ||
            msg.contains("takes a value") ||
            msg.contains("requires a value") ||
            msg.contains("unknown flag"),
            msg="actionable message for " + args.join(" "),
          )
        }
      Ok(_) => abort("expected Err for " + args.join(" "))
    }
  }
  match @cli.parse_args(["mw", "init", "--ci", "circleci"]) {
    Err(msg) => {
      assert_true(msg.contains("github"), msg="hint lists supported values")
      assert_true(msg.contains("gitlab"), msg="hint lists gitlab")
      assert_true(
        msg.contains("github-refresh") && msg.contains("gitlab-refresh"),
        msg="hint lists refresh templates",
      )
    }
    Ok(_) => abort("expected Err for unknown template")
  }
}

///|
test "ci init: unknown template through run_init_ci_fake is exit 2 and writes nothing" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let (io, _out, err) = @cli.capturing_stdio()
  let outcome = @cli.run_init_ci_fake(fs, io, "circleci")
  assert_eq(@cli.exit_code_of(outcome), 2)
  assert_eq(files.length(), 0)
  assert_eq(dirs.length(), 0)
  assert_true(
    ci_test_has_line(err, "invalid --ci template"),
    msg="diagnostic names the invalid template",
  )
}

///|
test "ci init github: writes workflow and keeps existing scaffold behavior" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_init_ci_fake(fs, io, "github")
  assert_eq(@cli.exit_code_of(outcome), 0)
  assert_true(
    dirs.contains(".moonwiki"),
    msg="existing .moonwiki dir still created",
  )
  assert_true(
    dirs.contains(".github/workflows"),
    msg="workflow parent dir created",
  )
  assert_true(files.any(fn(f) { f.0 == ".moonwiki.toml" }), msg="toml written")
  assert_true(
    files.any(fn(f) { f.0 == ".moonwiki/pricing.toml" }),
    msg="pricing written",
  )
  assert_true(
    files.any(fn(f) { f.0 == ".moonwiki/.gitignore" }),
    msg="gitignore written",
  )
  match ci_test_file(files, ".github/workflows/moonwiki-validate.yml") {
    Some(body) => {
      let version = ci_test_version()
      assert_true(version.length() > 0, msg="version detected")
      assert_true(body.contains(version), msg="workflow embeds CLI_VERSION")
      assert_true(
        body.contains("mw-" + version + "-linux-x86_64.tar.gz"),
        msg="workflow uses the release archive name",
      )
      assert_true(
        body.contains("sha256sum -c SHA256SUMS --ignore-missing"),
        msg="workflow verifies SHA256SUMS",
      )
      assert_true(body.contains("mw --version"), msg="workflow prints version")
      assert_true(
        body.contains("mw validate --strict --out wiki"),
        msg="workflow runs strict validate",
      )
      assert_true(
        body.contains("permissions:") && body.contains("contents: read"),
        msg="workflow is read-only",
      )
      assert_true(
        body.contains("pull_request") && body.contains("push"),
        msg="workflow triggers on pull_request and push",
      )
      assert_true(
        !body.contains("secrets."),
        msg="validation workflow has no secret references",
      )
      assert_true(
        !body.contains("sk-"),
        msg="validation workflow has no key pattern",
      )
      assert_true(
        !body.contains("--token-env"),
        msg="validation workflow has no model credential flag",
      )
    }
    None => abort("validation workflow not written")
  }
  assert_true(ci_test_has_line(out, "Initialized"), msg="existing init stdout")
  assert_true(
    ci_test_has_line(out, "wrote: .github/workflows/moonwiki-validate.yml"),
    msg="workflow reported as written",
  )
}

///|
test "ci init gitlab: writes .gitlab-ci.yml validation template offline" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_init_ci_fake(fs, io, "gitlab")
  assert_eq(@cli.exit_code_of(outcome), 0)
  match ci_test_file(files, ".gitlab-ci.yml") {
    Some(body) => {
      let version = ci_test_version()
      assert_true(body.contains(version), msg="pipeline embeds CLI_VERSION")
      assert_true(
        body.contains("mw-" + version + "-linux-x86_64.tar.gz"),
        msg="pipeline uses the release archive name",
      )
      assert_true(
        body.contains("sha256sum -c SHA256SUMS --ignore-missing"),
        msg="pipeline verifies SHA256SUMS",
      )
      assert_true(body.contains("mw --version"), msg="pipeline prints version")
      assert_true(
        body.contains("mw validate --strict --out wiki"),
        msg="pipeline runs strict validate",
      )
      assert_true(
        body.contains("merge_request_event") && body.contains("push"),
        msg="pipeline triggers on MR and push",
      )
      assert_true(
        !body.contains("secrets."),
        msg="validation pipeline has no secrets",
      )
      assert_true(
        !body.contains("sk-"),
        msg="validation pipeline has no key pattern",
      )
      assert_true(
        !body.contains("--token-env"),
        msg="validation pipeline has no model credential flag",
      )
    }
    None => abort(".gitlab-ci.yml not written")
  }
  assert_true(
    ci_test_has_line(out, "wrote: .gitlab-ci.yml"),
    msg="pipeline reported as written",
  )
}

///|
test "ci init refresh github: opt-in workflow with env-only secret boundary" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_init_ci_fake(fs, io, "github-refresh")
  assert_eq(@cli.exit_code_of(outcome), 0)
  assert_true(dirs.contains(".github/workflows"), msg="workflow dir created")
  match ci_test_file(files, ".github/workflows/moonwiki-update.yml") {
    Some(body) => {
      let version = ci_test_version()
      assert_true(body.contains(version), msg="refresh embeds CLI_VERSION")
      assert_true(
        body.contains("mw-" + version + "-linux-x86_64.tar.gz"),
        msg="refresh uses the release archive name",
      )
      assert_true(
        body.contains("sha256sum -c SHA256SUMS --ignore-missing"),
        msg="refresh verifies SHA256SUMS",
      )
      assert_true(
        body.contains("schedule:"),
        msg="refresh triggered on schedule",
      )
      assert_true(
        body.contains("workflow_dispatch:"),
        msg="refresh manual dispatch",
      )
      assert_true(
        body.contains("permissions:") && body.contains("contents: write"),
        msg="refresh documents push permission",
      )
      assert_true(
        body.contains("MOONWIKI_TOKEN: ${{ secrets.MOONWIKI_TOKEN }}"),
        msg="refresh injects the secret as env var",
      )
      assert_true(
        body.contains("--token-env MOONWIKI_TOKEN"),
        msg="refresh passes token env variable name",
      )
      assert_true(
        body.contains("--provider") &&
        body.contains("--model") &&
        body.contains("--base-url"),
        msg="refresh passes explicit model flags",
      )
      assert_true(body.contains("mw update ."), msg="refresh calls mw update")
      assert_true(
        body.contains("git add -- wiki .moonwiki/state.json"),
        msg="refresh commits wiki and state",
      )
      assert_true(body.contains("[skip ci]"), msg="refresh avoids self trigger")
      assert_true(
        body.contains("git push"),
        msg="refresh pushes with job token",
      )
      assert_true(!body.contains("sk-"), msg="refresh has no literal key")
      assert_true(
        !body.contains("MOONWIKI_TOKEN@") &&
        !body.contains("token=MOONWIKI_TOKEN"),
        msg="refresh never puts the token into a URL",
      )
    }
    None => abort("refresh workflow not written")
  }
  assert_true(
    ci_test_has_line(out, "wrote: .github/workflows/moonwiki-update.yml"),
    msg="refresh reported as written",
  )
}

///|
test "ci init refresh gitlab: opt-in fragment with scheduled update and push" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let (io, out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_init_ci_fake(fs, io, "gitlab-refresh")
  assert_eq(@cli.exit_code_of(outcome), 0)
  assert_true(dirs.contains(".gitlab/ci"), msg="fragment parent dir created")
  match ci_test_file(files, ".gitlab/ci/moonwiki-update.yml") {
    Some(body) => {
      let version = ci_test_version()
      assert_true(body.contains(version), msg="refresh embeds CLI_VERSION")
      assert_true(
        body.contains("mw-" + version + "-linux-x86_64.tar.gz"),
        msg="refresh uses the release archive name",
      )
      assert_true(
        body.contains("sha256sum -c SHA256SUMS --ignore-missing"),
        msg="refresh verifies SHA256SUMS",
      )
      assert_true(
        body.contains("$CI_PIPELINE_SOURCE == \"schedule\""),
        msg="refresh triggered on schedule",
      )
      assert_true(
        body.contains("stage: .pre"),
        msg="refresh uses the always-available .pre stage",
      )
      assert_true(
        body.contains("--token-env MOONWIKI_TOKEN"),
        msg="refresh passes token env variable name",
      )
      assert_true(
        body.contains("--provider") &&
        body.contains("--model") &&
        body.contains("--base-url"),
        msg="refresh passes explicit model flags",
      )
      assert_true(body.contains("mw update ."), msg="refresh calls mw update")
      assert_true(
        body.contains("git add -- wiki .moonwiki/state.json"),
        msg="refresh commits wiki and state",
      )
      assert_true(body.contains("[skip ci]"), msg="refresh avoids self trigger")
      assert_true(
        body.contains("CI_JOB_TOKEN"),
        msg="refresh documents job token push",
      )
      assert_true(
        body.contains("write_repository") || body.contains("push requests"),
        msg="refresh documents required repository permission",
      )
      assert_true(
        !body.contains("secrets."),
        msg="gitlab refresh has no secrets ref",
      )
      assert_true(!body.contains("sk-"), msg="refresh has no literal key")
      assert_true(
        !body.contains("MOONWIKI_TOKEN@") &&
        !body.contains("token=MOONWIKI_TOKEN"),
        msg="refresh never puts the token into a URL",
      )
    }
    None => abort("gitlab refresh fragment not written")
  }
  assert_true(
    ci_test_has_line(out, "wrote: .gitlab/ci/moonwiki-update.yml"),
    msg="refresh reported as written",
  )
}

///|
test "ci init is idempotent: existing CI file and scaffold files are not overwritten" {
  let (fs, files, _dirs) = @cli.fake_file_system()
  let original = "# pre-existing validation workflow\n"
  files.push((".github/workflows/moonwiki-validate.yml", original))
  files.push((".moonwiki.toml", "# pre-existing user config\n"))
  let (io, out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_init_ci_fake(fs, io, "github")
  assert_eq(@cli.exit_code_of(outcome), 0)
  assert_eq(
    ci_test_file(files, ".github/workflows/moonwiki-validate.yml"),
    Some(original),
  )
  assert_eq(
    ci_test_file(files, ".moonwiki.toml"),
    Some("# pre-existing user config\n"),
  )
  assert_true(
    ci_test_has_line(
      out, "skipped (already exists, not overwritten): .github/workflows/moonwiki-validate.yml",
    ),
    msg="existing workflow reported as skipped",
  )
  assert_true(
    ci_test_has_line(
      out, "skipped (already exists, not overwritten): .moonwiki.toml",
    ),
    msg="existing config still reported as skipped",
  )
  assert_true(
    ci_test_file(files, ".moonwiki/pricing.toml") is Some(_),
    msg="other init templates still written",
  )
  // A second run of the same command skips everything and keeps content bytes.
  let (io2, out2, _err2) = @cli.capturing_stdio()
  let second = @cli.run_init_ci_fake(fs, io2, "github")
  assert_eq(@cli.exit_code_of(second), 0)
  assert_eq(
    ci_test_file(files, ".github/workflows/moonwiki-validate.yml"),
    Some(original),
  )
  assert_true(
    ci_test_has_line(
      out2, "skipped (already exists, not overwritten): .github/workflows/moonwiki-validate.yml",
    ),
    msg="second run reports skipped",
  )
}

///|
test "ci init no-arg behavior is unchanged and writes no CI files" {
  let (fs, files, dirs) = @cli.fake_file_system()
  let (io, _out, _err) = @cli.capturing_stdio()
  let outcome = @cli.run_init_fake(fs, io)
  assert_eq(@cli.exit_code_of(outcome), 0)
  assert_eq(files.length(), 3)
  assert_true(
    !files.any(fn(f) { f.0.has_prefix(".github/") || f.0 == ".gitlab-ci.yml" }),
    msg="no CI template written without --ci",
  )
  assert_true(!dirs.contains(".github/workflows"), msg="no CI dir created")
  assert_true(!dirs.contains(".gitlab/ci"), msg="no refresh dir created")
}
