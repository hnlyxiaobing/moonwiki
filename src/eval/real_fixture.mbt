///|
fn rf_error(message : String) -> JudgeError {
  InvalidFixture(message)
}

///|
fn rf_object_keys_allowed(
  object : Map[String, @json.Json],
  allowed : Array[String],
  context : String,
) -> Result[Unit, JudgeError] {
  for entry in object.iter() {
    if !allowed.contains(entry.0) {
      return Err(rf_error(context + " has unknown field: " + entry.0))
    }
  }
  Ok(())
}

///|
fn rf_required_string(
  object : Map[String, @json.Json],
  key : String,
  context : String,
) -> Result[String, JudgeError] {
  match object.get(key) {
    Some(@json.Json::String(value)) =>
      if value.length() == 0 {
        Err(rf_error(context + " field " + key + " is empty"))
      } else {
        Ok(value)
      }
    Some(_) => Err(rf_error(context + " field " + key + " is not a string"))
    None => Err(rf_error(context + " is missing field " + key))
  }
}

///|
fn rf_required_int(
  object : Map[String, @json.Json],
  key : String,
  context : String,
) -> Result[Int32, JudgeError] {
  match object.get(key) {
    Some(@json.Json::Number(value, ..)) => {
      if value != value.floor() || value < -2147483648.0 || value > 2147483647.0 {
        return Err(
          rf_error(context + " field " + key + " is not a 32-bit integer"),
        )
      }
      Ok(value.to_int())
    }
    Some(_) => Err(rf_error(context + " field " + key + " is not a number"))
    None => Err(rf_error(context + " is missing field " + key))
  }
}

///|
fn rf_required_array(
  object : Map[String, @json.Json],
  key : String,
  context : String,
) -> Result[Array[@json.Json], JudgeError] {
  match object.get(key) {
    Some(@json.Json::Array(items)) => Ok(items)
    Some(_) => Err(rf_error(context + " field " + key + " is not an array"))
    None => Err(rf_error(context + " is missing field " + key))
  }
}

///|
fn rf_required_string_array(
  object : Map[String, @json.Json],
  key : String,
  context : String,
) -> Result[Array[String], JudgeError] {
  let items = match rf_required_array(object, key, context) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let out : Array[String] = []
  let mut index = 0
  for item in items {
    match item {
      @json.Json::String(value) =>
        if value.length() == 0 {
          return Err(
            rf_error(
              context + " field " + key + "[" + index.to_string() + "] is empty",
            ),
          )
        } else {
          out.push(value)
        }
      _ =>
        return Err(
          rf_error(
            context +
            " field " +
            key +
            "[" +
            index.to_string() +
            "] is not a string",
          ),
        )
    }
    index = index + 1
  }
  Ok(out)
}

