///|
/// Total bytes of eligible entries that belong to a package root.
///
/// A `RepoPath` `p` belongs to package root `r` when `p == r` or
/// `p` starts with `r + "/"`; the repository root (`""`) captures
/// everything. Ineligible entries contribute 0 to the byte total.
fn bytes_in_root(
  snapshot : @model.Snapshot,
  root : @graph.PackagePath,
) -> Int64 {
  let entries = snapshot.entries()
  let root_str = root.to_string()
  let mut total : Int64 = 0
  for entry in entries {
    if !entry.eligible() {
      continue
    }
    let pstr = entry.path().to_string()
    let under = if root_str.length() == 0 {
      true
    } else {
      pstr == root_str || pstr.has_prefix(root_str + "/")
    }
    if under {
      total = total + entry.size().to_int64()
    }
  }
  total
}

///|
/// Estimate the token count for one package page.
///
/// Formula: `ceil(total_bytes / bytes_per_token) * token_multiplier`.
/// The multiplier comes from the page kind (1.5 × Architecture,
/// 1.3 × Entry, 1.0 × default). Results are rounded up to the next
/// whole token so callers always see non-negative integers.
pub fn estimate_tokens(
  snapshot : @model.Snapshot,
  root : @graph.PackagePath,
  kind : PageKind,
  bytes_per_token : Double,
) -> Int64 {
  let total_bytes = bytes_in_root(snapshot, root)
  if bytes_per_token <= 0.0 || total_bytes <= 0 {
    return 0
  }
  let base = total_bytes.to_double() / bytes_per_token
  let scaled = base * kind.token_multiplier()
  // Round up to next integer token.
  let floored = scaled.floor().to_int64()
  let has_fraction = scaled - scaled.floor() > 0.0
  if has_fraction && floored >= 0 {
    floored + 1
  } else {
    floored
  }
}

///|
/// Small safety margin added to a per-attempt input estimate.
pub const ATTEMPT_RESERVE_SAFETY_TOKENS : Int64 = 64L

///|
/// Estimate input tokens for one actual model prompt from its character
/// count (`chars / 4 + 64`), matching the existing bounded editorial planner
/// estimate. Pure and deterministic.
pub fn estimate_prompt_tokens(prompt_chars : Int64) -> Int64 {
  let chars = if prompt_chars < 0L { 0L } else { prompt_chars }
  chars / 4L + ATTEMPT_RESERVE_SAFETY_TOKENS
}

///|
/// Estimate the worst-case token reservation for one model attempt from the
/// actual constructed prompt size and the request's output-token ceiling.
///
/// This is intentionally separate from the planner's package-byte proxy score
/// (`estimate_tokens`): the attempt reservation must reflect the real prompt
/// plus requested output budget, not the whole package directory.
pub fn estimate_attempt_reserve_tokens(
  prompt_chars : Int64,
  output_tokens : Int64,
) -> Int64 {
  let output = if output_tokens < 0L { 0L } else { output_tokens }
  estimate_prompt_tokens(prompt_chars) + output
}

///|
/// Convert a token count into cost cents at the supplied per-1k-token
/// price (dollars). Returns `ceil(tokens / 1000 * price_per_1k * 100)`,
/// so fractional cents are always rounded up and the result is an
/// integer non-negative cent value.
pub fn estimate_cost_cents(tokens : Int64, price_per_1k : Double) -> Int64 {
  if tokens <= 0 || price_per_1k <= 0.0 {
    return 0
  }
  let scaled = tokens.to_double() / 1000.0 * price_per_1k * 100.0
  let floored = scaled.floor().to_int64()
  let has_fraction = scaled - scaled.floor() > 0.0
  if has_fraction && floored >= 0 {
    floored + 1
  } else {
    floored
  }
}
