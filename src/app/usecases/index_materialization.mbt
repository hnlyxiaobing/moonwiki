// Bounded prebuilt index materialization (ADR-033 Phase 0/1 P0).
//
// `generate` and `update` already build the canonical chunks and BM25 index
// for the run. The CLI publish path may pass this materialization to the
// additive session export entry so it can serialize the same four index files
// without re-preparing the snapshot and re-reading/re-chunking every file.
// The payload is bounded (chunk count + total chunk text characters); when the
// bound is exceeded the materialization is `None` and callers fall back to the
// existing step path. The source/policy identity key prevents reusing a
// materialization across a different request.

///|
/// Bounded prebuilt retrieval index materialization for the additive shared
/// export entry. Holds the exact chunks/BM25 built by the run plus the
/// manifest inputs that would otherwise be recomputed from a fresh snapshot.
pub(all) struct IndexMaterialization {
  source_key : String
  snapshot_id : String
  commit : String?
  commit_reason : String?
  files_eligible : Int32
  files_indexed : Int32
  skipped_files : Int32
  skipped_reasons : Array[(String, Int32)]
  chunks : Array[@retrieval.Chunk]
  bm25 : @retrieval.Bm25Index
  total_chunk_chars : Int64
}

///|
/// Maximum total chunk text characters (UTF-16 code units) retained in one
/// materialization. Larger repositories fall back to the step export path.
pub const INDEX_MATERIALIZATION_MAX_CHUNK_CHARS : Int64 = 16_777_216L

///|
/// Maximum number of chunks retained in one materialization.
pub const INDEX_MATERIALIZATION_MAX_CHUNKS : Int32 = 100_000

///|
/// Credential-free identity key binding a materialization to one source and
/// inventory policy request.
pub fn index_materialization_source_key(
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
) -> String {
  let url = match source.url() {
    Some(value) => value
    None => ""
  }
  let local_path_text = match source.local_path() {
    Some(value) => value
    None => ""
  }
  let branch = match source.branch() {
    Some(value) => value
    None => ""
  }
  let tag = match source.tag() {
    Some(value) => value
    None => ""
  }
  let commit = match source.commit() {
    Some(value) => value
    None => ""
  }
  "source\u{1E}url=" +
  url +
  "\u{1E}local=" +
  local_path_text +
  "\u{1E}subdir=" +
  source.subdir() +
  "\u{1E}branch=" +
  branch +
  "\u{1E}tag=" +
  tag +
  "\u{1E}commit=" +
  commit +
  "\u{1E}policy=" +
  policy.policy_hash()
}

///|
/// Build the bounded materialization from the run's already-built chunks and
/// BM25 index. Returns `None` when the deterministic memory bound is exceeded.
pub fn build_index_materialization(
  snapshot : @model.Snapshot,
  source : @spi.Source,
  policy : @spi.InventoryPolicy,
  chunks : Array[@retrieval.Chunk],
  bm25 : @retrieval.Bm25Index,
  skipped : Array[@reporting.CoverageSkip],
) -> IndexMaterialization? {
  if chunks.length() > INDEX_MATERIALIZATION_MAX_CHUNKS {
    return None
  }
  let mut total_chars = 0L
  for chunk in chunks {
    total_chars = total_chars + chunk.text().length().to_int64()
    if total_chars > INDEX_MATERIALIZATION_MAX_CHUNK_CHARS {
      return None
    }
  }
  let mut eligible : Int32 = 0
  for entry in snapshot.entries() {
    if entry.eligible() {
      eligible = eligible + 1
    }
  }
  let skipped_count = skipped.length()
  let files_indexed = if eligible >= skipped_count {
    eligible - skipped_count
  } else {
    0
  }
  Some(IndexMaterialization::{
    source_key: index_materialization_source_key(source, policy),
    snapshot_id: snapshot.snapshot_id(),
    commit: snapshot.commit(),
    commit_reason: snapshot.commit_reason(),
    files_eligible: eligible,
    files_indexed,
    skipped_files: skipped_count,
    skipped_reasons: skipped_reason_counts(skipped),
    chunks: chunks.copy(),
    bm25,
    total_chunk_chars: total_chars,
  })
}
