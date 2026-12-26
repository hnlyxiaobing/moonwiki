///|
#derive(Eq, Debug)
pub(all) struct GenerationSummary {
  generator : String
  slot_schema_version : Int32?
  deterministic_fact_ratio_bps : Int32?
  generated : Int32
  slot_fallback : Int32
  failed : Int32
  pending : Int32
}

///|
pub fn GenerationSummary::make(
  generator : String,
  slot_schema_version : Int32?,
  deterministic_fact_ratio_bps : Int32?,
  generated : Int32,
  slot_fallback : Int32,
  failed : Int32,
  pending : Int32,
) -> Result[GenerationSummary, ReportingError] {
  if generator != "llm" && generator != "hybrid" && generator != "deterministic" {
    return Err(InvalidText("generation.generator"))
  }
  if generated < 0 || slot_fallback < 0 || failed < 0 || pending < 0 {
    return Err(NegativeValue("generation.pages"))
  }
  match slot_schema_version {
    Some(value) =>
      if value <= 0 {
        return Err(InvalidText("generation.slot_schema_version"))
      }
    None => ()
  }
  match deterministic_fact_ratio_bps {
    Some(value) =>
      if value < 0 || value > 10_000 {
        return Err(InvalidText("generation.deterministic_fact_ratio_bps"))
      }
    None => ()
  }
  Ok(GenerationSummary::{
    generator,
    slot_schema_version,
    deterministic_fact_ratio_bps,
    generated,
    slot_fallback,
    failed,
    pending,
  })
}

///|
pub fn generation_summary_json(summary : GenerationSummary) -> String {
  let mut out = "{\"generator\":" + json_string(summary.generator)
  match summary.slot_schema_version {
    Some(value) => out = out + ",\"slot_schema_version\":" + value.to_string()
    None => out = out + ",\"slot_schema_version\":null"
  }
  match summary.deterministic_fact_ratio_bps {
    Some(value) =>
      out = out + ",\"deterministic_fact_ratio_bps\":" + value.to_string()
    None => out = out + ",\"deterministic_fact_ratio_bps\":null"
  }
  out = out +
    ",\"pages\":{\"generated\":" +
    summary.generated.to_string() +
    ",\"slot_fallback\":" +
    summary.slot_fallback.to_string() +
    ",\"failed\":" +
    summary.failed.to_string() +
    ",\"pending\":" +
    summary.pending.to_string() +
    "}}"
  out
}
