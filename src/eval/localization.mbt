// L3 reference-localization evaluation (architecture §8.2 "引用定位有效率").
//
// This metric is about *validity of the reference itself*: every cited evidence
// id must resolve to a whitelisted evidence entry whose path exists in the
// frozen snapshot, whose snapshot id matches, and whose line range is inside
// the file. It says nothing about whether the evidence supports the claim —
// that is the separate assertion-support report.
//
// The failure modes are deliberately split so a broken reference (e.g. a line
// range past EOF) can never be hidden by a high support rate and vice versa.
// No judge/provider is involved here: this is a deterministic check of fixture
// data, useful as an offline calibration of the localization rule.

///|
/// Deterministic reference findings for one cited evidence id.
pub(all) enum LocalizationVerdict {
  Valid
  EmptyEvidenceId
  UnknownEvidenceId
  PathNotInSnapshot
  SnapshotMismatch
  LineOutOfRange
}

///|
pub fn LocalizationVerdict::is_valid(self : LocalizationVerdict) -> Bool {
  match self {
    Valid => true
    _ => false
  }
}

///|
pub fn LocalizationVerdict::to_string(self : LocalizationVerdict) -> String {
  match self {
    Valid => "valid"
    EmptyEvidenceId => "empty_evidence_id"
    UnknownEvidenceId => "unknown_evidence_id"
    PathNotInSnapshot => "path_not_in_snapshot"
    SnapshotMismatch => "snapshot_mismatch"
    LineOutOfRange => "line_out_of_range"
  }
}

///|
/// One cited reference and its deterministic validity verdict.
pub(all) struct LocalizationReferenceReport {
  assertion_id : String
  evidence_id : String
  path : String?
  verdict : LocalizationVerdict
}

///|
/// Machine-parseable reference-localization report (one JSON object,
/// NDJSON-friendly). Deliberately contains no assertion-support fields: the two
/// metrics are reported separately and are never combined.
pub(all) struct LocalizationReport {
  fixture : String
  page_id : String
  snapshot_id : String
  reference_count : Int32
  valid_count : Int32
  invalid_count : Int32
  localization_rate : Double?
  references : Array[LocalizationReferenceReport]
  passed : Bool
  status : String
  notes : Array[String]
  failures : Array[String]
}

///|
fn snapshot_line_count(files : Array[SnapshotFile], path : String) -> Int32? {
  for file in files {
    if file.path == path {
      return Some(file.line_count)
    }
  }
  None
}

///|
fn count_evidence_ids(
  evidence : Array[EvidenceSpan],
  evidence_id : String,
) -> Int32 {
  let mut count = 0
  for span in evidence {
    if span.evidence_id == evidence_id {
      count = count + 1
    }
  }
  count
}

///|
/// Resolve one cited id against the page's evidence whitelist and snapshot.
fn localization_verdict(
  page : SupportPage,
  evidence_id : String,
) -> LocalizationVerdict {
  if evidence_id.length() == 0 {
    return EmptyEvidenceId
  }
  let span = match find_evidence(page.evidence, evidence_id) {
    Some(value) => value
    None => return UnknownEvidenceId
  }
  if span.snapshot_id != page.snapshot_id {
    return SnapshotMismatch
  }
  let line_count = match snapshot_line_count(page.snapshot_files, span.path) {
    Some(value) => value
    None => return PathNotInSnapshot
  }
  if span.start_line < 1 ||
    span.end_line < span.start_line ||
    span.end_line > line_count {
    return LineOutOfRange
  }
  Valid
}

///|
/// Build the reference-localization report from fixed page fixture data.
pub fn assess_localization_page(
  fixture_name : String,
  page : SupportPage,
) -> LocalizationReport {
  let failures : Array[String] = []
  // A duplicated evidence id makes the whitelist ambiguous: report it instead
  // of silently resolving to the first entry.
  for span in page.evidence {
    if count_evidence_ids(page.evidence, span.evidence_id) > 1 {
      let message = "duplicate evidence id in whitelist: " + span.evidence_id
      if !failures.contains(message) {
        failures.push(message)
      }
    }
  }
  let references : Array[LocalizationReferenceReport] = []
  let mut valid = 0
  let mut invalid = 0
  for assertion in page.assertions {
    for evidence_id in assertion.evidence_ids {
      let verdict = localization_verdict(page, evidence_id)
      if verdict.is_valid() {
        valid = valid + 1
      } else {
        invalid = invalid + 1
        failures.push(
          "reference " +
          evidence_id +
          " in assertion " +
          assertion.id +
          ": " +
          verdict.to_string(),
        )
      }
      let path = match find_evidence(page.evidence, evidence_id) {
        Some(span) => Some(span.path)
        None => None
      }
      references.push(LocalizationReferenceReport::{
        assertion_id: assertion.id,
        evidence_id,
        path,
        verdict,
      })
    }
  }
  let reference_count = references.length()
  let rate = if reference_count == 0 {
    None
  } else {
    Some(valid.to_double() / reference_count.to_double())
  }
  LocalizationReport::{
    fixture: fixture_name,
    page_id: page.page_id,
    snapshot_id: page.snapshot_id,
    reference_count,
    valid_count: valid,
    invalid_count: invalid,
    localization_rate: rate,
    references,
    passed: invalid == 0 && failures.length() == 0,
    status: "offline_fixture",
    notes: [
      "deterministic fixture check of path/line/snapshot/evidence-id validity; it is not a product measurement",
      "reported independently from assertion support; the two rates are never combined",
    ],
    failures,
  }
}

///|
fn localization_reference_json(
  reference : LocalizationReferenceReport,
) -> String {
  "{\"assertion_id\":" +
  json_str(reference.assertion_id) +
  ",\"evidence_id\":" +
  json_str(reference.evidence_id) +
  ",\"path\":" +
  json_opt_str(reference.path) +
  ",\"verdict\":" +
  json_str(reference.verdict.to_string()) +
  "}"
}

///|
/// Serialize the reference-localization report as a single-line JSON object.
pub fn LocalizationReport::to_json(self : LocalizationReport) -> String {
  let mut references = ""
  let mut first = true
  for reference in self.references {
    if !first {
      references = references + ","
    }
    first = false
    references = references + localization_reference_json(reference)
  }
  "{\"kind\":\"reference_localization\",\"fixture\":" +
  json_str(self.fixture) +
  ",\"page_id\":" +
  json_str(self.page_id) +
  ",\"snapshot_id\":" +
  json_str(self.snapshot_id) +
  ",\"reference_count\":" +
  self.reference_count.to_string() +
  ",\"valid_count\":" +
  self.valid_count.to_string() +
  ",\"invalid_count\":" +
  self.invalid_count.to_string() +
  ",\"localization_rate\":" +
  json_opt_num(self.localization_rate) +
  ",\"references\":[" +
  references +
  "],\"passed\":" +
  bool_str(self.passed) +
  ",\"status\":" +
  json_str(self.status) +
  ",\"notes\":" +
  json_str_list(self.notes) +
  ",\"failures\":" +
  json_str_list(self.failures) +
  "}"
}
