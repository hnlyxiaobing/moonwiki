///|
pub let deterministic_cache_schema_version : Int32 = 1

///|
pub let deterministic_cache_corrupt_warning : String = "deterministic cache: corrupt or incompatible entry ignored (miss)"

///|
pub let deterministic_cache_unavailable_warning : String = "deterministic cache: cache unavailable; continuing without cache (miss)"

///|
pub let deterministic_cache_conflict_warning : String = "deterministic cache: existing entry kept (put-if-absent conflict)"

///|
pub let deterministic_cache_failed_warning : String = "deterministic cache: could not store compiled base; continuing without cache"

///|
fn deterministic_cache_record_body(key : String, payload : String) -> String {
  "{\"schema_version\":" +
  deterministic_cache_schema_version.to_string() +
  ",\"key\":" +
  state_json_string(key) +
  ",\"payload\":" +
  state_json_string(payload) +
  "}"
}

///|
fn deterministic_cache_record_for_payload(
  key : String,
  payload : String,
) -> String {
  let body = deterministic_cache_record_body(key, payload)
  let digest = @local.content_digest(body)
  body[:body.length() - 1].to_owned() +
  ",\"checksum\":" +
  state_json_string(digest) +
  "}"
}

///|
priv enum DeterministicCacheDecode {
  Hit(String)
  Invalid(String)
}

///|
fn dc_exact_object(
  value : StateJsonValue,
  expected_count : Int32,
  label : String,
) -> Result[Array[(String, StateJsonValue)], String] {
  match value {
    JsonObject(fields) =>
      if fields.length() == expected_count {
        Ok(fields)
      } else {
        Err(label + " has unexpected fields")
      }
    _ => Err(label + " must be an object")
  }
}

///|
fn dc_string_field(
  fields : Array[(String, StateJsonValue)],
  name : String,
) -> Result[String, String] {
  match state_field(fields, name) {
    Some(JsonText(text)) => Ok(text)
    Some(_) => Err(name + " must be a string")
    None => Err(name + " is missing")
  }
}

///|
fn deterministic_cache_decode_record(
  expected_key : String,
  text : String,
) -> DeterministicCacheDecode {
  let parsed = match state_parse_json(text) {
    Ok(value) => value
    Err(_) => return Invalid("invalid JSON")
  }
  let fields = match dc_exact_object(parsed, 4, "deterministic cache record") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let version = match dc_string_field(fields, "schema_version") {
    Ok(_) => return Invalid("schema_version must be a number")
    Err(_) =>
      match state_field(fields, "schema_version") {
        Some(JsonNumber(token)) =>
          match state_parse_int(token) {
            Some(value) => value
            None => return Invalid("schema_version is invalid")
          }
        _ => return Invalid("schema_version is missing")
      }
  }
  if version != deterministic_cache_schema_version {
    return Invalid("unsupported cache record schema version")
  }
  let key = match dc_string_field(fields, "key") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  if key != expected_key {
    return Invalid("cache identity mismatch")
  }
  let payload = match dc_string_field(fields, "payload") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  if payload.length() == 0 {
    return Invalid("payload is empty")
  }
  let checksum = match dc_string_field(fields, "checksum") {
    Ok(value) => value
    Err(reason) => return Invalid(reason)
  }
  let body = deterministic_cache_record_body(expected_key, payload)
  if @local.content_digest(body) != checksum {
    return Invalid("checksum mismatch")
  }
  Hit(payload)
}

///|
fn deterministic_cache_hooks_for(
  root : String,
) -> @usecases.DeterministicCacheHooks {
  @usecases.DeterministicCacheHooks::make(
    fn(key) {
      let locator = @local.content_digest(key)
      match @local.model_cache_read(root, locator) {
        Hit(text) =>
          match deterministic_cache_decode_record(key, text) {
            Hit(payload) => @usecases.DeterministicCacheLookup::Hit(payload)
            Invalid(reason) => {
              let _ = reason
              @usecases.DeterministicCacheLookup::WarningMiss(
                deterministic_cache_corrupt_warning,
              )
            }
          }
        Miss => @usecases.DeterministicCacheLookup::Miss
        Corrupt(_) =>
          @usecases.DeterministicCacheLookup::WarningMiss(
            deterministic_cache_corrupt_warning,
          )
        Unavailable(_) =>
          @usecases.DeterministicCacheLookup::WarningMiss(
            deterministic_cache_unavailable_warning,
          )
      }
    },
    fn(key, payload) {
      let locator = @local.content_digest(key)
      let record = deterministic_cache_record_for_payload(key, payload)
      match @local.model_cache_write_if_absent(root, locator, record) {
        Stored => @usecases.DeterministicCacheStore::Stored
        AlreadyExists =>
          @usecases.DeterministicCacheStore::Conflict(
            deterministic_cache_conflict_warning,
          )
        Failed(_) =>
          @usecases.DeterministicCacheStore::Failed(
            deterministic_cache_failed_warning,
          )
      }
    },
  )
}

///|
pub fn[G, M, E] Session::with_deterministic_cache(
  self : Session[G, M, E],
  cache_root : String?,
) -> Result[Session[G, M, E], SessionError] {
  let root = match cache_root {
    Some(path) => path
    None =>
      match @local.default_deterministic_cache_root() {
        Ok(path) => path
        Err(e) =>
          return Err(
            InvalidInput("deterministic cache root unavailable: " + e.message()),
          )
      }
  }
  match @local.model_cache_prepare_root(root) {
    Ok(_) => ()
    Err(e) =>
      return Err(
        InvalidInput("deterministic cache unavailable: " + e.message()),
      )
  }
  self.deterministic_cache[0] = Some(deterministic_cache_hooks_for(root))
  Ok(self)
}
