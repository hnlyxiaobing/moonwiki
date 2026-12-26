// Argument parsing (product-spec §6.1/§6.2/§6.3/§6.5). Pure: returns a Command
// or an error string; the caller maps the error to exit code 2. No business
// rules live here -- only lexical parsing and the usage text.

///|
/// Parsed CLI invocation.
pub enum Command {
  Version
  Help
  Generate(GenerateFlags)
  Update(UpdateFlags)
  Init
  /// `mw init --ci <template>` (ADR-066); the payload is a validated template
  /// name (`github`, `gitlab`, `github-refresh`, `gitlab-refresh`).
  InitCi(String)
  Validate(ValidateFlags)
  Search(SearchFlags)
  Index(IndexFlags)
  Config(ConfigFlags)
  Doctor(DoctorFlags)
  Mcp(McpFlags)
  WorkspaceSearch(WorkspaceSearchFlags)
  WorkspaceCoverage(WorkspaceCoverageFlags)
}

///|
/// Flags for `workspace search <query>` (ADR-067, additive read-only).
pub struct WorkspaceSearchFlags {
  query : String
  /// `--workspace <path>`: workspace directory (default `.`) containing
  /// `.moonwiki-workspace.toml`, or a manifest file path.
  workspace : String?
  limit : Int32
  json : Bool
  verbose : Bool
}

///|
/// Flags for `workspace coverage` (ADR-067, additive read-only).
pub struct WorkspaceCoverageFlags {
  workspace : String?
  json : Bool
  verbose : Bool
}

///|
/// Flags for `generate` (product-spec §6.2).
///
/// M2 (task-10) adds the provider / transport / budget / output flags. The
/// budget, scope and source-link *string* values are validated and converted to
/// core policy values at the api boundary (`@session.GenerateOptions::with_*`),
/// never in this parser: arg parsing is lexical only.
pub struct GenerateFlags {
  source : String?
  out : String
  lang : String
  dry_run : Bool
  model : String
  provider : String
  token_env : String
  /// True when `--token-env` was given explicitly (or came from the user-level
  /// trusted config). A merely platform-inferred name must not be reused as a
  /// remote-git credential: that would send a model API key to GitHub.
  token_env_explicit : Bool
  /// `--source-token-env`: credential env var used only for remote git
  /// (clone/fetch/askpass). Empty means "reuse `--token-env`" (legacy single
  /// credential behaviour, documented in README).
  source_token_env : String
  base_url : String
  proxy : String
  no_proxy : Bool
  ca_bundle : String
  /// Optional `--timeout-ms` HTTP request timeout; absent/0 = platform default.
  timeout_ms : String?
  /// Optional `--concurrency <n>` opt-in model-page concurrency (ADR-029;
  /// absent = 1 serial, values above 4 clamp to 4).
  concurrency : String?
  api_version : String
  deployment : String
  json : Bool
  verbose : Bool
  /// `--no-progress`: suppress the human milestone status lines (stderr).
  /// Warnings/errors and the terminal summary are unaffected. `--json`
  /// implies the human channel is off.
  no_progress : Bool
  allow_partial : Bool
  force : Bool
  /// `--no-cache`: disable the user-level model response cache for this run.
  no_cache : Bool
  single_file : Bool
  embed : Bool
  index_dir : String
  subdir : String
  branch : String
  tag : String
  commit_ref : String
  max_pages : String?
  max_tokens : String?
  /// Optional `--max-output-tokens <n>` per-page model output budget override
  /// (0/absent = derive from the page contract and language; ADR-022).
  max_output_tokens : String?
  /// Optional `--reasoning-effort <level>` (`none|minimal|low|medium|high`;
  /// openai-compatible only, ADR-043). Empty = model profile / provider default.
  reasoning_effort : String
  /// `--strict-quality`: enforce completeness (length/section/source/diagram)
  /// and the aggregate source-citation-ratio gate; default is advisory
  /// (ADR-022). Hard trust/structural gates are always enforced.
  strict_quality : Bool
  /// `--planning deterministic|llm` (ADR-023; default deterministic).
  planning : String
  /// `--generator llm|hybrid|deterministic` (ADR-033 Phase 3; default llm).
  generator : String
  /// `--replan`: ignore a persisted `.moonwiki/plan.json` and re-run the
  /// editorial planner (only meaningful with `--planning llm`).
  replan : Bool
  /// Optional `--min-source-citation-ratio <0..1>` aggregate source citation
  /// gate threshold (ADR-017; absent = 0.6 default, 0 = disabled).
  min_source_citation_ratio : String?
  /// Optional `--thin-max-files <0..8>` / `--thin-max-bytes <4096..65536>`
  /// thin-package thresholds (ADR-013).
  thin_max_files : String?
  thin_max_bytes : String?
  max_cost : String?
  scope : String?
  source_links : String?
  /// `--source-base <url>`: trusted absolute http(s) base for remote source
  /// links (ADR-016); only valid with `--source-links remote`. Validated and
  /// sanitized at the api boundary; credentials are rejected and never echoed.
  source_base : String?
  /// `--output-format <json>`: lexical only, validated at the api boundary.
  /// Default and only publishable protocol is PageIr JSON; `markdown` is
  /// rejected there (ADR-010 §B) because Markdown exists only as the rendering
  /// product of PageJson.
  output_format : String
  /// Repeatable `--include <glob>` (inventory include patterns).
  include_globs : Array[String]
  /// Repeatable `--exclude <glob>` (inventory exclude patterns).
  exclude_globs : Array[String]
  /// Repeatable `--package <glob>` (force-include scope packages).
  packages : Array[String]
  /// Repeatable `--exclude-package <glob>` (force-exclude scope packages).
  exclude_packages : Array[String]
  /// `--allow-large-repo`: explicit opt-in that widens the default repository
  /// limits and unlocks `--scope all` (product-spec §5.6).
  allow_large_repo : Bool
  /// True when \`--lang\` appeared on the command line. The repository
  /// \`.moonwiki.toml\` may supply a safe default language only when the CLI did
  /// not (CLI > repo-config precedence, architecture §9.1).
  lang_set : Bool
  /// True when \`--out\` appeared on the command line (same precedence rule).
  out_set : Bool
  /// Resolved trust-filtered repository-config narrowing (empty = built-in
  /// defaults). Filled by the cli assembly layer, never by the parser.
  cfg_include : Array[String]
  cfg_exclude : Array[String]
  cfg_max_files : Int32
  cfg_max_size_bytes : Int32
  /// Resolved `project.max_pages` from the repository config ("auto" or a
  /// positive integer). The CLI flag wins when both are present.
  cfg_max_pages : String?
  /// Resolved safe quality settings from the trust-filtered repository config
  /// (None = built-in default). Filled by the cli assembly layer.
  cfg_max_deep_packages : Int32?
  cfg_require_citations : Bool?
  cfg_require_mermaid_check : Bool?
  cfg_coverage_warn_below : String?
  /// Resolved `quality.min_source_citation_ratio` from the repository config
  /// (None = built-in default; CLI flag wins). Filled by the assembly layer.
  cfg_min_source_citation_ratio : String?
  /// Resolved `planner.thin_max_files` / `planner.thin_max_bytes` from the
  /// repository config (None = built-in default; CLI flags win, ADR-013).
  cfg_thin_max_files : Int32?
  cfg_thin_max_bytes : Int64?
  /// Resolved `model.max_output_tokens` from the user-level trusted config
  /// (declared provider output capability; ADR-022).
  cfg_model_max_output_tokens : String?
  /// Resolved `model.response_timeout_ms` from the user-level trusted config
  /// (ADR-037; `--timeout-ms` still takes precedence).
  cfg_model_response_timeout_ms : String?
  /// Resolved per-1k USD price from the user-maintained price table (None when
  /// no table/model is configured). Filled by the cli assembly layer.
  price_per_1k : Double?
}

