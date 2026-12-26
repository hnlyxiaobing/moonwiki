///|
const FNV_OFFSET_BASIS : Int64 = 2166136261

///|
const FNV_PRIME : Int64 = 16777619

///|
const MOD_32 : Int64 = 4294967296

///|
fn fnv_byte(state : Int64, byte : Int32) -> Int64 {
  (state ^ byte.to_int64()) * FNV_PRIME % MOD_32
}

///|
fn pad_hex8(text : String) -> String {
  let mut out = text
  while out.length() < 8 {
    out = "0" + out
  }
  out
}

///|
fn fnv1a32(text : String) -> String {
  let mut state : Int64 = FNV_OFFSET_BASIS
  for byte in @encoding/utf8.encode(text) {
    state = fnv_byte(state, byte.to_int())
  }
  pad_hex8(state.to_string(radix=16))
}

///|
pub fn stable_hash(text : String) -> String {
  "fnv1a32:" + fnv1a32(text)
}

///|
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
pub fn build_evidence_payload(ids : Array[String]) -> String {
  build_key_payload(ids)
}
