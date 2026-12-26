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
fn stable_hash(text : String) -> String {
  let mut state : Int64 = FNV_OFFSET_BASIS
  for byte in @encoding/utf8.encode(text) {
    state = fnv_byte(state, byte.to_int())
  }
  "fnv1a32:" + pad_hex8(state.to_string(radix=16))
}