///|
pub struct UpdateFlags {
  source : String?
  snapshot : String?
  lang : String
  dry_run : Bool
  model : String
  provider : String
  token_env : String
  /// True when `--token-env` was given explicitly (or came from the user-level
  /// trusted config). A merely platform-inferred name must not be reused as a
  /// remote-git credential: that would send a model API key to GitHub.
  token_env_explicit : Bool
  /// `--source-token-env`: credential env var used only for remote git
  /// (clone/fetch/askpass). Empty means "reuse `--token-env`" (legacy single
  /// credential behaviour, documented in README).
  source_token_env : String
  base_url : String
  proxy : String
  no_proxy : Bool
  ca_bundle : String
  /// Optional `--timeout-ms` HTTP request timeout; absent/0 = platform default.
  timeout_ms : String?
  /// Optional `--concurrency <n>` opt-in model-page concurrency (ADR-029;
  /// absent = 1 serial, values above 4 clamp to 4).
  concurrency : String?
  api_version : String
  deployment : String
  json : Bool
  verbose : Bool
  /// `--no-progress`: suppress the human milestone status lines (see
  /// GenerateFlags). Update shares the same status-channel rules.
  no_progress : Bool
  allow_partial : Bool
  force : Bool
  /// `--no-cache`: disable the user-level model response cache for this run.
  no_cache : Bool
  subdir : String
  branch : String
  tag : String
  commit_ref : String
  max_tokens : String?
  /// Optional `--max-output-tokens <n>` (see GenerateFlags).
  max_output_tokens : String?
  /// Optional `--reasoning-effort <level>` (`none|minimal|low|medium|high`;
  /// openai-compatible only, ADR-043). Empty = model profile / provider default.
  reasoning_effort : String
  /// `--strict-quality` (see GenerateFlags; ADR-022).
  strict_quality : Bool
  /// `--planning deterministic|llm` (see GenerateFlags; ADR-023).
  planning : String
  /// `--generator llm|hybrid|deterministic` (see GenerateFlags; ADR-033).
  generator : String
  /// `--replan` (see GenerateFlags; ADR-023).
  replan : Bool
  /// Optional `--min-source-citation-ratio <0..1>` (see GenerateFlags).
  min_source_citation_ratio : String?
  /// Optional `--thin-max-files` / `--thin-max-bytes` (see GenerateFlags).
  thin_max_files : String?
  thin_max_bytes : String?
  max_cost : String?
  scope : String?
  /// `--source-links relative|remote|none` (ADR-016; update shares generate's
  /// citation policy so it can persist/validate it as well).
  source_links : String?
  /// `--source-base <url>` (ADR-016; see GenerateFlags).
  source_base : String?
  /// `--output-format <json>` (lexical; validated at the api boundary; `markdown`
  /// is rejected there per ADR-010 §B).
  output_format : String
  /// True when `--lang` appeared on the command line (CLI > repo-config).
  lang_set : Bool
  /// Repeatable `--package <glob>` (force-include scope packages).
  packages : Array[String]
  /// Repeatable `--exclude-package <glob>` (force-exclude scope packages).
  exclude_packages : Array[String]
  /// `--allow-large-repo`: explicit opt-in that widens the default repository
  /// limits and unlocks `--scope all` (product-spec §5.6).
  allow_large_repo : Bool
  /// Resolved trust-filtered repository-config narrowing (see GenerateFlags).
  cfg_include : Array[String]
  cfg_exclude : Array[String]
  cfg_max_files : Int32
  cfg_max_size_bytes : Int32
  /// Resolved `project.max_pages` from the repository config (CLI flag wins).
  cfg_max_pages : String?
  cfg_max_deep_packages : Int32?
  cfg_require_citations : Bool?
  cfg_require_mermaid_check : Bool?
  cfg_coverage_warn_below : String?
  /// Resolved `quality.min_source_citation_ratio` from the repository config
  /// (CLI flag wins). Filled by the assembly layer.
  cfg_min_source_citation_ratio : String?
  /// Resolved `planner.thin_max_files` / `planner.thin_max_bytes` (ADR-013).
  cfg_thin_max_files : Int32?
  cfg_thin_max_bytes : Int64?
  /// Resolved `model.max_output_tokens` from the user-level trusted config.
  cfg_model_max_output_tokens : String?
  /// Resolved `model.response_timeout_ms` from the user-level trusted config
  /// (ADR-037; `--timeout-ms` still takes precedence).
  cfg_model_response_timeout_ms : String?
  /// Resolved per-1k USD price from the user-maintained price table.
  price_per_1k : Double?
}

