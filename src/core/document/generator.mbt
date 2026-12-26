///|
#derive(Eq, Debug)
pub(all) enum GeneratorMode {
  Llm
  Hybrid
  Deterministic
}

///|
pub fn GeneratorMode::to_string(self : GeneratorMode) -> String {
  match self {
    Llm => "llm"
    Hybrid => "hybrid"
    Deterministic => "deterministic"
  }
}

///|
pub fn parse_generator_mode(spec : String) -> GeneratorMode? {
  let text = spec.trim().to_owned()
  if text == "llm" {
    Some(Llm)
  } else if text == "hybrid" {
    Some(Hybrid)
  } else if text == "deterministic" {
    Some(Deterministic)
  } else {
    None
  }
}
