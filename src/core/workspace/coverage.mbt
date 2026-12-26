// Read-only workspace coverage parsing and aggregation (ADR-067).
//
// Each member's `<out>/coverage.json` is parsed through the frozen v1 scalar
// schema and aggregated by pure functions. Ratios are ALWAYS recomputed from
// the aggregate sums (never averaged member ratios), and the ADR-042 target
// denominator stays `eligible_code` (`graph_analyzed / eligible_code`);
// `eligible_supported_code` is informational only and is NEVER used as the
// target ratio denominator. Missing members are excluded from the sums and
// listed explicitly in `missing_members`.

///|
/// Scalar coverage counts read from one member's coverage.json.
#derive(Eq, Debug)
pub(all) struct MemberCoverage {
  member_id : String
  eligible : Int32
  analyzed : Int32
  skipped : Int32
  uncovered : Int32
  indexed : Int32
  documented : Int32
  graph_analyzed : Int32
  eligible_code : Int32?
  eligible_supported_code : Int32?
}

///|
/// Aggregated workspace coverage over the included members. `eligible_code`
/// and `eligible_supported_code` are present only when every included member
/// provided them; `graph_analyzed_code_ratio_bps` is present only with
/// `eligible_code` and is always `graph_analyzed / eligible_code`.
#derive(Eq, Debug)
pub(all) struct WorkspaceCoverageSummary {
  included_members : Array[String]
  missing_members : Array[String]
  eligible : Int32
  analyzed : Int32
  skipped : Int32
  uncovered : Int32
  indexed : Int32
  documented : Int32
  graph_analyzed : Int32
  analyzed_ratio_bps : Int32
  indexed_ratio_bps : Int32
  documented_ratio_bps : Int32
  graph_analyzed_ratio_bps : Int32
  eligible_code : Int32?
  eligible_supported_code : Int32?
  graph_analyzed_code_ratio_bps : Int32?
  aggregation_note : String
  warnings : Array[String]
}

///|
/// Constant explanation of the aggregation and denominator rules (ADR-067).
pub const WORKSPACE_COVERAGE_AGGREGATION_NOTE : String = "sum of included member counts; ratios recomputed from aggregate sums (not averaged); missing_members excluded from sums and listed; graph_analyzed_code_ratio_bps denominator is eligible_code (ADR-042), never eligible_supported_code"

///|
/// Safe basis-point ratio (ADR-028/ADR-042): truncating integer division, 0
/// when the denominator is 0.
fn ws_ratio_bps(numerator : Int32, denominator : Int32) -> Int32 {
  if denominator <= 0 {
    0
  } else {
    (numerator.to_int64() * 10_000L / denominator.to_int64()).to_int()
  }
}

///|
/// Read a required non-negative integral Int32 field from coverage.json.
fn ws_json_required_int(
  fields : Map[String, @json.Json],
  name : String,
  member_id : String,
) -> Result[Int32, String] {
  match fields.get(name) {
    Some(@json.Json::Number(number, ..)) =>
      if number >= 0.0 && number <= 2_147_483_647.0 {
        let n = number.to_int()
        if n.to_double() == number {
          Ok(n)
        } else {
          Err(
            "member '" +
            member_id +
            "': coverage.json field '" +
            name +
            "' must be a non-negative integer",
          )
        }
      } else {
        Err(
          "member '" +
          member_id +
          "': coverage.json field '" +
          name +
          "' must be a non-negative integer",
        )
      }
    _ =>
      Err(
        "member '" +
        member_id +
        "': coverage.json field '" +
        name +
        "' is missing or not a non-negative integer",
      )
  }
}

///|
/// Read an optional non-negative integral Int32 field from coverage.json.
fn ws_json_optional_int(
  fields : Map[String, @json.Json],
  name : String,
  member_id : String,
) -> Result[Int32?, String] {
  match fields.get(name) {
    None => Ok(None)
    Some(@json.Json::Null) => Ok(None)
    Some(@json.Json::Number(number, ..)) =>
      if number >= 0.0 && number <= 2_147_483_647.0 {
        let n = number.to_int()
        if n.to_double() == number {
          Ok(Some(n))
        } else {
          Err(
            "member '" +
            member_id +
            "': coverage.json field '" +
            name +
            "' must be a non-negative integer",
          )
        }
      } else {
        Err(
          "member '" +
          member_id +
          "': coverage.json field '" +
          name +
          "' must be a non-negative integer",
        )
      }
    Some(_) =>
      Err(
        "member '" +
        member_id +
        "': coverage.json field '" +
        name +
        "' must be a non-negative integer",
      )
  }
}

///|
/// Parse one member's `coverage.json` text into scalar counts. Corrupt JSON,
/// a non-object payload, missing required fields or negative/non-integral
/// counts are rejected with a deterministic message (the caller lists the
/// member as missing and warns, never failing the whole workspace silently).
pub fn parse_member_coverage(
  member_id : String,
  text : String,
) -> Result[MemberCoverage, String] {
  let trimmed = text.trim().to_owned()
  let parsed = @json.parse(trimmed, reject_duplicate_keys=true) catch {
    _ =>
      return Err("member '" + member_id + "': coverage.json is not valid JSON")
  }
  let fields = match parsed {
    @json.Json::Object(fields) => fields
    _ =>
      return Err(
        "member '" + member_id + "': coverage.json must be a JSON object",
      )
  }
  let eligible = match ws_json_required_int(fields, "eligible", member_id) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let analyzed = match ws_json_required_int(fields, "analyzed", member_id) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let skipped = match ws_json_required_int(fields, "skipped", member_id) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let uncovered = match ws_json_required_int(fields, "uncovered", member_id) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let indexed = match ws_json_required_int(fields, "indexed", member_id) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let documented = match ws_json_required_int(fields, "documented", member_id) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let graph_analyzed = match
    ws_json_required_int(fields, "graph_analyzed", member_id) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let eligible_code = match
    ws_json_optional_int(fields, "eligible_code", member_id) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let eligible_supported_code = match
    ws_json_optional_int(fields, "eligible_supported_code", member_id) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  Ok(MemberCoverage::{
    member_id,
    eligible,
    analyzed,
    skipped,
    uncovered,
    indexed,
    documented,
    graph_analyzed,
    eligible_code,
    eligible_supported_code,
  })
}

