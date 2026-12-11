// platform/local: deterministic content digest for crash-recovery verification.
//
// The publish transaction (see `publish_txn.mbt`) records the digest of every
// staged target in its journal and re-computes it while recovering, so a torn
// or externally modified file is detected instead of being silently accepted.
//
// The digest is FNV-1a 64-bit over the file's raw bytes, rendered as 16
// lowercase hex digits. It is deterministic and dependency-free (no clock, no
// randomness, no crypto library). It is an integrity/consistency checksum, not
// a security primitive: recovery verifies content the local process itself
// wrote, and a mismatch only ever triggers a rollback or a full-rebuild request.

///|
/// The FNV-1a 64-bit offset basis.
let fnv_offset_basis : UInt64 = 0xCBF29CE484222325UL

///|
/// The FNV-1a 64-bit prime.
let fnv_prime : UInt64 = 0x00000100000001B3UL

///|
/// Render a 64-bit value as exactly 16 lowercase hex digits (zero padded).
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
/// Deterministic 16-hex-digit digest of a byte buffer.
///
/// Same bytes always yield the same digest on every platform and in every
/// process; different bytes are detected with the usual 64-bit collision
/// probability. Never panics and never reads anything but `bytes`.
pub fn content_digest_bytes(bytes : Bytes) -> String {
  let mut hash = fnv_offset_basis
  for b in bytes {
    hash = (hash ^ b.to_uint64()) * fnv_prime
  }
  digest_hex(hash)
}

///|
/// Deterministic 16-hex-digit digest of the UTF-8 bytes of `text`.
///
/// This is the digest used for generated text artifacts; it hashes the exact
/// UTF-8 encoding that [`atomic_write_text`] would persist.
pub fn content_digest(text : String) -> String {
  content_digest_bytes(@utf8.encode(text))
}
