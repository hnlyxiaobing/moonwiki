// Log-safe credential redaction for cli diagnostics (task-10).
//
// Credentials never reach the normal log/report paths (the api assembly keeps
// them in memory only). This helper exists for the rare explicit diagnostic and
// preserves the product-spec §10.3 rule: a token is shown only by its last four
// characters, or fully hidden when shorter. The actual masking rule lives in
// api:session so every entry point (cli, VS Code spawner, eval) masks alike.

///|
/// Redact a credential for log output: `***` plus the last four characters.
///
/// Short secrets are fully hidden so the mask can never reconstruct them.
pub fn redact_secret(secret : String) -> String {
  @session.mask_secret(secret)
}
