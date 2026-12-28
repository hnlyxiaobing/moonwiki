///|
pub const CI_PATH_GITHUB_VALIDATE : String = ".github/workflows/moonwiki-validate.yml"

///|
pub const CI_PATH_GITLAB_VALIDATE : String = ".gitlab-ci.yml"

///|
pub const CI_PATH_GITHUB_REFRESH : String = ".github/workflows/moonwiki-update.yml"

///|
pub const CI_PATH_GITLAB_REFRESH : String = ".gitlab/ci/moonwiki-update.yml"

///|
fn ci_template_known(name : String) -> Bool {
  name == "github" ||
  name == "gitlab" ||
  name == "github-refresh" ||
  name == "gitlab-refresh"
}

///|
fn ci_template_path(name : String) -> String? {
  match name {
    "github" => Some(CI_PATH_GITHUB_VALIDATE)
    "gitlab" => Some(CI_PATH_GITLAB_VALIDATE)
    "github-refresh" => Some(CI_PATH_GITHUB_REFRESH)
    "gitlab-refresh" => Some(CI_PATH_GITLAB_REFRESH)
    _ => None
  }
}

///|
fn render_ci_version(template : String) -> String {
  template.replace_all(old="{{VERSION}}", new=CLI_VERSION)
}

///|
fn render_ci_template(name : String) -> String? {
  match name {
    "github" => Some(render_ci_version(GITHUB_VALIDATE_TEMPLATE))
    "gitlab" => Some(render_ci_version(GITLAB_VALIDATE_TEMPLATE))
    "github-refresh" => Some(render_ci_version(GITHUB_REFRESH_TEMPLATE))
    "gitlab-refresh" => Some(render_ci_version(GITLAB_REFRESH_TEMPLATE))
    _ => None
  }
}

///|
const GITHUB_VALIDATE_TEMPLATE : String = "# MoonWiki CI validation template (GitHub Actions).\n" +
  "#\n" +
  "# Purpose: validate the committed wiki/ on every pull request and push.\n" +
  "# Downloads the official MoonWiki release binary, verifies it against\n" +
  "# SHA256SUMS, then runs `mw validate --strict`. Zero model calls, zero\n" +
  "# credentials; the only network access is downloading the release assets.\n" +
  "#\n" +
  "# Permissions: contents: read only. No CI variables or credentials are used.\n" +
  "#\n" +
  "# Safe to edit or delete: adjust the triggers, the `--out` wiki directory, or\n" +
  "# the pinned MoonWiki version/release repository below. Do not add model\n" +
  "# credentials to this workflow.\n" +
  "name: MoonWiki Validate\n" +
  "\n" +
  "on:\n" +
  "  pull_request:\n" +
  "  push:\n" +
  "\n" +
  "permissions:\n" +
  "  contents: read\n" +
  "\n" +
  "jobs:\n" +
  "  moonwiki-validate:\n" +
  "    runs-on: ubuntu-latest\n" +
  "    env:\n" +
  "      MOONWIKI_VERSION: \"{{VERSION}}\"\n" +
  "      MOONWIKI_RELEASE_REPO: \"hnlyxiaobing/moonwiki\"\n" +
  "      MOONWIKI_ARCHIVE: \"mw-{{VERSION}}-linux-x86_64.tar.gz\"\n" +
  "    steps:\n" +
  "      - name: Checkout\n" +
  "        uses: actions/checkout@v4\n" +
  "\n" +
  "      - name: Install MoonWiki (verified release binary)\n" +
  "        shell: bash\n" +
  "        run: |\n" +
  "          set -euo pipefail\n" +
  "          base=\"https://github.com/${MOONWIKI_RELEASE_REPO}/releases/download/v${MOONWIKI_VERSION}\"\n" +
  "          bin_dir=\"${RUNNER_TEMP}/moonwiki-bin\"\n" +
  "          mkdir -p \"${bin_dir}\"\n" +
  "          curl -fsSL -o \"${bin_dir}/${MOONWIKI_ARCHIVE}\" \"${base}/${MOONWIKI_ARCHIVE}\"\n" +
  "          curl -fsSL -o \"${bin_dir}/SHA256SUMS\" \"${base}/SHA256SUMS\"\n" +
  "          (cd \"${bin_dir}\" && sha256sum -c SHA256SUMS --ignore-missing)\n" +
  "          tar -xzf \"${bin_dir}/${MOONWIKI_ARCHIVE}\" -C \"${bin_dir}\"\n" +
  "          chmod +x \"${bin_dir}/mw\"\n" +
  "          echo \"${bin_dir}\" >> \"${GITHUB_PATH}\"\n" +
  "\n" +
  "      - name: Show version\n" +
  "        run: mw --version\n" +
  "\n" +
  "      - name: Validate wiki\n" +
  "        run: mw validate --strict --out wiki\n"

