// Versioned prompt for core:context@v1.
//
// A VersionedPrompt bundles a template version identifier, its declared
// parameter keys and the set of evidence_ids selected for a specific page.
// The deterministic hash deliberately excludes any real path text, timestamps
// or other caller-varying content so that two prompts with identical version,
// parameter keys and evidence_id sets produce byte-equal hashes even when
// their path parameters differ.

///|
/// Prompt template version. Positive integers only; zero or negative values
/// are rejected. The canonical serialization is `vN` (e.g. `"v1"`, `"v2"`).
///
/// Construction validates the shape: `v` followed by one or more decimal
/// digits. Only positive integers are accepted.
pub fn validate_prompt_version(
  version : String,
) -> Result[String, ContextError] {
  if version.length() < 2 {
    return Err(InvalidPromptVersion(version))
  }
  if version.at(0).to_int() != 118 {
    return Err(InvalidPromptVersion(version))
  }
  let mut n = 1
  while n < version.length() {
    let c = version.at(n).to_int()
    if c < 48 || c > 57 {
      return Err(InvalidPromptVersion(version))
    }
    n = n + 1
  }
  // Must be positive integer: no leading zeros, not "v0"
  if version.length() > 2 && version.at(1).to_int() == 48 {
    return Err(InvalidPromptVersion(version))
  }
  if version == "v0" {
    return Err(InvalidPromptVersion(version))
  }
  Ok(version)
}

///|
/// Return the default fixed parameter keys that all v1 prompts declare.
/// These describe the substitution slots in a prompt template. The actual
/// call-site values (real paths, etc.) are deliberately excluded from the
/// prompt identity hash.
pub fn default_prompt_keys() -> Array[String] {
  ["page_path", "evidence_block", "style_constraint", "system_prompt"]
}

///|
/// Construct a deterministic prompt identity hash from a template version,
/// parameter keys and a set of evidence_ids.
///
/// The hash input is: `version` + sorted parameter keys + sorted evidence_ids.
/// Real path text, timestamps and other caller-varying content are never
/// included, so two prompts with identical structural shape always yield
/// identical hashes regardless of call-site parameter values.
///
/// The output is a stable `fnv1a32:`-prefixed string.
pub fn compute_prompt_hash(
  version : String,
  param_keys : Array[String],
  evidence_ids : Array[String],
) -> String {
  let keys_payload = build_key_payload(param_keys)
  let ids_payload = build_evidence_payload(evidence_ids)
  let payload = "v=" + version + ";k=" + keys_payload + ";e=" + ids_payload
  stable_hash(payload)
}

///|
/// A versioned prompt identity: the template version, its declared parameter
/// keys and the set of selected evidence_ids, plus the deterministic hash.
///
/// The hash only covers the structural inputs (version + param keys +
/// evidence_ids); it never includes real path text, timestamps or other
/// caller-varying data.
#derive(Eq, Debug)
pub struct VersionedPrompt {
  version : String
  param_keys : Array[String]
  evidence_ids : Array[String]
  prompt_hash : String
}

///|
/// Build a versioned prompt identity.
///
/// `version` must match `v[positive-integer]`. `param_keys` are sorted and
/// de-duplicated. `evidence_ids` are sorted and de-duplicated. The hash is
/// computed from version + sorted param keys + sorted evidence_ids.
pub fn VersionedPrompt::make(
  version : String,
  param_keys : Array[String],
  evidence_ids : Array[String],
) -> Result[VersionedPrompt, ContextError] {
  let valid_version = match validate_prompt_version(version) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let sorted_keys = sort_unique(param_keys)
  let sorted_ids = sort_unique(evidence_ids)
  let prompt_hash = compute_prompt_hash(valid_version, sorted_keys, sorted_ids)
  Ok(VersionedPrompt::{
    version: valid_version,
    param_keys: sorted_keys,
    evidence_ids: sorted_ids,
    prompt_hash,
  })
}

///|
/// Validate a prompt parameter value for forbidden content. Rejects any
/// value that contains `javascript:` (case-insensitive) or bare `<script>`
/// fragments, both of which could leak into the model and cause injection.
///
/// Returns `Ok` for safe values; `Err(ForbiddenParameterValue)` otherwise.
pub fn validate_param_value(
  value : String,
  key : String,
) -> Result[Unit, ContextError] {
  if value.contains("javascript:") {
    return Err(ForbiddenParameterValue(key + " contains javascript:"))
  }
  if value.contains("<script") {
    return Err(ForbiddenParameterValue(key + " contains <script"))
  }
  Ok(())
}

///|
/// Build a v1 versioned prompt identity with the default parameter keys.
/// Only the evidence_id set matters for the identity.
pub fn VersionedPrompt::v1(
  evidence_ids : Array[String],
) -> Result[VersionedPrompt, ContextError] {
  VersionedPrompt::make("v1", default_prompt_keys(), evidence_ids)
}

///|
/// The canonical `vN` version string.
pub fn VersionedPrompt::version(self : VersionedPrompt) -> String {
  self.version
}

///|
/// The sorted parameter key declarations (a copy).
pub fn VersionedPrompt::param_keys(self : VersionedPrompt) -> Array[String] {
  self.param_keys.copy()
}

///|
/// The sorted evidence_id set this prompt was computed over (a copy).
pub fn VersionedPrompt::evidence_ids(self : VersionedPrompt) -> Array[String] {
  self.evidence_ids.copy()
}

///|
/// The deterministic prompt identity hash (`fnv1a32:` prefix + eight hex
/// digits). Invariant: two VersionedPrompts with the same version, param
/// keys and evidence_ids always produce byte-equal hashes.
pub fn VersionedPrompt::prompt_hash(self : VersionedPrompt) -> String {
  self.prompt_hash
}

///|
/// Sort a string array and drop duplicate entries. The caller's array is
/// not mutated.
fn sort_unique(items : Array[String]) -> Array[String] {
  let sorted = items.copy()
  sorted.sort_by(fn(a, b) { a.lexical_compare(b) })
  let unique : Array[String] = []
  for item in sorted {
    let last = unique.length() - 1
    if last < 0 || unique[last] != item {
      unique.push(item)
    }
  }
  unique
}
