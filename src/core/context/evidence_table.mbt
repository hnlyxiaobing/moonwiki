// Evidence table types for core:context@v1.
//
// An EvidenceTable bundles chunk evidence, page IR summaries and coverage
// observations, each wrapped as an EvidenceItem with a caller-assigned
// evidence_id. The table is the single source of truth from which the
// ContextPack is later assembled.

///|
/// Schema version of the evidence item record.
pub const EVIDENCE_SCHEMA_VERSION : Int32 = 1

///|
/// Category of an evidence item, used for ordering and debugging.
#derive(Eq, Debug)
pub(all) enum EvidenceKind {
  /// A retrieval chunk selected by BM25/RRF.
  Chunk
  /// A page IR block summary.
  PageIr
  /// A coverage observation (analyzed/skipped).
  Coverage
}

///|
/// The canonical lowercase spelling of the kind (`chunk` / `page_ir` /
/// `coverage`), used in debug output and serialization.
pub fn EvidenceKind::to_string(self : EvidenceKind) -> String {
  match self {
    Chunk => "chunk"
    PageIr => "page_ir"
    Coverage => "coverage"
  }
}

///|
/// A single piece of evidence that may be handed to the model.
///
/// Invariants enforced by `EvidenceItem::make`:
/// - `evidence_id` is non-empty;
/// - `text` is non-empty;
/// - `path` is a valid `RepoPath` (optional, may be absent).
///
/// Every item also carries a caller-injected numeric score (`rrf_score`,
/// default `0.0` if the item was not ranked by RRF), which the selector
/// uses for top-K truncation.
#derive(Eq, Debug)
pub struct EvidenceItem {
  schema_version : Int32
  evidence_id : String
  kind : EvidenceKind
  path : @model.RepoPath?
  rrf_score : Double
  text : String
  metadata : Array[String]
}

///|
/// Construct an evidence item, validating its evidence_id and text.
///
/// `evidence_id` and `text` must be non-empty; the `path` is optional.
/// `metadata` entries are copied; the caller's array is not mutated.
pub fn EvidenceItem::make(
  evidence_id : String,
  kind : EvidenceKind,
  path : @model.RepoPath?,
  rrf_score : Double,
  text : String,
  metadata : Array[String],
) -> Result[EvidenceItem, ContextError] {
  if evidence_id.length() == 0 {
    return Err(MissingEvidenceId)
  }
  if text.length() == 0 {
    return Err(MissingEvidenceId)
  }
  Ok(EvidenceItem::{
    schema_version: EVIDENCE_SCHEMA_VERSION,
    evidence_id,
    kind,
    path,
    rrf_score,
    text,
    metadata: metadata.copy(),
  })
}

///|
/// Construct an evidence item from a retrieval chunk, assigning a deterministic
/// evidence_id from the chunk id. `rrf_score` is injected by the caller.
pub fn EvidenceItem::from_chunk(
  chunk : @retrieval.Chunk,
  rrf_score : Double,
  evidence_id : String,
) -> Result[EvidenceItem, ContextError] {
  let path = match @model.RepoPath::parse(chunk.path()) {
    Ok(p) => Some(p)
    Err(_) => None
  }
  let meta : Array[String] = []
  meta.push("kind=chunk")
  meta.push("language=" + chunk.language())
  meta.push(
    "lines=" +
    chunk.start_line().to_string() +
    "-" +
    chunk.end_line().to_string(),
  )
  let sym = chunk.symbol()
  if sym.length() > 0 {
    meta.push("symbol=" + sym)
  }
  EvidenceItem::make(evidence_id, Chunk, path, rrf_score, chunk.text(), meta)
}

///|
/// Construct an evidence item from a page IR block summary.
pub fn EvidenceItem::from_page_ir(
  summary_id : String,
  page_id : String,
  confidence : @document.Confidence,
  text : String,
) -> Result[EvidenceItem, ContextError] {
  let meta : Array[String] = []
  meta.push("kind=page_ir")
  meta.push("page_id=" + page_id)
  meta.push("confidence=" + confidence.to_string())
  EvidenceItem::make(summary_id, PageIr, None, 0.0, text, meta)
}

///|
/// The evidence identifier (non-empty).
pub fn EvidenceItem::evidence_id(self : EvidenceItem) -> String {
  self.evidence_id
}

///|
/// The category of the item.
pub fn EvidenceItem::kind(self : EvidenceItem) -> EvidenceKind {
  self.kind
}

///|
/// The repository-relative path this item refers to, if any.
pub fn EvidenceItem::path(self : EvidenceItem) -> @model.RepoPath? {
  self.path
}

