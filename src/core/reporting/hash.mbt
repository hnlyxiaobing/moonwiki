// Internal deterministic hash used for `report_hash`.
//
// The hash is FNV-1a with a 32-bit accumulator, computed over the UTF-8 bytes
// of a canonical (fixed-field-order) string. Arithmetic stays within `Int64`
// and reduces modulo 2^32 explicitly, so the result does not depend on backend
// overflow behaviour. It is an identity checksum, not a cryptographic digest;
// `unverified` for collision resistance against adversarial input.

///|
const FNV_OFFSET_BASIS : Int64 = 2166136261

///|
const FNV_PRIME : Int64 = 16777619

///|
const MOD_32 : Int64 = 4294967296

///|
/// Fold one UTF-8 byte into the FNV-1a accumulator.
fn fnv_byte(state : Int64, byte : Int32) -> Int64 {
  (state ^ byte.to_int64()) * FNV_PRIME % MOD_32
}

///|
/// Pad a hexadecimal string with leading zeros to eight characters.
fn pad_hex8(text : String) -> String {
  let mut out = text
  while out.length() < 8 {
    out = "0" + out
  }
  out
}

///|
/// Deterministic, non-cryptographic identity hash of `text`.
///
/// The returned value is `fnv1a32:` followed by eight lowercase hexadecimal
/// digits. Same input always yields the same string on every backend.
fn stable_hash(text : String) -> String {
  let mut state : Int64 = FNV_OFFSET_BASIS
  for byte in @encoding/utf8.encode(text) {
    state = fnv_byte(state, byte.to_int())
  }
  "fnv1a32:" + pad_hex8(state.to_string(radix=16))
}
