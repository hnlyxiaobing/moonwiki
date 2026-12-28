///|
fn ci_wb_render(name : String) -> String {
  match render_ci_template(name) {
    Some(s) => s
    None => abort("expected template: " + name)
  }
}

///|
test "ci wbtest: rendered templates follow CLI_VERSION" {
  let archive = "mw-" + CLI_VERSION + "-linux-x86_64.tar.gz"
  for name in ["github", "gitlab", "github-refresh", "gitlab-refresh"] {
    let body = ci_wb_render(name)
    assert_true(
      body.contains(CLI_VERSION),
      msg="template " + name + " embeds CLI_VERSION",
    )
    assert_true(
      body.contains(archive),
      msg="template " + name + " uses the release archive name",
    )
    assert_true(
      !body.contains("{{VERSION}}"),
      msg="template " + name + " has no unrendered version placeholder",
    )
    assert_true(
      !body.contains("sk-"),
      msg="template " + name + " has no literal key pattern",
    )
  }
}

///|
test "ci wbtest: validation templates carry no secrets and no model flags" {
  for name in ["github", "gitlab"] {
    let body = ci_wb_render(name)
    assert_true(
      !body.contains("secrets."),
      msg="validation template " + name + " has no secret reference",
    )
    assert_true(
      !body.contains("--token-env"),
      msg="validation template " + name + " has no model credential flag",
    )
    assert_true(
      body.contains("sha256sum -c SHA256SUMS --ignore-missing"),
      msg="validation template " + name + " verifies SHA256SUMS",
    )
    assert_true(
      body.contains("mw validate --strict --out wiki"),
      msg="validation template " + name + " runs strict validate",
    )
  }
}

///|
test "ci wbtest: refresh templates reference secrets only by variable name" {
  for name in ["github-refresh", "gitlab-refresh"] {
    let body = ci_wb_render(name)
    assert_true(
      body.contains("--token-env MOONWIKI_TOKEN"),
      msg="refresh template " + name + " passes the secret by env name",
    )
    assert_true(
      body.contains("--provider") &&
      body.contains("--model") &&
      body.contains("--base-url"),
      msg="refresh template " + name + " passes provider/model/base-url",
    )
    assert_true(
      body.contains("mw update ."),
      msg="refresh template " + name + " calls mw update",
    )
    assert_true(
      body.contains("git add -- wiki .moonwiki/state.json .moonwiki/ir"),
      msg="refresh template " + name + " commits wiki and state",
    )
    assert_true(
      body.contains("[skip ci]"),
      msg="refresh template " + name + " avoids a self-trigger loop",
    )
  }
  let github = ci_wb_render("github-refresh")
  assert_true(
    github.contains("secrets.MOONWIKI_TOKEN"),
    msg="github refresh injects the secret as env",
  )
  let gitlab = ci_wb_render("gitlab-refresh")
  assert_true(
    gitlab.contains("MOONWIKI_TOKEN:?"),
    msg="gitlab refresh requires the protected variable",
  )
  assert_true(
    !gitlab.contains("${CI_JOB_TOKEN}@") && !gitlab.contains(":${CI_JOB_TOKEN}"),
    msg="gitlab refresh never embeds the job token in a URL",
  )
  assert_true(
    gitlab.contains("git remote set-url") == false,
    msg="gitlab refresh never rewrites the persisted remote URL with a token",
  )
  assert_true(
    gitlab.contains("GIT_ASKPASS=") &&
    gitlab.contains("GIT_TERMINAL_PROMPT=0") &&
    gitlab.contains("git -c credential.helper=") &&
    gitlab.contains("trap cleanup_askpass EXIT") &&
    gitlab.contains("rm -f \"${askpass}\""),
    msg="gitlab refresh uses an ephemeral private askpass helper and cleans it up",
  )
  assert_true(
    ci_wb_render("github-refresh").contains(
      "git add -- wiki .moonwiki/state.json .moonwiki/ir",
    ),
    msg="github refresh commits IR sidecars together with state",
  )
}

///|
test "ci wbtest: template paths and known value gating" {
  assert_eq(ci_template_path("github"), Some(CI_PATH_GITHUB_VALIDATE))
  assert_eq(ci_template_path("gitlab"), Some(CI_PATH_GITLAB_VALIDATE))
  assert_eq(ci_template_path("github-refresh"), Some(CI_PATH_GITHUB_REFRESH))
  assert_eq(ci_template_path("gitlab-refresh"), Some(CI_PATH_GITLAB_REFRESH))
  assert_eq(ci_template_path("circleci"), None)
  assert_true(ci_template_known("github"), msg="github known")
  assert_true(!ci_template_known("jenkins"), msg="unknown rejected")
  assert_eq(render_ci_template("unknown"), None)
}
