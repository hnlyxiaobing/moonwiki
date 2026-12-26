///|
let fnv_offset_basis : UInt64 = 0xCBF29CE484222325UL

///|
let fnv_prime : UInt64 = 0x00000100000001B3UL

///|
fn digest_hex(value : UInt64) -> String {
  let raw = value.to_string(radix=16)
  let mut out = ""
  let padding = 16 - raw.length()
  for _ in 0..<padding {
    out = out + "0"
  }
  out + raw
}

///|
pub fn content_digest_bytes(bytes : Bytes) -> String {
  let mut hash = fnv_offset_basis
  for b in bytes {
    hash = (hash ^ b.to_uint64()) * fnv_prime
  }
  digest_hex(hash)
}

///|
pub fn content_digest(text : String) -> String {
  content_digest_bytes(@utf8.encode(text))
}
