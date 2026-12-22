// Deterministic fact/compile cache orchestration (ADR-033 Phase 4).
//
// The cached value is the deterministic compiler's strict PageIr JSON for one
// page, keyed by the complete canonical deterministic input
// (`@facts.deterministic_cache_key`: facts + language + compiler/protocol
// versions). Cache hits are parsed again with the strict PageIr parser and
// still pass the full existing template/render/citation/contract gate, so a
// corrupt or tampered payload can never bypass validation. Cache failures,
// conflicts and corrupt entries are fixed warnings that fall back to compiling
// the base normally; they never fail a run.

///|
/// Fixed warning when a cached entry is corrupt/incompatible; the base is
/// recompiled and the entry is left untouched (put-if-absent).
const DET_CACHE_WARNING_CORRUPT : String = "deterministic cache: corrupt or incompatible entry ignored (miss)"

///|
/// Fixed warning for a put-if-absent store conflict.
const DET_CACHE_WARNING_CONFLICT : String = "deterministic cache: existing entry kept (put-if-absent conflict)"

///|
/// Fixed warning when a store attempt fails.
const DET_CACHE_WARNING_FAILED : String = "deterministic cache: could not store compiled base; continuing without cache"

///|
/// Compile the deterministic page base, reusing an injected deterministic cache
/// when present. `Ok` is the compiled (or cache-hit) base; `Err` keeps the
/// deterministic compiler's fixed reason tag (e.g. unsupported-doc-kind).
fn compile_deterministic_base(
  facts : @facts.PageFacts,
  language : String,
  warnings : Array[String],
  cache : DeterministicCacheHooks?,
) -> Result[@facts.DeterministicPage, String] {
  match cache {
    Some(hooks) => {
      let key = @facts.deterministic_cache_key(facts, language)
      match hooks.load(key) {
        Hit(payload) =>
          match @document.PageIr::parse_json(payload) {
            Ok(ir) => return Ok(@facts.deterministic_page_from_ir(facts, ir))
            Err(_) => warnings.push(DET_CACHE_WARNING_CORRUPT)
          }
        WarningMiss(warning) =>
          warnings.push(
            if warning.length() > 0 {
              warning
            } else {
              DET_CACHE_WARNING_CORRUPT
            },
          )
        Miss => ()
      }
      let compiled = match
        @facts.compile_deterministic_page(
          @facts.DeterministicInput::make(facts, language),
        ) {
        Ok(value) => value
        Err(reason) => return Err(reason)
      }
      match hooks.save(key, compiled.ir_json()) {
        Stored => ()
        Conflict(warning) =>
          warnings.push(
            if warning.length() > 0 {
              warning
            } else {
              DET_CACHE_WARNING_CONFLICT
            },
          )
        Failed(warning) =>
          warnings.push(
            if warning.length() > 0 {
              warning
            } else {
              DET_CACHE_WARNING_FAILED
            },
          )
      }
      Ok(compiled)
    }
    None =>
      @facts.compile_deterministic_page(
        @facts.DeterministicInput::make(facts, language),
      )
  }
}

///|
/// Count the top-level PageIr blocks of one processed page (0 when no strict
/// IR sidecar was kept). Used for the additive report `generation`
/// deterministic-fact ratio: deterministic blocks / total blocks over accepted
/// pages, in basis points.
fn processed_page_block_count(processed : ProcessedPage) -> Int32 {
  match processed.ir_json {
    Some(json) =>
      match @document.PageIr::parse_json(json) {
        Ok(ir) => ir.blocks().length()
        Err(_) => 0
      }
    None => 0
  }
}

///|
/// Deterministic fact ratio in basis points, `None` when no blocks were
/// observed (no accepted page). Integer division floors the ratio.
fn deterministic_fact_ratio_bps(
  deterministic_blocks : Int64,
  total_blocks : Int64,
) -> Int32? {
  if total_blocks <= 0L {
    None
  } else {
    let clamped = if deterministic_blocks < 0L {
      0L
    } else if deterministic_blocks > total_blocks {
      total_blocks
    } else {
      deterministic_blocks
    }
    Some((clamped * 10_000L / total_blocks).to_int())
  }
}
