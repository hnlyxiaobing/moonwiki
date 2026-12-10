// Evidence and citation validation (architecture §5.3, product spec §8.2).
//
// Every check is a pure function of the page IR, the caller's snapshot and the
// caller's evidence pool. The validator never reads a file, a clock or the
// network, and never fabricates a citation to satisfy the source-count rule.

///|
/// The minimum number of distinct source files a page must cite (product spec
/// §8.2). When the snapshot itself has fewer eligible files the rule is waived
/// with an explicit `SourceExemption` record instead of an error.
let min_distinct_sources : Int32 = 5

///|
/// Return the evidence whose id equals `evidence_id`, or `None`.
///
/// If the pool contains duplicate ids the first match wins, so the result is
/// deterministic for a given pool order.
fn find_evidence(
  pool : Array[@model.Evidence],
  evidence_id : String,
) -> @model.Evidence? {
  for evidence in pool {
    if evidence.evidence_id() == evidence_id {
      return Some(evidence)
    }
  }
  None
}

///|
/// True when `paths` already contains `path`.
fn contains_path(paths : Array[String], path : String) -> Bool {
  for existing in paths {
    if existing == path {
      return true
    }
  }
  false
}

///|
/// Count eligible file entries in the snapshot.
fn eligible_entry_count(snapshot : @model.Snapshot) -> Int32 {
  let mut count = 0
  for entry in snapshot.entries() {
    if entry.eligible() {
      count = count + 1
    }
  }
  count
}

///|
/// Validate page citations against the caller's snapshot and evidence pool.
///
/// Rules (architecture §5.3, product spec §8.2):
/// - a `fact` claim must carry at least one `evidence_id`, otherwise
///   `FactWithoutEvidence` (blocking);
/// - an `inference` is allowed to carry no evidence; when it does carry ids
///   they are validated exactly like a fact's (an explicit label can never
///   make fabricated evidence acceptable);
/// - every id must exist in `evidence_pool` (`UnknownEvidenceId`) and pass
///   `@model.Snapshot::check_evidence` (`EvidenceRejected`);
/// - the page must cite at least `min_distinct_sources` (5) distinct source
///   files. If the snapshot has fewer eligible files the requirement is waived
///   and recorded as a `SourcesWaived` warning plus an explicit
///   `SourceExemption`; it is never satisfied by fabricated citations.
///
/// Issues are appended in page order (blocks, then evidence ids), so validating
/// the same inputs twice yields an `Eq` report.
pub fn validate_references(
  page : PageIr,
  snapshot : @model.Snapshot,
  evidence_pool : Array[@model.Evidence],
) -> ValidationReport {
  let errors : Array[ValidationIssue] = []
  let warnings : Array[ValidationIssue] = []
  let distinct_paths : Array[String] = []
  let blocks = page.blocks()
  let mut block_index = 0
  while block_index < blocks.length() {
    match blocks[block_index] {
      Claim(claim) => {
        let ids = claim.evidence_ids()
        let block_location = "blocks[" + block_index.to_string() + "]"
        if claim.kind() == Fact && ids.length() == 0 {
          errors.push(
            ValidationIssue::make(
              FactWithoutEvidence,
              block_location,
              "fact claim must carry at least one evidence id",
            ),
          )
        }
        let mut id_index = 0
        while id_index < ids.length() {
          let evidence_id = ids[id_index]
          let location = block_location +
            ".evidence_ids[" +
            id_index.to_string() +
            "]"
          match find_evidence(evidence_pool, evidence_id) {
            None =>
              errors.push(
                ValidationIssue::make(
                  UnknownEvidenceId,
                  location,
                  "evidence id is not in the supplied evidence pool: " +
                  evidence_id,
                ),
              )
            Some(evidence) =>
              match snapshot.check_evidence(evidence) {
                Ok(_) => {
                  let path = evidence.path().to_string()
                  if !contains_path(distinct_paths, path) {
                    distinct_paths.push(path)
                  }
                }
                Err(e) =>
                  errors.push(
                    ValidationIssue::make(
                      EvidenceRejected,
                      location,
                      e.message(),
                    ),
                  )
              }
          }
          id_index = id_index + 1
        }
      }
      _ => ()
    }
    block_index = block_index + 1
  }
  let cited = distinct_paths.length()
  let mut exemption : SourceExemption? = None
  if cited < min_distinct_sources {
    let available = eligible_entry_count(snapshot)
    if available < min_distinct_sources {
      exemption = Some(
        SourceExemption::make(cited, min_distinct_sources, available),
      )
      warnings.push(
        ValidationIssue::make(
          SourcesWaived,
          "page",
          "distinct source requirement waived: cited " +
          cited.to_string() +
          " of " +
          min_distinct_sources.to_string() +
          ", snapshot has only " +
          available.to_string() +
          " eligible files",
        ),
      )
    } else {
      errors.push(
        ValidationIssue::make(
          InsufficientSources,
          "page",
          "cited " +
          cited.to_string() +
          " distinct source files, required " +
          min_distinct_sources.to_string() +
          " (snapshot has " +
          available.to_string() +
          " eligible files)",
        ),
      )
    }
  }
  ValidationReport::{ errors, warnings, source_exemption: exemption, }
}
