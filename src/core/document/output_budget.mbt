///|
pub const PAGE_OUTPUT_TOKENS_MIN : Int32 = 1_024

///|
pub const PAGE_OUTPUT_TOKENS_MAX : Int32 = 16_384

///|
pub const PAGE_OUTPUT_TOKENS_OVERRIDE_MIN : Int32 = 256

///|
pub const PAGE_OUTPUT_CHARS_PER_TOKEN : Int32 = 8

///|
pub const PAGE_OUTPUT_UNKNOWN_PROVIDER_FALLBACK : Int32 = 8_192

///|
pub const PAGE_OUTPUT_STRUCTURE_OVERHEAD : Int32 = 2_400

///|
pub const PAGE_OUTPUT_PREFERRED_MARGIN_PERCENT : Int32 = 25

///|
fn clamp_output_tokens(value : Int32, lo : Int32, hi : Int32) -> Int32 {
  if value < lo {
    lo
  } else if value > hi {
    hi
  } else {
    value
  }
}

///|
pub fn page_output_base_tokens(doc_kind : DocKind) -> Int32 {
  match doc_kind {
    Overview => 3_000
    Architecture => 8_000
    Layer => 3_500
    Module => 5_000
    Flow => 3_000
    Api => 3_000
    Config => 2_000
    Ops => 2_500
    Testing => 2_500
    Glossary => 1_500
    Faq => 1_500
    Coverage => 1_500
    Index => 1_000
  }
}

///|
pub fn page_output_token_budget(
  doc_kind : DocKind,
  evidence_chars : Int32,
) -> Int32 {
  let extra = if evidence_chars > 0 {
    evidence_chars / PAGE_OUTPUT_CHARS_PER_TOKEN
  } else {
    0
  }
  clamp_output_tokens(
    page_output_base_tokens(doc_kind) + extra,
    PAGE_OUTPUT_TOKENS_MIN,
    PAGE_OUTPUT_TOKENS_MAX,
  )
}

///|
pub fn page_output_language_tokens_per_100_chars(language : String) -> Int32 {
  let lower = language.to_lower()
  if lower.has_prefix("en") {
    35
  } else {
    100
  }
}

///|
pub fn page_contract_output_tokens(
  doc_kind : DocKind,
  language : String,
) -> Int32 {
  let chars = doc_kind.min_chars()
  let per_100 = page_output_language_tokens_per_100_chars(language)
  let body_tokens = (chars * per_100 + 99) / 100
  clamp_output_tokens(
    body_tokens + PAGE_OUTPUT_STRUCTURE_OVERHEAD,
    PAGE_OUTPUT_TOKENS_MIN,
    PAGE_OUTPUT_TOKENS_MAX,
  )
}

///|
pub fn page_preferred_output_tokens(
  doc_kind : DocKind,
  language : String,
) -> Int32 {
  let required = page_contract_output_tokens(doc_kind, language)
  let preferred = required +
    (required * PAGE_OUTPUT_PREFERRED_MARGIN_PERCENT + 99) / 100
  clamp_output_tokens(preferred, PAGE_OUTPUT_TOKENS_MIN, PAGE_OUTPUT_TOKENS_MAX)
}

///|
pub const PAGE_COMPACT_MIN_RATIO_PERCENT : Int32 = 50

///|
pub fn page_compact_min_chars(
  doc_kind : DocKind,
  language : String,
  request_tokens : Int32,
) -> Int32 {
  let full = doc_kind.min_chars()
  if request_tokens <= 0 {
    return full
  }
  let per_100 = page_output_language_tokens_per_100_chars(language)
  let body_tokens = if request_tokens > PAGE_OUTPUT_STRUCTURE_OVERHEAD {
    request_tokens - PAGE_OUTPUT_STRUCTURE_OVERHEAD
  } else {
    0
  }
  let budget_chars = body_tokens * 100 / per_100
  let ratio_floor = full * PAGE_COMPACT_MIN_RATIO_PERCENT / 100
  let floor = if ratio_floor > full { full } else { ratio_floor }
  let target = if budget_chars > floor { budget_chars } else { floor }
  if target > full {
    full
  } else {
    target
  }
}

///|
#derive(Eq, Debug)
pub struct PageOutputTokenPlan {
  required_tokens : Int32
  preferred_tokens : Int32
  request_tokens : Int32
  compact : Bool
  capability_unknown : Bool
}

///|
pub fn PageOutputTokenPlan::required_tokens(
  self : PageOutputTokenPlan,
) -> Int32 {
  self.required_tokens
}

///|
pub fn PageOutputTokenPlan::preferred_tokens(
  self : PageOutputTokenPlan,
) -> Int32 {
  self.preferred_tokens
}

///|
pub fn PageOutputTokenPlan::request_tokens(self : PageOutputTokenPlan) -> Int32 {
  self.request_tokens
}

///|
pub fn PageOutputTokenPlan::compact(self : PageOutputTokenPlan) -> Bool {
  self.compact
}

///|
pub fn PageOutputTokenPlan::capability_unknown(
  self : PageOutputTokenPlan,
) -> Bool {
  self.capability_unknown
}

///|
pub fn plan_page_output_tokens(
  doc_kind : DocKind,
  language : String,
  requested : Int32,
  provider_max : Int32,
) -> PageOutputTokenPlan {
  let required = page_contract_output_tokens(doc_kind, language)
  let preferred = page_preferred_output_tokens(doc_kind, language)
  let capability_unknown = provider_max <= 0
  if requested > 0 {
    let request_tokens = clamp_output_tokens(
      requested,
      PAGE_OUTPUT_TOKENS_OVERRIDE_MIN,
      PAGE_OUTPUT_TOKENS_MAX,
    )
    return PageOutputTokenPlan::{
      required_tokens: required,
      preferred_tokens: preferred,
      request_tokens,
      compact: request_tokens < required,
      capability_unknown,
    }
  }
  if capability_unknown {
    let fallback = if preferred < PAGE_OUTPUT_UNKNOWN_PROVIDER_FALLBACK {
      preferred
    } else {
      PAGE_OUTPUT_UNKNOWN_PROVIDER_FALLBACK
    }
    return PageOutputTokenPlan::{
      required_tokens: required,
      preferred_tokens: preferred,
      request_tokens: fallback,
      compact: required > fallback,
      capability_unknown: true,
    }
  }
  let request_tokens = if provider_max >= preferred {
    preferred
  } else {
    clamp_output_tokens(provider_max, 1, PAGE_OUTPUT_TOKENS_MAX)
  }
  PageOutputTokenPlan::{
    required_tokens: required,
    preferred_tokens: preferred,
    request_tokens,
    compact: provider_max < required,
    capability_unknown: false,
  }
}

///|
pub fn resolve_page_output_token_budget(
  doc_kind : DocKind,
  evidence_chars : Int32,
  requested : Int32,
  provider_max : Int32,
) -> Int32 {
  if requested <= 0 {
    let derived = page_output_token_budget(doc_kind, evidence_chars)
    if provider_max > 0 && derived > provider_max {
      provider_max
    } else {
      derived
    }
  } else {
    clamp_output_tokens(
      requested,
      PAGE_OUTPUT_TOKENS_OVERRIDE_MIN,
      PAGE_OUTPUT_TOKENS_MAX,
    )
  }
}