///|
/// The RRF/BM25 score of the item (default `0.0` for non-ranked items).
pub fn EvidenceItem::rrf_score(self : EvidenceItem) -> Double {
  self.rrf_score
}

///|
/// The evidence text handed to the model.
pub fn EvidenceItem::text(self : EvidenceItem) -> String {
  self.text
}

///|
/// The metadata tags (a view).
pub fn EvidenceItem::metadata(self : EvidenceItem) -> ArrayView[String] {
  self.metadata.clamped_view()
}

///|
/// The schema version of this item (always `EVIDENCE_SCHEMA_VERSION` = `1`).
pub fn EvidenceItem::schema_version(self : EvidenceItem) -> Int32 {
  self.schema_version
}

// ---------------------------------------------------------------------------

///|
/// A caller-injected evidence whitelist mapping.
///
/// Each evidence_id maps to its source `RepoPath` and a 1-based start line.
/// The ContextPack will only include items whose ids appear in this map.
pub type EvidenceWhitelist = @hashmap.HashMap[String, (@model.RepoPath, Int32)]

///|
/// An evidence table: the pool of EvidenceItem from which the ContextPack
/// is later assembled. Items are de-duplicated by evidence_id (first
/// occurrence wins) and sorted by evidence_id ascending for stable output.
#derive(Eq, Debug)
pub struct EvidenceTable {
  schema_version : Int32
  page_id : String
  items : Array[EvidenceItem]
}

///|
/// The empty evidence table (no items).
pub fn EvidenceTable::empty(page_id : String) -> EvidenceTable {
  EvidenceTable::{
    schema_version: EVIDENCE_SCHEMA_VERSION,
    page_id,
    items: [],
  }
}

///|
/// Build an evidence table from a caller-supplied item list.
///
/// Items are de-duplicated by evidence_id (the first occurrence wins) and
/// sorted by evidence_id ascending. The caller's array is not mutated.
pub fn EvidenceTable::make(
  page_id : String,
  items : Array[EvidenceItem],
) -> EvidenceTable {
  let seen : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
  let unique : Array[EvidenceItem] = []
  for item in items {
    let id = item.evidence_id
    if !seen.contains(id) {
      seen.set(id, ())
      unique.push(item)
    }
  }
  unique.sort_by(fn(a, b) { a.evidence_id.lexical_compare(b.evidence_id) })
  EvidenceTable::{
    schema_version: EVIDENCE_SCHEMA_VERSION,
    page_id,
    items: unique,
  }
}

///|
/// The schema version (always `EVIDENCE_SCHEMA_VERSION` = `1`).
pub fn EvidenceTable::schema_version(self : EvidenceTable) -> Int32 {
  self.schema_version
}

///|
/// The page identifier this evidence table belongs to.
pub fn EvidenceTable::page_id(self : EvidenceTable) -> String {
  self.page_id
}

///|
/// The number of items after de-duplication.
pub fn EvidenceTable::length(self : EvidenceTable) -> Int32 {
  self.items.length()
}

///|
/// True when the table contains no items.
pub fn EvidenceTable::is_empty(self : EvidenceTable) -> Bool {
  self.items.length() == 0
}

///|
/// The items in stable evidence_id order (a view, not a copy).
pub fn EvidenceTable::items(self : EvidenceTable) -> ArrayView[EvidenceItem] {
  self.items.clamped_view()
}

///|
/// Return only the items whose evidence_id is present in the caller-supplied
/// whitelist. Detected ids not in the whitelist are returned separately so
/// the caller can decide whether that warrants an error.
///
/// The filtered items are sorted by score descending (tie-break by
/// evidence_id ascending) for deterministic downstream use.
pub fn EvidenceTable::filter_by_whitelist(
  self : EvidenceTable,
  whitelist : EvidenceWhitelist,
) -> (Array[EvidenceItem], Array[String]) {
  let accepted : Array[EvidenceItem] = []
  let rejected : Array[String] = []
  for item in self.items {
    if whitelist.contains(item.evidence_id) {
      accepted.push(item)
    } else {
      rejected.push(item.evidence_id)
    }
  }
  accepted.sort_by(fn(a, b) {
    if a.rrf_score > b.rrf_score {
      -1
    } else if a.rrf_score < b.rrf_score {
      1
    } else {
      a.evidence_id.lexical_compare(b.evidence_id)
    }
  })
  rejected.sort_by(fn(a, b) { a.lexical_compare(b) })
  (accepted, rejected)
}
