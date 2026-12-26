///|
pub fn redact_secret(secret : String) -> String {
  @session.mask_secret(secret)
}