///|
fn ws_checked_add(
  acc : Int64,
  add : Int32,
  name : String,
) -> Result[Int64, String] {
  if add < 0 {
    return Err("workspace coverage: negative aggregate input for " + name)
  }
  let next = acc + add.to_int64()
  if next > 2_147_483_647L {
    return Err("workspace coverage: aggregate count overflow in " + name)
  }
  Ok(next)
}

///|
/// Aggregate included member coverages and missing member ids. Members are
/// processed in id order; `included_members` and `missing_members` are sorted
/// ascending and unique. Included members with incomplete code denominators
/// make the aggregate code-target fields absent and add an explicit warning.
pub fn aggregate_workspace_coverage(
  included : Array[MemberCoverage],
  missing_members : Array[String],
) -> Result[WorkspaceCoverageSummary, String] {
  let sorted = included.copy()
  sorted.sort_by(fn(a, b) { a.member_id.lexical_compare(b.member_id) })
  let included_ids : Array[String] = []
  let missing_ids : Array[String] = []
  for cov in sorted {
    included_ids.push(cov.member_id)
  }
  for missing in missing_members {
    ws_push_unique(missing_ids, missing)
  }
  missing_ids.sort_by(fn(a, b) { a.lexical_compare(b) })
  let mut sum_eligible : Int64 = 0L
  let mut sum_analyzed : Int64 = 0L
  let mut sum_skipped : Int64 = 0L
  let mut sum_uncovered : Int64 = 0L
  let mut sum_indexed : Int64 = 0L
  let mut sum_documented : Int64 = 0L
  let mut sum_graph : Int64 = 0L
  let mut sum_code : Int64 = 0L
  let mut sum_supported : Int64 = 0L
  let mut code_complete = sorted.length() > 0
  let mut supported_complete = sorted.length() > 0
  for cov in sorted {
    match ws_checked_add(sum_eligible, cov.eligible, "eligible") {
      Ok(v) => sum_eligible = v
      Err(e) => return Err(e)
    }
    match ws_checked_add(sum_analyzed, cov.analyzed, "analyzed") {
      Ok(v) => sum_analyzed = v
      Err(e) => return Err(e)
    }
    match ws_checked_add(sum_skipped, cov.skipped, "skipped") {
      Ok(v) => sum_skipped = v
      Err(e) => return Err(e)
    }
    match ws_checked_add(sum_uncovered, cov.uncovered, "uncovered") {
      Ok(v) => sum_uncovered = v
      Err(e) => return Err(e)
    }
    match ws_checked_add(sum_indexed, cov.indexed, "indexed") {
      Ok(v) => sum_indexed = v
      Err(e) => return Err(e)
    }
    match ws_checked_add(sum_documented, cov.documented, "documented") {
      Ok(v) => sum_documented = v
      Err(e) => return Err(e)
    }
    match ws_checked_add(sum_graph, cov.graph_analyzed, "graph_analyzed") {
      Ok(v) => sum_graph = v
      Err(e) => return Err(e)
    }
    match cov.eligible_code {
      Some(value) =>
        match ws_checked_add(sum_code, value, "eligible_code") {
          Ok(v) => sum_code = v
          Err(e) => return Err(e)
        }
      None => code_complete = false
    }
    match cov.eligible_supported_code {
      Some(value) =>
        match ws_checked_add(sum_supported, value, "eligible_supported_code") {
          Ok(v) => sum_supported = v
          Err(e) => return Err(e)
        }
      None => supported_complete = false
    }
  }
  let eligible = sum_eligible.to_int()
  let analyzed = sum_analyzed.to_int()
  let indexed = sum_indexed.to_int()
  let documented = sum_documented.to_int()
  let graph_analyzed = sum_graph.to_int()
  let code_opt : Int32? = if code_complete {
    Some(sum_code.to_int())
  } else {
    None
  }
  let supported_opt : Int32? = if supported_complete {
    Some(sum_supported.to_int())
  } else {
    None
  }
  let code_ratio : Int32? = match code_opt {
    Some(code) => Some(ws_ratio_bps(graph_analyzed, code))
    None => None
  }
  let warnings : Array[String] = []
  if sorted.length() > 0 && code_opt is None {
    warnings.push(
      "workspace coverage: eligible_code is missing in at least one included member; graph_analyzed_code_ratio_bps not computed",
    )
  }
  Ok(WorkspaceCoverageSummary::{
    included_members: included_ids,
    missing_members: missing_ids,
    eligible,
    analyzed,
    skipped: sum_skipped.to_int(),
    uncovered: sum_uncovered.to_int(),
    indexed,
    documented,
    graph_analyzed,
    analyzed_ratio_bps: ws_ratio_bps(analyzed, eligible),
    indexed_ratio_bps: ws_ratio_bps(indexed, eligible),
    documented_ratio_bps: ws_ratio_bps(documented, eligible),
    graph_analyzed_ratio_bps: ws_ratio_bps(graph_analyzed, eligible),
    eligible_code: code_opt,
    eligible_supported_code: supported_opt,
    graph_analyzed_code_ratio_bps: code_ratio,
    aggregation_note: WORKSPACE_COVERAGE_AGGREGATION_NOTE,
    warnings,
  })
}
