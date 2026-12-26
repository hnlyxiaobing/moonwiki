///|
struct AzureConfig {
  network : @local.NetworkConfig
  api_key : String?
  deployment : String?
  api_version : String
  default_model : String?
  capabilities : @spi.ModelCapabilities
}

///|
pub fn AzureConfig::make(
  network : @local.NetworkConfig,
  api_key : String?,
  deployment : String?,
  api_version : String,
  default_model : String?,
  capabilities : @spi.ModelCapabilities,
) -> AzureConfig {
  { network, api_key, deployment, api_version, default_model, capabilities, }
}

///|
fn validate_config(config : AzureConfig) -> Result[Unit, @spi.SpiError] {
  match config.api_key {
    Some(key) =>
      if !is_safe_secret(key) {
        return Err(
          @spi.InvalidArgument(
            "Azure OpenAI requires a printable, non-empty in-memory api_key",
          ),
        )
      }
    None =>
      return Err(
        @spi.InvalidArgument("Azure OpenAI requires an in-memory api_key"),
      )
  }
  if !is_safe_segment(config.api_version) {
    return Err(
      @spi.InvalidArgument(
        "api_version must be a non-empty URL-safe token (letters, digits, '.', '-', '_')",
      ),
    )
  }
  match config.deployment {
    Some(deployment) =>
      if !is_safe_segment(deployment) {
        return Err(
          @spi.InvalidArgument(
            "configured deployment must be a non-empty URL-safe token (letters, digits, '.', '-', '_')",
          ),
        )
      }
    None => ()
  }
  match config.default_model {
    Some(model) =>
      if !is_safe_segment(model) {
        return Err(
          @spi.InvalidArgument(
            "configured default_model must be a non-empty URL-safe token (letters, digits, '.', '-', '_')",
          ),
        )
      }
    None => ()
  }
  Ok(())
}

///|
fn is_safe_segment(segment : String) -> Bool {
  if segment.length() == 0 || segment.length() > 128 {
    return false
  }
  if segment == "." || segment == ".." {
    return false
  }
  for c in segment {
    let code = c.to_int()
    let is_alpha = (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
    let is_digit = code >= 48 && code <= 57
    if is_alpha || is_digit {
      continue
    }
    if c == '-' || c == '_' || c == '.' {
      continue
    }
    return false
  }
  true
}

///|
fn is_safe_secret(secret : String) -> Bool {
  if secret.length() == 0 || secret.length() > 4096 {
    return false
  }
  for c in secret {
    let code = c.to_int()
    if code <= 0x20 || code == 0x7f {
      return false
    }
  }
  true
}
