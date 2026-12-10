// Deterministic content hash for eval output comparison.
//
// FNV-1a (32-bit) over the string's char codepoints, rendered as 8 lowercase
// hex digits. Pure: no clock, no randomness, no shared state. Same input
// always yields the same digest, which is all the determinism assertion needs
// (it compares two runs of the same fixture). Arithmetic is done in Int64 and
// masked to the non-negative 32-bit range, so there is no overflow risk and no
// reliance on the platform Int width.

///|
let hex_digits : Array[String] = [
  "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f",
]

///|
fn nibble(n : Int32) -> String {
  hex_digits[n]
}

///|
fn fnv1a_32(s : String) -> Int64 {
  let mut h = 2166136261L
  for c in s {
    h = (h ^ c.to_int().to_int64()) * 16777619L
    h = h & 0xFFFFFFFFL
  }
  h
}

///|
fn int64_to_hex8(v : Int64) -> String {
  let mut out = ""
  let mut x = v
  let mut i = 0
  while i < 8 {
    out = nibble((x & 0xFL).to_int()) + out
    x = x >> 4
    i = i + 1
  }
  out
}

///|
/// A stable, deterministic digest of `s` (8 lowercase hex digits).
pub fn hash_string(s : String) -> String {
  int64_to_hex8(fnv1a_32(s))
}