///|
const GITLAB_VALIDATE_TEMPLATE : String = "# MoonWiki CI validation template (GitLab CI).\n" +
  "#\n" +
  "# Purpose: validate the committed wiki/ on merge requests and branch pushes.\n" +
  "# Downloads the official MoonWiki release binary, verifies it against\n" +
  "# SHA256SUMS, then runs `mw validate --strict`. Zero model calls, zero\n" +
  "# credentials; the only network access is downloading the release assets.\n" +
  "#\n" +
  "# Requirements: an image with git (runner checkout), curl, sha256sum\n" +
  "# (coreutils) and tar. buildpack-deps:bookworm provides all of them; any\n" +
  "# equivalent image works. No CI/CD variables or tokens are used.\n" +
  "#\n" +
  "# Safe to edit or delete: adjust `image`, `rules`, the `--out` wiki\n" +
  "# directory, or the pinned MoonWiki version/release repository below. Do not\n" +
  "# add model credentials to this file.\n" +
  "stages:\n" +
  "  - validate\n" +
  "\n" +
  "moonwiki:validate:\n" +
  "  stage: validate\n" +
  "  image: buildpack-deps:bookworm\n" +
  "  variables:\n" +
  "    MOONWIKI_VERSION: \"{{VERSION}}\"\n" +
  "    MOONWIKI_RELEASE_REPO: \"hnlyxiaobing/moonwiki\"\n" +
  "    MOONWIKI_ARCHIVE: \"mw-{{VERSION}}-linux-x86_64.tar.gz\"\n" +
  "  rules:\n" +
  "    - if: '$CI_PIPELINE_SOURCE == \"merge_request_event\"'\n" +
  "    - if: '$CI_PIPELINE_SOURCE == \"push\"'\n" +
  "  script:\n" +
  "    - |\n" +
  "      set -euo pipefail\n" +
  "      base=\"https://github.com/${MOONWIKI_RELEASE_REPO}/releases/download/v${MOONWIKI_VERSION}\"\n" +
  "      bin_dir=\"${HOME}/.moonwiki-bin\"\n" +
  "      mkdir -p \"${bin_dir}\"\n" +
  "      curl -fsSL -o \"${bin_dir}/${MOONWIKI_ARCHIVE}\" \"${base}/${MOONWIKI_ARCHIVE}\"\n" +
  "      curl -fsSL -o \"${bin_dir}/SHA256SUMS\" \"${base}/SHA256SUMS\"\n" +
  "      (cd \"${bin_dir}\" && sha256sum -c SHA256SUMS --ignore-missing)\n" +
  "      tar -xzf \"${bin_dir}/${MOONWIKI_ARCHIVE}\" -C \"${bin_dir}\"\n" +
  "      chmod +x \"${bin_dir}/mw\"\n" +
  "      export PATH=\"${bin_dir}:${PATH}\"\n" +
  "      mw --version\n" +
  "      mw validate --strict --out wiki\n"

