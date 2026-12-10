// Deterministic FNV-1a 32-bit hash for core:context@v1.
//
// Used by VersionedPrompt to compute a stable identity that covers only the
// version, parameter keys and evidence_id set -- deliberately excluding any
// real path text, timestamps or other caller-varying content so that prompt
// identity is invariant under path changes.
//
// Implementation follows the same pattern as core/reporting: FNV-1a over
// UTF-8 bytes, arithmetic stays within `Int64` and reduces modulo 2^32.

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
/// Compute the FNV-1a 32-bit hash of `text` over its UTF-8 bytes.
fn fnv1a32(text : String) -> String {
  let mut state : Int64 = FNV_OFFSET_BASIS
  for byte in @encoding/utf8.encode(text) {
    state = fnv_byte(state, byte.to_int())
  }
  pad_hex8(state.to_string(radix=16))
}

///|
/// Compute a stable `fnv1a32:`-prefixed hash of the input text.
///
/// The returned string always starts with `fnv1a32:` followed by exactly
/// eight lowercase hexadecimal digits.
pub fn stable_hash(text : String) -> String {
  "fnv1a32:" + fnv1a32(text)
}

///|
/// Build a deterministic payload string from a sorted list of keys, suitable
/// for hashing. The same sorted keys always produce the same payload.
pub fn build_key_payload(keys : Array[String]) -> String {
  let sorted = keys.copy()
  sorted.sort_by(fn(a, b) { a.lexical_compare(b) })
  let mut out = "["
  let mut first = true
  for k in sorted {
    if !first {
      out = out + ","
    }
    first = false
    out = out + k
  }
  out + "]"
}

///|
/// Build a deterministic payload string from a sorted evidence_id list,
/// suitable for hashing. The same sorted ids always produce the same payload.
pub fn build_evidence_payload(ids : Array[String]) -> String {
  build_key_payload(ids)
}
