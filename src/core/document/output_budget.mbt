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
/// Resolve the effective output budget for one request.
///
/// `override` follows `GenerateOptions.max_output_tokens`: `0` (or a negative
/// value) means "derive from the page"; a positive value is honoured but
/// clamped into `[PAGE_OUTPUT_TOKENS_OVERRIDE_MIN, PAGE_OUTPUT_TOKENS_MAX]`.
pub fn resolve_page_output_token_budget(
  doc_kind : DocKind,
  evidence_chars : Int32,
  requested : Int32,
) -> Int32 {
  if requested <= 0 {
    page_output_token_budget(doc_kind, evidence_chars)
  } else {
    clamp_output_tokens(
      requested,
      PAGE_OUTPUT_TOKENS_OVERRIDE_MIN,
      PAGE_OUTPUT_TOKENS_MAX,
    )
  }
}