///|
/// Flags for `validate [path]`. `out` is the wiki directory to validate
/// (default `./wiki`); `source` defaults to `.` when absent so a snapshot can
/// be rebuilt for reference checks.
pub struct ValidateFlags {
  source : String?
  out : String
  lang : String
  json : Bool
  verbose : Bool
  subdir : String
  strict : Bool
  /// Optional `--min-source-citation-ratio <0..1>` gate threshold for
  /// `--strict` (ADR-017; absent = 0.6 default, 0 = disabled).
  min_source_citation_ratio : String?
}

///|
/// Flags for `search <query> [source]`. `query` is required; `source` defaults
/// to `.`; `limit` defaults to 10; `index_dir` defaults to `.moonwiki/index`
/// and controls where the prebuilt BM25 store (`<index_dir>/bm25/`) is read
/// from (ADR-020).
pub struct SearchFlags {
  source : String?
  query : String
  limit : Int32
  json : Bool
  verbose : Bool
  subdir : String
  /// `--index <dir>` index directory holding the prebuilt BM25 store (default
  /// `.moonwiki/index`).
  index_dir : String
}

///|
/// Flags for `index rebuild [source]`.
pub struct IndexFlags {
  source : String?
  json : Bool
  verbose : Bool
  subdir : String
  /// `--embed` requests a vector index; M2 rejects it as a v0.2 feature. It is
  /// parsed (not silently ignored) so the rejection is deterministic.
  embed : Bool
  /// `--index <dir>` output directory (default `.moonwiki/index`).
  index_dir : String
}

///|
/// Flags for `config <action>`. action ∈ {list, get, set, pricing}.
pub struct ConfigFlags {
  action : String
  key : String?
  value : String?
  json : Bool
  verbose : Bool
  /// Sub-action for `config pricing <init|set|list>` (empty otherwise).
  pricing_action : String
  /// Optional explicit price-table path (default `.moonwiki/pricing.toml`).
  pricing_path : String
  /// `config pricing set` model id.
  pricing_model : String?
  /// `config pricing set` input price, USD per million tokens.
  pricing_input : String?
  /// `config pricing set` output price, USD per million tokens.
  pricing_output : String?
  /// `--user`: read/write the user-level trusted config instead of the
  /// repository `.moonwiki.toml` (model/provider/base_url/token-env-name only).
  user : Bool
}

///|
/// Flags for `doctor`.
pub struct DoctorFlags {
  json : Bool
  verbose : Bool
}

///|
/// Flags for `mcp [source]` (ADR-065): a read-only stdio MCP server.
/// `source` defaults to `.`, `out` to `wiki`, `index_dir` to
/// `.moonwiki/index`. No model/provider/credential/network flags exist.
pub struct McpFlags {
  source : String?
  subdir : String
  out : String
  index_dir : String
  /// `--workspace <path>`: serve cross-member read-only workspace mode
  /// (ADR-067). Mutually exclusive with a positional source and with
  /// --subdir/--out/--index.
  workspace : String?
}

///|
fn is_flag(a : String) -> Bool {
  a.has_prefix("-")
}

///|
fn take_value(
  argv : Array[String],
  i : Int32,
  flag : String,
) -> Result[String, String] {
  if i + 1 >= argv.length() {
    return Err(flag + " requires a value")
  }
  let v = argv[i + 1]
  if is_flag(v) {
    return Err(flag + " requires a value, got flag " + v)
  }
  Ok(v)
}

///|
/// Parse a non-negative Int32; returns Err with a message on bad input.
fn parse_int32(s : String) -> Result[Int32, String] {
  if s.length() == 0 {
    return Err("expected an integer")
  }
  let mut n : Int32 = 0
  let mut i = 0
  while i < s.length() {
    let c = s.at(i)
    if c < '0' || c > '9' {
      return Err("expected an integer, got " + s)
    }
    n = n * 10 + (c.to_int() - '0'.to_int())
    i = i + 1
  }
  Ok(n)
}

///|
/// Parse the raw argv (including argv[0] = program path).
pub fn parse_args(argv : Array[String]) -> Result[Command, String] {
  let n = argv.length()
  let mut i : Int32 = 1
  let mut json = false
  let mut verbose = false
  while i < n {
    let a = argv[i]
    if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else if a == "--help" || a == "-h" || a == "help" {
      return Ok(Help)
    } else if a == "--version" || a == "-v" || a == "version" {
      return Ok(Version)
    } else {
      break
    }
    i = i + 1
  }
  if i >= n {
    return Ok(Help)
  }
  let sub = argv[i]
  i = i + 1
  if sub == "generate" {
    parse_generate(argv, i, json, verbose)
  } else if sub == "update" {
    parse_update(argv, i, json, verbose)
  } else if sub == "init" {
    parse_init(argv, i, json, verbose)
  } else if sub == "validate" {
    parse_validate(argv, i, json, verbose)
  } else if sub == "search" {
    parse_search(argv, i, json, verbose)
  } else if sub == "index" {
    parse_index(argv, i, json, verbose)
  } else if sub == "config" {
    parse_config(argv, i, json, verbose)
  } else if sub == "doctor" {
    parse_doctor(argv, i, json, verbose)
  } else if sub == "mcp" {
    parse_mcp(argv, i, json, verbose)
  } else if sub == "workspace" {
    parse_workspace(argv, i, json, verbose)
  } else {
    Err("unknown command: " + sub)
  }
}

