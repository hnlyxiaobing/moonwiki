// `validate_config` use case: trust-domain validation of configuration
// (architecture redlines §"信任域与安全").
//
// The repository's `.moonwiki.toml` must never carry connection / credential /
// pricing fields (`base_url`, `api_key_env`, `proxy`, `pricing`) — those may
// only originate from a user-level trusted config or explicit CLI arguments.
// The use-case layer does not parse TOML or read files: the caller injects a
// parsed key view. Zero model, zero network, zero clock.

///|
/// Top-level config keys forbidden in the repository `.moonwiki.toml`.
let forbidden_repo_keys : Array[String] = [
  "base_url", "api_key_env", "proxy", "pricing",
]

///|
/// Validate the trust-domain rules for the supplied config views. Returns a
/// report listing every forbidden key found in the repository config.
pub fn[G, M, E, P : @spi.ProgressSink, C : @spi.CancellationToken] validate_config(
  services : Services[G, M, E, P],
  options : ConfigOptions,
  cancel : C,
) -> Result[ConfigReport, UseCaseError] {
  if options.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  match check_cancel(cancel) {
    Err(e) => return Err(e)
    _ => ()
  }
  emit_progress(
    services.progress,
    run_event("config.start", options.run_id, 0, "trust"),
  )
  let violations : Array[ConfigViolation] = []
  for key in options.repo_config.present_keys {
    if id_in(forbidden_repo_keys, key) {
      violations.push(ConfigViolation::{
        key,
        reason: "forbidden key in repository .moonwiki.toml (trust-domain): " +
        key,
      })
    }
  }
  // The user-level config is allowed to carry these keys (that is the trusted
  // origin); it is accepted for completeness but does not produce violations.
  let repo_ok = violations.length() == 0
  Ok(ConfigReport::{
    run_id: options.run_id,
    is_ok: repo_ok,
    violations,
    repo_ok,
  })
}
