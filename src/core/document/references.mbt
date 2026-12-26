///|
let min_distinct_sources : Int32 = 5

///|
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
fn contains_path(paths : Array[String], path : String) -> Bool {
  for existing in paths {
    if existing == path {
      return true
    }
  }
  false
}

///|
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
pub fn validate_references(
  page : PageIr,
  snapshot : @model.Snapshot,
  evidence_pool : Array[@model.Evidence],
) -> ValidationReport {
  validate_references_with_available_sources(
    page,
    snapshot,
    evidence_pool,
    eligible_entry_count(snapshot),
  )
}

///|
pub fn validate_references_with_available_sources(
  page : PageIr,
  snapshot : @model.Snapshot,
  evidence_pool : Array[@model.Evidence],
  available_sources : Int32,
) -> ValidationReport {
  let errors : Array[ValidationIssue] = []
  let warnings : Array[ValidationIssue] = []
  let distinct_paths : Array[String] = []
  let blocks = page.blocks()
  let mut block_index = 0
  while block_index < blocks.length() {
    let block = blocks[block_index]
    let block_location = "blocks[" + block_index.to_string() + "]"
    match block {
      Claim(claim) =>
        if claim.kind() == Fact && claim.evidence_ids().length() == 0 {
          errors.push(
            ValidationIssue::make(
              FactWithoutEvidence,
              block_location,
              "fact claim must carry at least one evidence id",
            ),
          )
        }
      _ => ()
    }
    validate_block_evidence_ids(
      block.evidence_ids(),
      block_location,
      snapshot,
      evidence_pool,
      distinct_paths,
      errors,
    )
    block_index = block_index + 1
  }
  let cited = distinct_paths.length()
  let mut exemption : SourceExemption? = None
  if cited < min_distinct_sources {
    if available_sources < min_distinct_sources {
      exemption = Some(
        SourceExemption::make(cited, min_distinct_sources, available_sources),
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
          " (page scope has " +
          available_sources.to_string() +
          " eligible files)",
        ),
      )
    }
  }
  ValidationReport::{ errors, warnings, source_exemption: exemption, }
}

///|
fn validate_block_evidence_ids(
  ids : Array[String],
  block_location : String,
  snapshot : @model.Snapshot,
  evidence_pool : Array[@model.Evidence],
  distinct_paths : Array[String],
  errors : Array[ValidationIssue],
) -> Unit {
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
            "evidence id is not in the supplied evidence pool: " + evidence_id,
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
              ValidationIssue::make(EvidenceRejected, location, e.message()),
            )
        }
    }
    id_index = id_index + 1
  }
}