///|
const GITHUB_REFRESH_TEMPLATE : String = "# MoonWiki refresh template (GitHub Actions, opt-in).\n" +
  "#\n" +
  "# Purpose: on a schedule (or manual dispatch), run `mw update` to refresh\n" +
  "# wiki/ and .moonwiki/state.json, then commit and push with the job's\n" +
  "# built-in GITHUB_TOKEN. This workflow spends model tokens and is kept\n" +
  "# separate from the zero-credential validation template.\n" +
  "#\n" +
  "# Required credential: repository secret MOONWIKI_TOKEN (the model API key),\n" +
  "# injected only as an environment variable and referenced by variable name\n" +
  "# via `--token-env MOONWIKI_TOKEN`. Never paste the key value into this file,\n" +
  "# argv or a URL. Repository .moonwiki.toml cannot store provider/model/\n" +
  "# credentials (trust domain), so replace the placeholder provider/model/\n" +
  "# base-url values below.\n" +
  "#\n" +
  "# Permissions: contents: write is required to push the refreshed wiki. The\n" +
  "# commit message carries [skip ci] to avoid a self-triggering loop (GitHub\n" +
  "# also suppresses GITHUB_TOKEN-triggered runs).\n" +
  "#\n" +
  "# Safe to edit or delete: replace the placeholder values, adjust the\n" +
  "# schedule, update flags (e.g. --max-tokens/--max-cost) or committed paths.\n" +
  "# Delete this workflow if you do not want automated refreshes.\n" +
  "name: MoonWiki Refresh\n" +
  "\n" +
  "on:\n" +
  "  schedule:\n" +
  "    - cron: \"0 3 * * 1\"\n" +
  "  workflow_dispatch:\n" +
  "\n" +
  "permissions:\n" +
  "  contents: write\n" +
  "\n" +
  "concurrency:\n" +
  "  group: moonwiki-refresh\n" +
  "  cancel-in-progress: false\n" +
  "\n" +
  "jobs:\n" +
  "  moonwiki-refresh:\n" +
  "    runs-on: ubuntu-latest\n" +
  "    env:\n" +
  "      MOONWIKI_VERSION: \"{{VERSION}}\"\n" +
  "      MOONWIKI_RELEASE_REPO: \"hnlyxiaobing/moonwiki\"\n" +
  "      MOONWIKI_ARCHIVE: \"mw-{{VERSION}}-linux-x86_64.tar.gz\"\n" +
  "    steps:\n" +
  "      - name: Checkout\n" +
  "        uses: actions/checkout@v4\n" +
  "        with:\n" +
  "          fetch-depth: 0\n" +
  "\n" +
  "      - name: Install MoonWiki (verified release binary)\n" +
  "        shell: bash\n" +
  "        run: |\n" +
  "          set -euo pipefail\n" +
  "          base=\"https://github.com/${MOONWIKI_RELEASE_REPO}/releases/download/v${MOONWIKI_VERSION}\"\n" +
  "          bin_dir=\"${RUNNER_TEMP}/moonwiki-bin\"\n" +
  "          mkdir -p \"${bin_dir}\"\n" +
  "          curl -fsSL -o \"${bin_dir}/${MOONWIKI_ARCHIVE}\" \"${base}/${MOONWIKI_ARCHIVE}\"\n" +
  "          curl -fsSL -o \"${bin_dir}/SHA256SUMS\" \"${base}/SHA256SUMS\"\n" +
  "          (cd \"${bin_dir}\" && sha256sum -c SHA256SUMS --ignore-missing)\n" +
  "          tar -xzf \"${bin_dir}/${MOONWIKI_ARCHIVE}\" -C \"${bin_dir}\"\n" +
  "          chmod +x \"${bin_dir}/mw\"\n" +
  "          echo \"${bin_dir}\" >> \"${GITHUB_PATH}\"\n" +
  "\n" +
  "      - name: Update wiki\n" +
  "        env:\n" +
  "          MOONWIKI_TOKEN: ${{ secrets.MOONWIKI_TOKEN }}\n" +
  "        run: |\n" +
  "          set -euo pipefail\n" +
  "          mw update . \\\n" +
  "            --provider openai-compatible \\\n" +
  "            --model REPLACE_WITH_MODEL_ID \\\n" +
  "            --base-url https://REPLACE_WITH_BASE_URL/v1 \\\n" +
  "            --token-env MOONWIKI_TOKEN\n" +
  "\n" +
  "      - name: Commit refreshed wiki\n" +
  "        shell: bash\n" +
  "        run: |\n" +
  "          set -euo pipefail\n" +
  "          git config user.name \"moonwiki-bot\"\n" +
  "          git config user.email \"moonwiki-bot@users.noreply.github.com\"\n" +
  "          git add -- wiki .moonwiki/state.json .moonwiki/ir\n" +
  "          if git diff --cached --quiet; then\n" +
  "            echo \"No wiki changes to commit.\"\n" +
  "            exit 0\n" +
  "          fi\n" +
  "          git commit -m \"docs: refresh MoonWiki [skip ci]\"\n" +
  "          GIT_TERMINAL_PROMPT=0 git push\n"

