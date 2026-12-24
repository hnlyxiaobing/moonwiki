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
/// Context character budget mirrored from the page context selector policy
/// (`selector_policy_for_kind` in app/usecases): Architecture 48,000 chars,
/// every other page kind 40,000 chars. Because UTF-8 character count never
/// exceeds byte count, a page's selected evidence bytes never exceed this cap.
fn context_char_budget_for_kind(kind : PageKind) -> Int64 {
  match kind {
    Architecture => 48_000L
    _ => 40_000L
  }
}

///|
/// Bounded per-page evidence token estimate for planning and budget shrink.
///
/// Unlike `estimate_tokens` (whole-subtree byte proxy), this caps `scope_bytes`
/// at the kind's context selector character budget before applying the kind
/// multiplier and `bytes_per_token`. Planner budget shrink therefore compares
/// budgets against what a page's context pack can actually carry, instead of
/// the full directory byte volume.
pub fn estimate_bounded_page_tokens(
  scope_bytes : Int64,
  kind : PageKind,
  bytes_per_token : Double,
) -> Int64 {
  let max_chars = context_char_budget_for_kind(kind)
  let bounded = if scope_bytes < 0L {
    0L
  } else if scope_bytes > max_chars {
    max_chars
  } else {
    scope_bytes
  }
  if bytes_per_token <= 0.0 || bounded <= 0L {
    return 0L
  }
  let scaled = bounded.to_double() / bytes_per_token * kind.token_multiplier()
  let floored = scaled.floor().to_int64()
  if scaled - scaled.floor() > 0.0 && floored >= 0 {
    floored + 1
  } else {
    floored
  }
}

///|
/// Eligible bytes in a split child page's evidence scope: the child segment
/// subtree plus files directly under the parent package root (mirrors
/// `path_in_page_scope` for split children).
fn split_child_scope_bytes(
  snapshot : @model.Snapshot,
  root : String,
  segment : String,
) -> Int64 {
  let child_root = if root.length() == 0 {
    segment
  } else {
    root + "/" + segment
  }
  let prefix = root + "/"
  let mut total : Int64 = 0
  for entry in snapshot.entries() {
    if !entry.eligible() {
      continue
    }
    let path = entry.path().to_string()
    let size = entry.size().to_int64()
    if path == child_root || path.has_prefix(child_root + "/") {
      total = total + size
    } else if root.length() > 0 && path.has_prefix(prefix) {
      let rest = path[prefix.length():].to_owned()
      match rest.find("/") {
        None => total = total + size
        Some(_) => ()
      }
    }
  }
  total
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

///|
/// Convert a token count into micro-USD (`1e-6` USD) at `price_per_1k`
/// (dollars per 1k tokens). Returns `ceil(tokens / 1000 * price_per_1k *
/// 1_000_000)` so fractional micro-dollars round up conservatively while
/// avoiding the per-page whole-cent inflation of `estimate_cost_cents`.
pub fn estimate_cost_micros(tokens : Int64, price_per_1k : Double) -> Int64 {
  if tokens <= 0 || price_per_1k <= 0.0 {
    return 0
  }
  let scaled = tokens.to_double() / 1000.0 * price_per_1k * 1_000_000.0
  let floored = scaled.floor().to_int64()
  let has_fraction = scaled - scaled.floor() > 0.0
  if has_fraction && floored >= 0 {
    floored + 1
  } else {
    floored
  }
}
