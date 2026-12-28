///|
pub fn index_manifest_complete(text : String) -> Result[Bool, String] {
  let value = @json.parse(text) catch {
    _ => return Err("index manifest is not valid JSON")
  }
  match value {
    Json::Object(map) =>
      match map.get("complete") {
        Some(Json::True) => Ok(true)
        Some(Json::False) => Ok(false)
        Some(_) => Err("index manifest 'complete' is not a boolean")
        None => Err("index manifest has no 'complete' field")
      }
    _ => Err("index manifest root is not an object")
  }
}
