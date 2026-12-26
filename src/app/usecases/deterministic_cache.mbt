///|
const DET_CACHE_WARNING_CORRUPT : String = "deterministic cache: corrupt or incompatible entry ignored (miss)"

///|
const DET_CACHE_WARNING_CONFLICT : String = "deterministic cache: existing entry kept (put-if-absent conflict)"

///|
const DET_CACHE_WARNING_FAILED : String = "deterministic cache: could not store compiled base; continuing without cache"

///|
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
