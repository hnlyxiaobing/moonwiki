// Per-page model output budget (ADR-012 §A).
//
// A page contract has a deterministic body-length target per `DocKind`; a
// single provider call must be given enough output room to reach it without
// letting a misbehaving provider stream unbounded text. The budget is a pure
// function of the document kind and the amount of evidence offered to the
// page, so the same plan always produces the same request.

///|
/// Lower bound for a derived per-page output budget.
pub const PAGE_OUTPUT_TOKENS_MIN : Int32 = 1_024

///|
/// Upper bound for every per-page output budget (derived or overridden).
pub const PAGE_OUTPUT_TOKENS_MAX : Int32 = 16_384

///|
/// Lower bound accepted for an explicit `--max-output-tokens` override.
pub const PAGE_OUTPUT_TOKENS_OVERRIDE_MIN : Int32 = 256

///|
/// Evidence characters assumed to need one extra output token (a
/// deterministic approximation, not a tokenizer claim).
pub const PAGE_OUTPUT_CHARS_PER_TOKEN : Int32 = 8

///|
/// Unknown-provider safety ceiling for automatic output requests (ADR-022).
///
/// `ModelCapabilities.max_output_tokens == 0` means "not declared", not
/// "2048 is the model limit". Until the user declares a real capability with
/// `model.max_output_tokens`, the planner requests at most this common output
/// budget and lets the per-page adaptive recovery choose a compact retry.
pub const PAGE_OUTPUT_UNKNOWN_PROVIDER_FALLBACK : Int32 = 8_192

///|
/// Fixed output-token overhead for the PageJson envelope, headings, citation
/// lines and diagram metadata (deterministic approximation, not a tokenizer
/// claim; ADR-022, calibrated by ADR-026 after real Flow/Api pages truncated at
/// 2750 tokens while Module pages with 6500 did not).
pub const PAGE_OUTPUT_STRUCTURE_OVERHEAD : Int32 = 2_400

///|
/// Preferred-output margin over the contract minimum, in percent (25%).
pub const PAGE_OUTPUT_PREFERRED_MARGIN_PERCENT : Int32 = 25

///|
/// Clamp `value` into `[lo, hi]`.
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
/// Base output budget for a document kind, before any evidence scaling.
///
/// The values roughly track `DocKind::min_chars`: Architecture/Module get the
/// most room, tiny reference pages get the least. They are defaults, not
/// provider limits; the frozen `api:spi` contract is unchanged.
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
/// Derive the per-page output budget from the document kind and the evidence
/// size offered to the page.
///
/// `evidence_chars` is the total character count of the selected evidence
/// items; negative values are treated as zero. The result is clamped into
/// `[PAGE_OUTPUT_TOKENS_MIN, PAGE_OUTPUT_TOKENS_MAX]` so a huge evidence pack
/// cannot request an unbounded response.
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
/// Estimated output tokens per 100 body characters for the output language.
///
/// Chinese and unknown languages use the conservative 1 token per character;
/// English uses 35 tokens per 100 characters. This is a deterministic budget
/// input, not a tokenizer claim (ADR-022).
pub fn page_output_language_tokens_per_100_chars(language : String) -> Int32 {
  let lower = language.to_lower()
  if lower.has_prefix("en") {
    35
  } else {
    100
  }
}

///|
/// Contract-driven minimum output tokens for one page (ADR-022).
///
/// Derived from the page contract's required body length (`DocKind::min_chars`,
/// scaled by output language) plus the fixed PageJson/citation/structure
/// overhead. Evidence size deliberately does not inflate the output requirement:
/// evidence affects the input side, while the page contract sets the output
/// target.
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
/// Preferred output budget for one page: the contract minimum plus a 25%
/// safety margin, clamped to the product ceiling (ADR-022).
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
/// Minimum share of the full body-length contract that a compact request may
/// still require (50%, ADR-027).
///
/// A compact budget below the full contract target lowers the effective
/// completeness floor, but never by more than half: a budget too small to
/// support that floor cannot satisfy the contract and must not make the
/// contract vacuous.
pub const PAGE_COMPACT_MIN_RATIO_PERCENT : Int32 = 50

