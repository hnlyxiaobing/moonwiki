///|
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
  let floored = scaled.floor().to_int64()
  let has_fraction = scaled - scaled.floor() > 0.0
  if has_fraction && floored >= 0 {
    floored + 1
  } else {
    floored
  }
}

///|
fn context_char_budget_for_kind(kind : PageKind) -> Int64 {
  match kind {
    Architecture => 48_000L
    _ => 40_000L
  }
}

///|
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
pub const ATTEMPT_RESERVE_SAFETY_TOKENS : Int64 = 64L

///|
pub fn estimate_prompt_tokens(prompt_chars : Int64) -> Int64 {
  let chars = if prompt_chars < 0L { 0L } else { prompt_chars }
  chars / 4L + ATTEMPT_RESERVE_SAFETY_TOKENS
}

///|
pub fn estimate_attempt_reserve_tokens(
  prompt_chars : Int64,
  output_tokens : Int64,
) -> Int64 {
  let output = if output_tokens < 0L { 0L } else { output_tokens }
  estimate_prompt_tokens(prompt_chars) + output
}

///|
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