///|
pub fn parse_rubric_fixture_json(
  text : String,
) -> Result[RubricFixture, JudgeError] {
  let parsed = @json.parse(text) catch {
    _ => return Err(rf_error("rubric fixture JSON is not valid JSON"))
  }
  let object = match parsed {
    @json.Json::Object(map) => map
    _ => return Err(rf_error("rubric fixture JSON is not an object"))
  }
  match rf_object_keys_allowed(object, ["name", "pages"], "rubric fixture") {
    Ok(_) => ()
    Err(error) => return Err(error)
  }
  let name = match rf_required_string(object, "name", "rubric fixture") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let raw_pages = match rf_required_array(object, "pages", "rubric fixture") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  if raw_pages.length() == 0 {
    return Err(rf_error("rubric fixture has no pages"))
  }
  let pages : Array[RubricFixturePage] = []
  let mut index = 0
  for raw in raw_pages {
    let context = "rubric fixture page " + index.to_string()
    let page_object = match raw {
      @json.Json::Object(map) => map
      _ => return Err(rf_error(context + " is not an object"))
    }
    match
      rf_object_keys_allowed(page_object, ["page_id", "markdown"], context) {
      Ok(_) => ()
      Err(error) => return Err(error)
    }
    let page_id = match rf_required_string(page_object, "page_id", context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let markdown = match rf_required_string(page_object, "markdown", context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    for existing in pages {
      if existing.page_id == page_id {
        return Err(rf_error("duplicate rubric page_id: " + page_id))
      }
    }
    pages.push(RubricFixturePage::{
      page_id,
      markdown,
      outputs_by_run: [],
      expected_score: None,
      expected_variance: None,
    })
    index = index + 1
  }
  Ok(RubricFixture::{ name, pages, expected_aggregate: None, })
}

///|
fn rf_parse_snapshot_files(
  object : Map[String, @json.Json],
  context : String,
) -> Result[Array[SnapshotFile], JudgeError] {
  let items = match rf_required_array(object, "snapshot_files", context) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let files : Array[SnapshotFile] = []
  let mut index = 0
  for item in items {
    let item_context = context + " snapshot_files[" + index.to_string() + "]"
    let item_object = match item {
      @json.Json::Object(map) => map
      _ => return Err(rf_error(item_context + " is not an object"))
    }
    match
      rf_object_keys_allowed(item_object, ["path", "line_count"], item_context) {
      Ok(_) => ()
      Err(error) => return Err(error)
    }
    let path = match rf_required_string(item_object, "path", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let line_count = match
      rf_required_int(item_object, "line_count", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    if line_count < 0 {
      return Err(rf_error(item_context + " line_count is negative"))
    }
    files.push(SnapshotFile::{ path, line_count, })
    index = index + 1
  }
  Ok(files)
}

///|
fn rf_parse_evidence(
  object : Map[String, @json.Json],
  context : String,
) -> Result[Array[EvidenceSpan], JudgeError] {
  let items = match rf_required_array(object, "evidence", context) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let spans : Array[EvidenceSpan] = []
  let mut index = 0
  for item in items {
    let item_context = context + " evidence[" + index.to_string() + "]"
    let item_object = match item {
      @json.Json::Object(map) => map
      _ => return Err(rf_error(item_context + " is not an object"))
    }
    match
      rf_object_keys_allowed(
        item_object,
        [
          "evidence_id", "path", "snapshot_id", "start_line", "end_line", "excerpt",
        ],
        item_context,
      ) {
      Ok(_) => ()
      Err(error) => return Err(error)
    }
    let evidence_id = match
      rf_required_string(item_object, "evidence_id", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let path = match rf_required_string(item_object, "path", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let snapshot_id = match
      rf_required_string(item_object, "snapshot_id", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let start_line = match
      rf_required_int(item_object, "start_line", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let end_line = match
      rf_required_int(item_object, "end_line", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let excerpt = match
      rf_required_string(item_object, "excerpt", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    if start_line < 1 || end_line < start_line {
      return Err(rf_error(item_context + " has an invalid line range"))
    }
    for existing in spans {
      if existing.evidence_id == evidence_id {
        return Err(rf_error("duplicate evidence_id: " + evidence_id))
      }
    }
    spans.push(EvidenceSpan::{
      evidence_id,
      path,
      snapshot_id,
      start_line,
      end_line,
      excerpt,
    })
    index = index + 1
  }
  Ok(spans)
}

///|
fn rf_parse_assertions(
  object : Map[String, @json.Json],
  context : String,
) -> Result[Array[Assertion], JudgeError] {
  let items = match rf_required_array(object, "assertions", context) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  if items.length() == 0 {
    return Err(rf_error(context + " has no assertions"))
  }
  let assertions : Array[Assertion] = []
  let mut index = 0
  for item in items {
    let item_context = context + " assertions[" + index.to_string() + "]"
    let item_object = match item {
      @json.Json::Object(map) => map
      _ => return Err(rf_error(item_context + " is not an object"))
    }
    match
      rf_object_keys_allowed(
        item_object,
        ["id", "text", "evidence_ids"],
        item_context,
      ) {
      Ok(_) => ()
      Err(error) => return Err(error)
    }
    let id = match rf_required_string(item_object, "id", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let text = match rf_required_string(item_object, "text", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    let evidence_ids = match
      rf_required_string_array(item_object, "evidence_ids", item_context) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    for existing in assertions {
      if existing.id == id {
        return Err(rf_error("duplicate assertion id: " + id))
      }
    }
    assertions.push(Assertion::{ id, text, evidence_ids, })
    index = index + 1
  }
  Ok(assertions)
}

///|
fn rf_parse_support_page(
  raw : @json.Json,
  index : Int32,
) -> Result[SupportPage, JudgeError] {
  let context = "support fixture page " + index.to_string()
  let object = match raw {
    @json.Json::Object(map) => map
    _ => return Err(rf_error(context + " is not an object"))
  }
  match
    rf_object_keys_allowed(
      object,
      [
        "page_id", "markdown", "snapshot_id", "snapshot_files", "evidence", "assertions",
      ],
      context,
    ) {
    Ok(_) => ()
    Err(error) => return Err(error)
  }
  let page_id = match rf_required_string(object, "page_id", context) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let markdown = match rf_required_string(object, "markdown", context) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let snapshot_id = match rf_required_string(object, "snapshot_id", context) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let snapshot_files = match rf_parse_snapshot_files(object, context) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let evidence = match rf_parse_evidence(object, context) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let assertions = match rf_parse_assertions(object, context) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok(SupportPage::{
    page_id,
    markdown,
    snapshot_id,
    snapshot_files,
    evidence,
    assertions,
    manual_samples: [],
  })
}

///|
pub fn parse_support_fixtures_json(
  text : String,
) -> Result[Array[SupportFixture], JudgeError] {
  let parsed = @json.parse(text) catch {
    _ => return Err(rf_error("support fixture JSON is not valid JSON"))
  }
  let object = match parsed {
    @json.Json::Object(map) => map
    _ => return Err(rf_error("support fixture JSON is not an object"))
  }
  match rf_object_keys_allowed(object, ["name", "pages"], "support fixture") {
    Ok(_) => ()
    Err(error) => return Err(error)
  }
  let name = match rf_required_string(object, "name", "support fixture") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let raw_pages = match rf_required_array(object, "pages", "support fixture") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  if raw_pages.length() == 0 {
    return Err(rf_error("support fixture has no pages"))
  }
  let fixtures : Array[SupportFixture] = []
  let mut index = 0
  let seen_page_ids : Array[String] = []
  for raw in raw_pages {
    let page = match rf_parse_support_page(raw, index) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    if seen_page_ids.contains(page.page_id) {
      return Err(rf_error("duplicate support page_id: " + page.page_id))
    }
    seen_page_ids.push(page.page_id)
    fixtures.push(SupportFixture::{
      name,
      page,
      judge_output: "",
      expected_support_rate: None,
    })
    index = index + 1
  }
  Ok(fixtures)
}