///|
/// Effective body-length floor for a compact request (ADR-027).
///
/// The full contract minimum is derived from the page character target. When
/// the granted output budget is below the full contract token requirement, the
/// prompt and the validator use this reduced floor instead: the body tokens
/// the budget can hold after the fixed PageJson structure overhead, clamped to
/// `[full * 50%, full]`. A non-positive budget returns the full minimum.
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
/// Resolved output-budget plan for one page request (ADR-022).
///
/// * `required_tokens`: minimum room for the full page contract;
/// * `preferred_tokens`: required + safety margin;
/// * `request_tokens`: value sent as `max_output_tokens`;
/// * `compact`: the request cannot fit the full contract target (unknown
///   fallback, declared provider cap, or an explicit lower override), so the
///   prompt asks for a concise but trust-preserving page and completeness
///   findings are advisory;
/// * `capability_unknown`: the provider did not declare an output limit.
#derive(Eq, Debug)
pub struct PageOutputTokenPlan {
  required_tokens : Int32
  preferred_tokens : Int32
  request_tokens : Int32
  compact : Bool
  capability_unknown : Bool
}

///|
/// The contract minimum in tokens.
pub fn PageOutputTokenPlan::required_tokens(
  self : PageOutputTokenPlan,
) -> Int32 {
  self.required_tokens
}

///|
/// The preferred budget (contract minimum + margin).
pub fn PageOutputTokenPlan::preferred_tokens(
  self : PageOutputTokenPlan,
) -> Int32 {
  self.preferred_tokens
}

///|
/// The `max_output_tokens` value to send on the request.
pub fn PageOutputTokenPlan::request_tokens(self : PageOutputTokenPlan) -> Int32 {
  self.request_tokens
}

///|
/// Whether the attempt must use the compact completeness instruction.
pub fn PageOutputTokenPlan::compact(self : PageOutputTokenPlan) -> Bool {
  self.compact
}

///|
/// Whether the provider output capability is unknown (`provider_max <= 0`).
pub fn PageOutputTokenPlan::capability_unknown(
  self : PageOutputTokenPlan,
) -> Bool {
  self.capability_unknown
}

///|
/// Plan one page's output budget from its contract, language, optional explicit
/// override and declared provider capability (ADR-022).
///
/// Precedence:
/// 1. an explicit positive `requested` override is trusted input, clamped to
///    `[256, 16384]`, and never silently raised; it is marked compact when it
///    is below the contract minimum;
/// 2. `provider_max <= 0` means unknown: request `min(preferred, 8192)` and let
///    the caller's bounded recovery handle truncation;
/// 3. a declared `provider_max > 0` uses `preferred` when it fits, otherwise
///    the declared cap, marking compact when the cap is below the contract
///    minimum.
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
/// Resolve the effective output budget for one request.
///
/// `requested` follows `GenerateOptions.max_output_tokens`: `0` (or a negative
/// value) means "derive from the page"; a positive value is honoured but
/// clamped into `[PAGE_OUTPUT_TOKENS_OVERRIDE_MIN, PAGE_OUTPUT_TOKENS_MAX]`.
///
/// `provider_max` is the injected `ModelCapabilities.max_output_tokens`. When
/// positive it is a hard upper bound for **derived** budgets (the provider will
/// reject a larger request with HTTP 400), so the derived budget is
/// `min(derived, provider_max)` even if that lands below our own floor. `0`
/// means "provider did not declare a limit" and is ignored.
///
/// An explicit positive `requested` is trusted CLI input (the operator asserts
/// the deployed model accepts that many output tokens), so it is only clamped
/// to the product ceiling and is NOT reduced by a merely declared capability:
/// the trusted assembly declares a conservative placeholder (2048) for any
/// OpenAI-compatible endpoint, and silently downgrading an explicit 8192 to
/// that placeholder would turn every page into `truncated-output`.
///
/// This changes only the request parameter; the budget-ledger reserve/settle
/// semantics are untouched.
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