///|
const GITLAB_REFRESH_TEMPLATE : String = "# MoonWiki refresh template (GitLab CI, opt-in fragment).\n" +
  "#\n" +
  "# Purpose: on a scheduled pipeline, run `mw update` to refresh wiki/ and\n" +
  "# .moonwiki/state.json, then commit and push the changes back. This job\n" +
  "# spends model tokens and is kept separate from the zero-credential\n" +
  "# validation template.\n" +
  "#\n" +
  "# Usage: include this fragment from the root .gitlab-ci.yml, for example:\n" +
  "#   include:\n" +
  "#     - local: \".gitlab/ci/moonwiki-update.yml\"\n" +
  "# and create a pipeline schedule (CI/CD > Schedules).\n" +
  "#\n" +
  "# Requirements:\n" +
  "# - An image with git, curl, sha256sum (coreutils) and tar (e.g.\n" +
  "#   buildpack-deps:bookworm; any equivalent image works).\n" +
  "# - A protected/masked CI/CD variable named MOONWIKI_TOKEN holding the model\n" +
  "#   API key. It is injected as an environment variable and referenced by\n" +
  "#   variable name via `--token-env MOONWIKI_TOKEN`; never put the key value in\n" +
  "#   this file, argv or a URL. Repository .moonwiki.toml cannot store\n" +
  "#   provider/model/credentials (trust domain), so replace the placeholder\n" +
  "#   provider/model/base-url values below.\n" +
  "# - Permission to push to the repository: enable \"Allow Git push requests to\n" +
  "#   the repository using CI/CD job token\" in the project settings (the job\n" +
  "#   then pushes with CI_JOB_TOKEN), or replace CI_JOB_TOKEN with a masked\n" +
  "#   project access token variable that has write_repository scope.\n" +
  "# - The commit message carries [skip ci] to avoid a self-triggering pipeline.\n" +
  "#\n" +
  "# Safe to edit or delete: replace the placeholder values, adjust the rules/\n" +
  "# schedule, update flags or committed paths, or remove the include line to\n" +
  "# disable automated refreshes.\n" +
  "moonwiki:refresh:\n" +
  "  stage: .pre\n" +
  "  image: buildpack-deps:bookworm\n" +
  "  variables:\n" +
  "    MOONWIKI_VERSION: \"{{VERSION}}\"\n" +
  "    MOONWIKI_RELEASE_REPO: \"hnlyxiaobing/moonwiki\"\n" +
  "    MOONWIKI_ARCHIVE: \"mw-{{VERSION}}-linux-x86_64.tar.gz\"\n" +
  "  rules:\n" +
  "    - if: '$CI_PIPELINE_SOURCE == \"schedule\"'\n" +
  "  script:\n" +
  "    - |\n" +
  "      set -euo pipefail\n" +
  "      base=\"https://github.com/${MOONWIKI_RELEASE_REPO}/releases/download/v${MOONWIKI_VERSION}\"\n" +
  "      bin_dir=\"${HOME}/.moonwiki-bin\"\n" +
  "      mkdir -p \"${bin_dir}\"\n" +
  "      curl -fsSL -o \"${bin_dir}/${MOONWIKI_ARCHIVE}\" \"${base}/${MOONWIKI_ARCHIVE}\"\n" +
  "      curl -fsSL -o \"${bin_dir}/SHA256SUMS\" \"${base}/SHA256SUMS\"\n" +
  "      (cd \"${bin_dir}\" && sha256sum -c SHA256SUMS --ignore-missing)\n" +
  "      tar -xzf \"${bin_dir}/${MOONWIKI_ARCHIVE}\" -C \"${bin_dir}\"\n" +
  "      chmod +x \"${bin_dir}/mw\"\n" +
  "      export PATH=\"${bin_dir}:${PATH}\"\n" +
  "      : \"${MOONWIKI_TOKEN:?set the protected CI/CD variable MOONWIKI_TOKEN}\"\n" +
  "      mw update . \\\n" +
  "        --provider openai-compatible \\\n" +
  "        --model REPLACE_WITH_MODEL_ID \\\n" +
  "        --base-url https://REPLACE_WITH_BASE_URL/v1 \\\n" +
  "        --token-env MOONWIKI_TOKEN\n" +
  "      git config user.name \"moonwiki-bot\"\n" +
  "      git config user.email \"moonwiki-bot@users.noreply.example.invalid\"\n" +
  "      git add -- wiki .moonwiki/state.json .moonwiki/ir\n" +
  "      if git diff --cached --quiet; then\n" +
  "        echo \"No wiki changes to commit.\"\n" +
  "        exit 0\n" +
  "      fi\n" +
  "      git commit -m \"docs: refresh MoonWiki [skip ci]\"\n" +
  "      askpass=\"$(mktemp)\"\n" +
  "      chmod 700 \"${askpass}\"\n" +
  "      cleanup_askpass() { rm -f \"${askpass}\"; }\n" +
  "      trap cleanup_askpass EXIT\n" +
  "      printf '%s\\n' '#!/bin/sh' 'printf \"%s\\n\" \"$CI_JOB_TOKEN\"' > \"${askpass}\"\n" +
  "      GIT_ASKPASS=\"${askpass}\" GIT_TERMINAL_PROMPT=0 git -c credential.helper= -c core.askPass=\"${askpass}\" push \"https://gitlab-ci-token@${CI_SERVER_HOST}/${CI_PROJECT_PATH}.git\" \"HEAD:${CI_COMMIT_REF_NAME}\"\n"
