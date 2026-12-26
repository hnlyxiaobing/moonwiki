///|
pub const EVIDENCE_SCHEMA_VERSION : Int32 = 1

///|
#derive(Eq, Debug)
pub(all) enum EvidenceKind {
  Chunk
  PageIr
  Coverage
}

///|
pub fn EvidenceKind::to_string(self : EvidenceKind) -> String {
  match self {
    Chunk => "chunk"
    PageIr => "page_ir"
    Coverage => "coverage"
  }
}

///|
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
pub fn EvidenceItem::evidence_id(self : EvidenceItem) -> String {
  self.evidence_id
}

///|
pub fn EvidenceItem::kind(self : EvidenceItem) -> EvidenceKind {
  self.kind
}

///|
pub fn EvidenceItem::path(self : EvidenceItem) -> @model.RepoPath? {
  self.path
}

///|
pub fn EvidenceItem::rrf_score(self : EvidenceItem) -> Double {
  self.rrf_score
}

///|
pub fn EvidenceItem::text(self : EvidenceItem) -> String {
  self.text
}

///|
pub fn EvidenceItem::metadata(self : EvidenceItem) -> ArrayView[String] {
  self.metadata.clamped_view()
}

///|
pub fn EvidenceItem::schema_version(self : EvidenceItem) -> Int32 {
  self.schema_version
}

///|
pub type EvidenceWhitelist = @hashmap.HashMap[String, (@model.RepoPath, Int32)]

///|
#derive(Eq, Debug)
pub struct EvidenceTable {
  schema_version : Int32
  page_id : String
  items : Array[EvidenceItem]
}

///|
pub fn EvidenceTable::empty(page_id : String) -> EvidenceTable {
  EvidenceTable::{
    schema_version: EVIDENCE_SCHEMA_VERSION,
    page_id,
    items: [],
  }
}

///|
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
pub fn EvidenceTable::schema_version(self : EvidenceTable) -> Int32 {
  self.schema_version
}

///|
pub fn EvidenceTable::page_id(self : EvidenceTable) -> String {
  self.page_id
}

///|
pub fn EvidenceTable::length(self : EvidenceTable) -> Int32 {
  self.items.length()
}

///|
pub fn EvidenceTable::is_empty(self : EvidenceTable) -> Bool {
  self.items.length() == 0
}

///|
pub fn EvidenceTable::items(self : EvidenceTable) -> ArrayView[EvidenceItem] {
  self.items.clamped_view()
}

///|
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