///|
fn parse_generate(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  let mut source : String? = None
  let mut out = "wiki"
  let mut out_set = false
  let mut lang = "zh"
  let mut lang_set = false
  let mut dry_run = false
  let mut model = ""
  let mut provider = ""
  let mut token_env = ""
  let mut token_env_explicit = false
  let mut source_token_env = ""
  let mut base_url = ""
  let mut proxy = ""
  let mut no_proxy = false
  let mut ca_bundle = ""
  let mut timeout_ms : String? = None
  let mut concurrency : String? = None
  let mut api_version = ""
  let mut deployment = ""
  let mut allow_partial = false
  let mut force = false
  let mut no_cache = false
  let mut single_file = false
  let mut embed = false
  let mut index_dir = ".moonwiki/index"
  let mut subdir = ""
  let mut branch = ""
  let mut tag = ""
  let mut commit_ref = ""
  let mut max_pages : String? = None
  let mut max_tokens : String? = None
  let mut max_output_tokens : String? = None
  let mut reasoning_effort = ""
  let mut strict_quality = false
  let mut planning = "deterministic"
  let mut generator = "llm"
  let mut replan = false
  let mut min_source_citation_ratio : String? = None
  let mut thin_max_files : String? = None
  let mut thin_max_bytes : String? = None
  let mut max_cost : String? = None
  let mut scope : String? = None
  let mut source_links : String? = None
  let mut source_base : String? = None
  let mut output_format = "json"
  let include_globs : Array[String] = []
  let exclude_globs : Array[String] = []
  let packages : Array[String] = []
  let exclude_packages : Array[String] = []
  let mut allow_large_repo = false
  let mut json = json_in
  let mut verbose = verbose_in
  let mut no_progress = false
  let n = argv.length()
  let mut i = start
  while i < n {
    let a = argv[i]
    if !is_flag(a) {
      match source {
        None => source = Some(a)
        Some(_) => return Err("unexpected positional argument: " + a)
      }
    } else if a == "--out" {
      match take_value(argv, i, "--out") {
        Ok(v) => {
          out = v
          out_set = true
        }
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--lang" {
      match take_value(argv, i, "--lang") {
        Ok(v) => {
          lang = v
          lang_set = true
        }
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--model" {
      match take_value(argv, i, "--model") {
        Ok(v) => model = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--provider" {
      match take_value(argv, i, "--provider") {
        Ok(v) => provider = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--token-env" {
      match take_value(argv, i, "--token-env") {
        Ok(v) => {
          token_env = v
          token_env_explicit = true
        }
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--source-token-env" {
      match take_value(argv, i, "--source-token-env") {
        Ok(v) => source_token_env = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--base-url" {
      match take_value(argv, i, "--base-url") {
        Ok(v) => base_url = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--proxy" {
      match take_value(argv, i, "--proxy") {
        Ok(v) => proxy = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--ca-bundle" {
      match take_value(argv, i, "--ca-bundle") {
        Ok(v) => ca_bundle = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--timeout-ms" {
      match take_value(argv, i, "--timeout-ms") {
        Ok(v) => timeout_ms = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--concurrency" {
      match take_value(argv, i, "--concurrency") {
        Ok(v) => concurrency = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--api-version" {
      match take_value(argv, i, "--api-version") {
        Ok(v) => api_version = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--deployment" {
      match take_value(argv, i, "--deployment") {
        Ok(v) => deployment = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--index" {
      match take_value(argv, i, "--index") {
        Ok(v) => index_dir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--subdir" {
      match take_value(argv, i, "--subdir") {
        Ok(v) => subdir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--branch" {
      match take_value(argv, i, "--branch") {
        Ok(v) => branch = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--tag" {
      match take_value(argv, i, "--tag") {
        Ok(v) => tag = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--commit" {
      match take_value(argv, i, "--commit") {
        Ok(v) => commit_ref = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--max-pages" {
      match take_value(argv, i, "--max-pages") {
        Ok(v) => max_pages = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--include" {
      match take_value(argv, i, "--include") {
        Ok(v) => include_globs.push(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--exclude" {
      match take_value(argv, i, "--exclude") {
        Ok(v) => exclude_globs.push(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--package" {
      match take_value(argv, i, "--package") {
        Ok(v) => packages.push(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--exclude-package" {
      match take_value(argv, i, "--exclude-package") {
        Ok(v) => exclude_packages.push(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--allow-large-repo" {
      allow_large_repo = true
    } else if a == "--max-tokens" {
      match take_value(argv, i, "--max-tokens") {
        Ok(v) => max_tokens = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--max-output-tokens" {
      match take_value(argv, i, "--max-output-tokens") {
        Ok(v) => max_output_tokens = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--reasoning-effort" {
      match take_value(argv, i, "--reasoning-effort") {
        Ok(v) =>
          if @session.is_valid_reasoning_effort(v) {
            reasoning_effort = v
          } else {
            return Err(
              "invalid --reasoning-effort: expected one of none, minimal, low, medium, high",
            )
          }
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--min-source-citation-ratio" {
      match take_value(argv, i, "--min-source-citation-ratio") {
        Ok(v) => min_source_citation_ratio = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--thin-max-files" {
      match take_value(argv, i, "--thin-max-files") {
        Ok(v) => thin_max_files = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--thin-max-bytes" {
      match take_value(argv, i, "--thin-max-bytes") {
        Ok(v) => thin_max_bytes = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--max-cost" {
      match take_value(argv, i, "--max-cost") {
        Ok(v) => max_cost = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--scope" {
      match take_value(argv, i, "--scope") {
        Ok(v) => scope = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--source-links" {
      match take_value(argv, i, "--source-links") {
        Ok(v) => source_links = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--source-base" {
      match take_value(argv, i, "--source-base") {
        Ok(v) => source_base = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--output-format" {
      match take_value(argv, i, "--output-format") {
        Ok(v) => output_format = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--dry-run" {
      dry_run = true
    } else if a == "--strict-quality" {
      strict_quality = true
    } else if a == "--planning" {
      match take_value(argv, i, "--planning") {
        Ok(v) => planning = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--generator" {
      match take_value(argv, i, "--generator") {
        Ok(v) => generator = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--replan" {
      replan = true
    } else if a == "--allow-partial" {
      allow_partial = true
    } else if a == "--force" {
      force = true
    } else if a == "--no-cache" {
      no_cache = true
    } else if a == "--single-file" {
      single_file = true
    } else if a == "--embed" {
      embed = true
    } else if a == "--no-proxy" {
      no_proxy = true
    } else if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else if a == "--no-progress" {
      no_progress = true
    } else {
      return Err("unknown flag for generate: " + a)
    }
    i = i + 1
  }
  let flags = GenerateFlags::{
    source,
    out,
    lang,
    dry_run,
    model,
    provider,
    token_env,
    token_env_explicit,
    source_token_env,
    base_url,
    proxy,
    no_proxy,
    ca_bundle,
    timeout_ms,
    concurrency,
    api_version,
    deployment,
    json,
    verbose,
    no_progress,
    allow_partial,
    force,
    no_cache,
    single_file,
    embed,
    index_dir,
    subdir,
    branch,
    tag,
    commit_ref,
    max_pages,
    max_tokens,
    max_output_tokens,
    reasoning_effort,
    strict_quality,
    planning,
    generator,
    replan,
    min_source_citation_ratio,
    thin_max_files,
    thin_max_bytes,
    max_cost,
    scope,
    source_links,
    source_base,
    output_format,
    include_globs,
    exclude_globs,
    packages,
    exclude_packages,
    allow_large_repo,
    lang_set,
    out_set,
    cfg_include: [],
    cfg_exclude: [],
    cfg_max_files: 0,
    cfg_max_size_bytes: 0,
    cfg_max_pages: None,
    cfg_max_deep_packages: None,
    cfg_require_citations: None,
    cfg_require_mermaid_check: None,
    cfg_coverage_warn_below: None,
    cfg_min_source_citation_ratio: None,
    cfg_thin_max_files: None,
    cfg_thin_max_bytes: None,
    cfg_model_max_output_tokens: None,
    cfg_model_response_timeout_ms: None,
    price_per_1k: None,
  }
  Ok(Generate(flags))
}

///|
fn parse_update(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  let mut source : String? = None
  let mut snapshot : String? = None
  let mut lang = "zh"
  let mut lang_set = false
  let mut dry_run = false
  let mut model = ""
  let mut provider = ""
  let mut token_env = ""
  let mut token_env_explicit = false
  let mut source_token_env = ""
  let mut base_url = ""
  let mut proxy = ""
  let mut no_proxy = false
  let mut ca_bundle = ""
  let mut timeout_ms : String? = None
  let mut concurrency : String? = None
  let mut api_version = ""
  let mut deployment = ""
  let mut allow_partial = false
  let mut force = false
  let mut no_cache = false
  let mut subdir = ""
  let mut branch = ""
  let mut tag = ""
  let mut commit_ref = ""
  let mut max_tokens : String? = None
  let mut max_output_tokens : String? = None
  let mut reasoning_effort = ""
  let mut strict_quality = false
  let mut planning = "deterministic"
  let mut generator = "llm"
  let mut replan = false
  let mut min_source_citation_ratio : String? = None
  let mut thin_max_files : String? = None
  let mut thin_max_bytes : String? = None
  let mut max_cost : String? = None
  let mut scope : String? = None
  let mut source_links : String? = None
  let mut source_base : String? = None
  let mut output_format = "json"
  let packages : Array[String] = []
  let exclude_packages : Array[String] = []
  let mut allow_large_repo = false
  let mut json = json_in
  let mut verbose = verbose_in
  let mut no_progress = false
  let n = argv.length()
  let mut i = start
  while i < n {
    let a = argv[i]
    if !is_flag(a) {
      match source {
        None => source = Some(a)
        Some(_) => return Err("unexpected positional argument: " + a)
      }
    } else if a == "--snapshot" {
      match take_value(argv, i, "--snapshot") {
        Ok(v) => snapshot = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--lang" {
      match take_value(argv, i, "--lang") {
        Ok(v) => {
          lang = v
          lang_set = true
        }
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--model" {
      match take_value(argv, i, "--model") {
        Ok(v) => model = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--provider" {
      match take_value(argv, i, "--provider") {
        Ok(v) => provider = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--token-env" {
      match take_value(argv, i, "--token-env") {
        Ok(v) => {
          token_env = v
          token_env_explicit = true
        }
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--source-token-env" {
      match take_value(argv, i, "--source-token-env") {
        Ok(v) => source_token_env = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--base-url" {
      match take_value(argv, i, "--base-url") {
        Ok(v) => base_url = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--proxy" {
      match take_value(argv, i, "--proxy") {
        Ok(v) => proxy = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--ca-bundle" {
      match take_value(argv, i, "--ca-bundle") {
        Ok(v) => ca_bundle = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--timeout-ms" {
      match take_value(argv, i, "--timeout-ms") {
        Ok(v) => timeout_ms = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--concurrency" {
      match take_value(argv, i, "--concurrency") {
        Ok(v) => concurrency = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--api-version" {
      match take_value(argv, i, "--api-version") {
        Ok(v) => api_version = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--deployment" {
      match take_value(argv, i, "--deployment") {
        Ok(v) => deployment = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--subdir" {
      match take_value(argv, i, "--subdir") {
        Ok(v) => subdir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--branch" {
      match take_value(argv, i, "--branch") {
        Ok(v) => branch = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--tag" {
      match take_value(argv, i, "--tag") {
        Ok(v) => tag = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--commit" {
      match take_value(argv, i, "--commit") {
        Ok(v) => commit_ref = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--max-tokens" {
      match take_value(argv, i, "--max-tokens") {
        Ok(v) => max_tokens = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--max-output-tokens" {
      match take_value(argv, i, "--max-output-tokens") {
        Ok(v) => max_output_tokens = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--reasoning-effort" {
      match take_value(argv, i, "--reasoning-effort") {
        Ok(v) =>
          if @session.is_valid_reasoning_effort(v) {
            reasoning_effort = v
          } else {
            return Err(
              "invalid --reasoning-effort: expected one of none, minimal, low, medium, high",
            )
          }
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--min-source-citation-ratio" {
      match take_value(argv, i, "--min-source-citation-ratio") {
        Ok(v) => min_source_citation_ratio = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--thin-max-files" {
      match take_value(argv, i, "--thin-max-files") {
        Ok(v) => thin_max_files = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--thin-max-bytes" {
      match take_value(argv, i, "--thin-max-bytes") {
        Ok(v) => thin_max_bytes = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--max-cost" {
      match take_value(argv, i, "--max-cost") {
        Ok(v) => max_cost = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--scope" {
      match take_value(argv, i, "--scope") {
        Ok(v) => scope = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--source-links" {
      match take_value(argv, i, "--source-links") {
        Ok(v) => source_links = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--source-base" {
      match take_value(argv, i, "--source-base") {
        Ok(v) => source_base = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--output-format" {
      match take_value(argv, i, "--output-format") {
        Ok(v) => output_format = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--package" {
      match take_value(argv, i, "--package") {
        Ok(v) => packages.push(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--exclude-package" {
      match take_value(argv, i, "--exclude-package") {
        Ok(v) => exclude_packages.push(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--allow-large-repo" {
      allow_large_repo = true
    } else if a == "--dry-run" {
      dry_run = true
    } else if a == "--strict-quality" {
      strict_quality = true
    } else if a == "--planning" {
      match take_value(argv, i, "--planning") {
        Ok(v) => planning = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--generator" {
      match take_value(argv, i, "--generator") {
        Ok(v) => generator = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--replan" {
      replan = true
    } else if a == "--allow-partial" {
      allow_partial = true
    } else if a == "--force" {
      force = true
    } else if a == "--no-cache" {
      no_cache = true
    } else if a == "--no-proxy" {
      no_proxy = true
    } else if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else if a == "--no-progress" {
      no_progress = true
    } else {
      return Err("unknown flag for update: " + a)
    }
    i = i + 1
  }
  let flags = UpdateFlags::{
    source,
    snapshot,
    lang,
    dry_run,
    model,
    provider,
    token_env,
    token_env_explicit,
    source_token_env,
    base_url,
    proxy,
    no_proxy,
    ca_bundle,
    timeout_ms,
    concurrency,
    api_version,
    deployment,
    json,
    verbose,
    no_progress,
    allow_partial,
    force,
    no_cache,
    subdir,
    branch,
    tag,
    commit_ref,
    max_tokens,
    max_output_tokens,
    reasoning_effort,
    strict_quality,
    planning,
    generator,
    replan,
    min_source_citation_ratio,
    thin_max_files,
    thin_max_bytes,
    max_cost,
    scope,
    source_links,
    source_base,
    output_format,
    lang_set,
    packages,
    exclude_packages,
    allow_large_repo,
    cfg_include: [],
    cfg_exclude: [],
    cfg_max_files: 0,
    cfg_max_size_bytes: 0,
    cfg_max_pages: None,
    cfg_max_deep_packages: None,
    cfg_require_citations: None,
    cfg_require_mermaid_check: None,
    cfg_coverage_warn_below: None,
    cfg_min_source_citation_ratio: None,
    cfg_thin_max_files: None,
    cfg_thin_max_bytes: None,
    cfg_model_max_output_tokens: None,
    cfg_model_response_timeout_ms: None,
    price_per_1k: None,
  }
  Ok(Update(flags))
}

///|
fn parse_init(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  // init accepts --json/--verbose for consistency with the global surface
  // (they do not change its output) and the additive `--ci <template>` flag.
  let _ = (json_in, verbose_in)
  let mut ci : String? = None
  let n = argv.length()
  let mut i = start
  while i < n {
    let a = argv[i]
    if a == "--json" || a == "--verbose" {
      ()
    } else if a == "--ci" {
      match take_value(argv, i, "--ci") {
        Ok(v) =>
          if ci_template_known(v) {
            ci = Some(v)
          } else {
            return Err(
              "invalid --ci template: " +
              v +
              " (expected one of github, gitlab, github-refresh, gitlab-refresh)",
            )
          }
        Err(e) => return Err(e)
      }
      i = i + 1
    } else {
      return Err("unknown flag for init: " + a)
    }
    i = i + 1
  }
  match ci {
    Some(template) => Ok(InitCi(template))
    None => Ok(Init)
  }
}

///|
fn parse_validate(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  let mut source : String? = None
  let mut out = "wiki"
  let mut lang = "zh"
  let mut subdir = ""
  let mut json = json_in
  let mut verbose = verbose_in
  let mut strict = false
  let mut min_source_citation_ratio : String? = None
  let n = argv.length()
  let mut i = start
  while i < n {
    let a = argv[i]
    if !is_flag(a) {
      match source {
        None => source = Some(a)
        Some(_) => return Err("unexpected positional argument: " + a)
      }
    } else if a == "--out" {
      match take_value(argv, i, "--out") {
        Ok(v) => out = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--lang" {
      match take_value(argv, i, "--lang") {
        Ok(v) => lang = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--subdir" {
      match take_value(argv, i, "--subdir") {
        Ok(v) => subdir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else if a == "--strict" {
      strict = true
    } else if a == "--min-source-citation-ratio" {
      match take_value(argv, i, "--min-source-citation-ratio") {
        Ok(v) => min_source_citation_ratio = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else {
      return Err("unknown flag for validate: " + a)
    }
    i = i + 1
  }
  Ok(
    Validate(ValidateFlags::{
      source,
      out,
      lang,
      json,
      verbose,
      subdir,
      strict,
      min_source_citation_ratio,
    }),
  )
}

///|
fn parse_search(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  let mut query : String? = None
  let mut source : String? = None
  let mut limit : Int32 = 10
  let mut subdir = ""
  let mut index_dir = ".moonwiki/index"
  let mut json = json_in
  let mut verbose = verbose_in
  let n = argv.length()
  let mut i = start
  while i < n {
    let a = argv[i]
    if !is_flag(a) {
      match query {
        None => query = Some(a)
        Some(_) =>
          match source {
            None => source = Some(a)
            Some(_) => return Err("unexpected positional argument: " + a)
          }
      }
    } else if a == "--limit" {
      match take_value(argv, i, "--limit") {
        Ok(v) =>
          match parse_int32(v) {
            Ok(l) => limit = l
            Err(e) => return Err("--limit " + e)
          }
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--subdir" {
      match take_value(argv, i, "--subdir") {
        Ok(v) => subdir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--index" {
      match take_value(argv, i, "--index") {
        Ok(v) => index_dir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else {
      return Err("unknown flag for search: " + a)
    }
    i = i + 1
  }
  let q = match query {
    Some(s) => s
    None => return Err("search requires a query argument")
  }
  Ok(
    Search(SearchFlags::{
      source,
      query: q,
      limit,
      json,
      verbose,
      subdir,
      index_dir,
    }),
  )
}

///|
fn parse_index(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  let n = argv.length()
  if start >= n {
    return Err("index requires a subcommand: rebuild")
  }
  let sub = argv[start]
  if sub != "rebuild" {
    return Err("unknown index subcommand: " + sub)
  }
  let mut source : String? = None
  let mut subdir = ""
  let mut index_dir = ".moonwiki/index"
  let mut embed = false
  let mut json = json_in
  let mut verbose = verbose_in
  let mut i = start + 1
  while i < n {
    let a = argv[i]
    if !is_flag(a) {
      match source {
        None => source = Some(a)
        Some(_) => return Err("unexpected positional argument: " + a)
      }
    } else if a == "--subdir" {
      match take_value(argv, i, "--subdir") {
        Ok(v) => subdir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--index" {
      match take_value(argv, i, "--index") {
        Ok(v) => index_dir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--embed" {
      embed = true
    } else if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else {
      return Err("unknown flag for index: " + a)
    }
    i = i + 1
  }
  Ok(Index(IndexFlags::{ source, json, verbose, subdir, embed, index_dir, }))
}

///|
fn parse_config(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  let n = argv.length()
  if start >= n {
    return Err("config requires an action: list | get | set | pricing")
  }
  // Accept leading flags before the action (`mw config --user list`) as well as
  // after it (`mw config list --user`); both spellings are natural in a shell.
  let mut json = json_in
  let mut verbose = verbose_in
  let mut user = false
  let mut i = start
  while i < n && is_flag(argv[i]) {
    let a = argv[i]
    if a == "--user" {
      user = true
    } else if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else {
      return Err("unknown flag for config: " + a)
    }
    i = i + 1
  }
  if i >= n {
    return Err("config requires an action: list | get | set | pricing")
  }
  let action = argv[i]
  i = i + 1
  if action == "pricing" {
    return parse_config_pricing(argv, i, json, verbose)
  }
  if action != "list" && action != "get" && action != "set" {
    return Err("unknown config action: " + action)
  }
  let mut key : String? = None
  let mut value : String? = None
  while i < n {
    let a = argv[i]
    if !is_flag(a) {
      match key {
        None => key = Some(a)
        Some(_) =>
          match value {
            None => value = Some(a)
            Some(_) => return Err("unexpected positional argument: " + a)
          }
      }
    } else if a == "--user" {
      user = true
    } else if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else {
      return Err("unknown flag for config: " + a)
    }
    i = i + 1
  }
  if action == "get" && key == None {
    return Err("config get requires a key")
  }
  if action == "set" && (key == None || value == None) {
    return Err("config set requires a key and a value")
  }
  Ok(
    Config(ConfigFlags::{
      action,
      key,
      value,
      json,
      verbose,
      pricing_action: "",
      pricing_path: ".moonwiki/pricing.toml",
      pricing_model: None,
      pricing_input: None,
      pricing_output: None,
      user,
    }),
  )
}

///|
/// Parse \`config pricing <init|set|list> [flags]\` (task-7).
///
/// \`set\` takes exactly three positionals: the model id, the input price and the
/// output price in USD per million tokens (product-spec §6.5 schema). The price
/// table path defaults to \`.moonwiki/pricing.toml\` and can be overridden with
/// \`--pricing-path <path>\` for tests / non-default worktrees.
fn parse_config_pricing(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  let n = argv.length()
  if start >= n {
    return Err("config pricing requires a subcommand: init | set | list")
  }
  let sub = argv[start]
  if sub != "init" && sub != "set" && sub != "list" {
    return Err("unknown pricing subcommand: " + sub)
  }
  let positionals : Array[String] = []
  let mut pricing_path = ".moonwiki/pricing.toml"
  let mut json = json_in
  let mut verbose = verbose_in
  let mut i = start + 1
  while i < n {
    let a = argv[i]
    if !is_flag(a) {
      positionals.push(a)
    } else if a == "--pricing-path" {
      match take_value(argv, i, "--pricing-path") {
        Ok(v) => pricing_path = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--user" {
      // Accepted for flag-parsing consistency; pricing stays a repo-local,
      // user-maintained table (never a user-level trusted config key).
      ()
    } else if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else {
      return Err("unknown flag for config pricing: " + a)
    }
    i = i + 1
  }
  let mut model : String? = None
  let mut input : String? = None
  let mut output : String? = None
  if sub == "set" {
    if positionals.length() != 3 {
      return Err(
        "config pricing set requires: <model> <input_usd_per_million> <output_usd_per_million>",
      )
    }
    model = Some(positionals[0])
    input = Some(positionals[1])
    output = Some(positionals[2])
  } else if positionals.length() != 0 {
    return Err("config pricing " + sub + " takes no positional arguments")
  }
  Ok(
    Config(ConfigFlags::{
      action: "pricing",
      key: None,
      value: None,
      json,
      verbose,
      pricing_action: sub,
      pricing_path,
      pricing_model: model,
      pricing_input: input,
      pricing_output: output,
      user: false,
    }),
  )
}

///|
/// Parse `mcp [source] [--subdir <path>] [--out <dir>] [--index <dir>]`.
/// Only these read-only flags exist; model/provider/credential/proxy flags and
/// every other unknown flag are argument errors (exit 2).
fn parse_mcp(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  // Global --json/--verbose before the subcommand are accepted lexically like
  // every other command but have no effect on the protocol channel.
  let _ = (json_in, verbose_in)
  let mut source : String? = None
  let mut subdir = ""
  let mut out = "wiki"
  let mut index_dir = ".moonwiki/index"
  let mut workspace : String? = None
  let n = argv.length()
  let mut i = start
  while i < n {
    let a = argv[i]
    if !is_flag(a) {
      match source {
        None => source = Some(a)
        Some(_) => return Err("unexpected positional argument: " + a)
      }
    } else if a == "--subdir" {
      match take_value(argv, i, "--subdir") {
        Ok(v) => subdir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--out" {
      match take_value(argv, i, "--out") {
        Ok(v) => out = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--index" {
      match take_value(argv, i, "--index") {
        Ok(v) => index_dir = v
        Err(e) => return Err(e)
      }
      i = i + 1
    } else if a == "--workspace" {
      match take_value(argv, i, "--workspace") {
        Ok(v) => workspace = Some(v)
        Err(e) => return Err(e)
      }
      i = i + 1
    } else {
      return Err("unknown flag for mcp: " + a)
    }
    i = i + 1
  }
  match workspace {
    Some(_) =>
      if source != None {
        return Err("--workspace cannot be combined with a positional source")
      } else if subdir != "" || out != "wiki" || index_dir != ".moonwiki/index" {
        return Err("--workspace cannot be combined with --subdir/--out/--index")
      }
    None => ()
  }
  Ok(Mcp(McpFlags::{ source, subdir, out, index_dir, workspace, }))
}

///|
/// Parse `workspace search <query> [--workspace <path>] [--limit <n>]
/// [--json] [--verbose]` and `workspace coverage [--workspace <path>]
/// [--json] [--verbose]` (ADR-067). Lexical parsing only; manifest validation
/// and aggregation happen in the command runners via api/session.
fn parse_workspace(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  let n = argv.length()
  if start >= n {
    return Err("workspace requires a subcommand: search | coverage")
  }
  let sub = argv[start]
  let mut workspace : String? = None
  let mut json = json_in
  let mut verbose = verbose_in
  let mut i = start + 1
  if sub == "search" {
    let mut query : String? = None
    let mut limit : Int32 = 10
    while i < n {
      let a = argv[i]
      if !is_flag(a) {
        match query {
          None => query = Some(a)
          Some(_) => return Err("unexpected positional argument: " + a)
        }
      } else if a == "--workspace" {
        match take_value(argv, i, "--workspace") {
          Ok(v) => workspace = Some(v)
          Err(e) => return Err(e)
        }
        i = i + 1
      } else if a == "--limit" {
        match take_value(argv, i, "--limit") {
          Ok(v) =>
            match parse_int32(v) {
              Ok(l) =>
                if l < 1 || l > 50 {
                  return Err("--limit must be an integer in [1, 50]")
                } else {
                  limit = l
                }
              Err(e) => return Err("--limit " + e)
            }
          Err(e) => return Err(e)
        }
        i = i + 1
      } else if a == "--json" {
        json = true
      } else if a == "--verbose" {
        verbose = true
      } else {
        return Err("unknown flag for workspace search: " + a)
      }
      i = i + 1
    }
    let q = match query {
      Some(s) => s
      None => return Err("workspace search requires a query argument")
    }
    Ok(
      WorkspaceSearch(WorkspaceSearchFlags::{
        query: q,
        workspace,
        limit,
        json,
        verbose,
      }),
    )
  } else if sub == "coverage" {
    while i < n {
      let a = argv[i]
      if !is_flag(a) {
        return Err("unexpected positional argument: " + a)
      } else if a == "--workspace" {
        match take_value(argv, i, "--workspace") {
          Ok(v) => workspace = Some(v)
          Err(e) => return Err(e)
        }
        i = i + 1
      } else if a == "--json" {
        json = true
      } else if a == "--verbose" {
        verbose = true
      } else {
        return Err("unknown flag for workspace coverage: " + a)
      }
      i = i + 1
    }
    Ok(WorkspaceCoverage(WorkspaceCoverageFlags::{ workspace, json, verbose, }))
  } else {
    Err(
      "unknown workspace subcommand: " + sub + " (expected search | coverage)",
    )
  }
}

///|
fn parse_doctor(
  argv : Array[String],
  start : Int32,
  json_in : Bool,
  verbose_in : Bool,
) -> Result[Command, String] {
  let mut json = json_in
  let mut verbose = verbose_in
  let n = argv.length()
  let mut i = start
  while i < n {
    let a = argv[i]
    if a == "--json" {
      json = true
    } else if a == "--verbose" {
      verbose = true
    } else {
      return Err("unknown flag for doctor: " + a)
    }
    i = i + 1
  }
  Ok(Doctor(DoctorFlags::{ json, verbose, }))
}
