// ADR-024 whitebox regression: the canonical block field table, the PageIr
// JSON schema and the strict parser must agree on every block type.

///|
fn wb_take_field(
  fields : Array[(String, JsonValue)],
  name : String,
) -> JsonValue {
  for pair in fields {
    if pair.0 == name {
      return pair.1
    }
  }
  abort("missing schema field: " + name)
}

///|
fn wb_minimal_block_json(block_type : String) -> String {
  let fields : Array[String] = match page_ir_block_allowed_fields(block_type) {
    Some(fields) => fields
    None => abort("no field spec for " + block_type)
  }
  let parts : Array[String] = []
  for field in fields {
    let value = if field == "type" {
      "\"" + block_type + "\""
    } else if field == "level" {
      "1"
    } else if field == "text" {
      "\"sample text\""
    } else if field == "kind" {
      if block_type == "claim" {
        "\"fact\""
      } else {
        "\"note\""
      }
    } else if field == "source" {
      "\"flowchart TD\\n  A --> B\""
    } else if field == "headers" {
      "[\"A\"]"
    } else if field == "rows" {
      "[[\"a\"]]"
    } else if field == "language" {
      "\"moonbit\""
    } else if field == "ordered" {
      "true"
    } else if field == "items" {
      "[\"a\"]"
    } else if field == "evidence_ids" {
      "[\"ev-1\"]"
    } else {
      abort("unhandled block field: " + field)
    }
    parts.push("\"" + field + "\":" + value)
  }
  "{" + parts.join(",") + "}"
}

///|
fn wb_page_with_block(block_json : String) -> String {
  "{\"schema_version\":1,\"page_id\":\"p\",\"confidence\":\"high\",\"blocks\":[" +
  block_json +
  "]}"
}

///|
test "block field specs match PAGE_IR_SCHEMA exactly" {
  let root = match parse_json_strict(PAGE_IR_SCHEMA) {
    Ok(JObject(fields)) => fields
    Ok(_) => abort("schema root must be an object")
    Err(e) => abort("schema must parse: " + e.message())
  }
  let properties = match wb_take_field(root, "properties") {
    JObject(fields) => fields
    _ => abort("schema properties must be an object")
  }
  let blocks = match wb_take_field(properties, "blocks") {
    JObject(fields) => fields
    _ => abort("blocks schema must be an object")
  }
  let items = match wb_take_field(blocks, "items") {
    JObject(fields) => fields
    _ => abort("blocks items must be an object")
  }
  let schemas = match wb_take_field(items, "oneOf") {
    JArray(list) => list
    _ => abort("blocks oneOf must be an array")
  }
  let specs = page_ir_block_field_specs()
  assert_true(
    schemas.length() == specs.length(),
    msg="schema block count matches field spec count",
  )
  let mut index = 0
  while index < specs.length() {
    let spec = specs[index]
    let schema_fields = match schemas[index] {
      JObject(fields) => fields
      _ => abort("block schema must be an object")
    }
    let props = match wb_take_field(schema_fields, "properties") {
      JObject(fields) => fields
      _ => abort("block properties must be an object")
    }
    let prop_names : Array[String] = []
    for pair in props {
      prop_names.push(pair.0)
    }
    assert_true(
      prop_names == spec.fields(),
      msg="schema properties match canonical fields for " +
        spec.block_type() +
        ": got " +
        prop_names.join(","),
    )
    let required = match wb_take_field(schema_fields, "required") {
      JArray(items) => items
      _ => abort("block required must be an array")
    }
    let required_names : Array[String] = []
    for item in required {
      match item {
        JString(name) => required_names.push(name)
        _ => abort("required entry must be a string")
      }
    }
    assert_true(
      required_names == spec.fields(),
      msg="schema required matches canonical fields for " + spec.block_type(),
    )
    let type_const = match wb_take_field(props, "type") {
      JObject(fields) =>
        match wb_take_field(fields, "const") {
          JString(value) => value
          _ => abort("type const must be a string")
        }
      _ => abort("type property must be an object")
    }
    assert_true(
      type_const == spec.block_type(),
      msg="schema block type const matches field spec order",
    )
    index = index + 1
  }
}

///|
test "field guide matches strict parser accept and reject behavior" {
  let guide = page_ir_block_field_guide()
  for spec in page_ir_block_field_specs() {
    let block = wb_minimal_block_json(spec.block_type())
    match PageIr::parse_json(wb_page_with_block(block)) {
      Ok(_) => ()
      Err(e) =>
        abort(
          "strict parser rejected minimal " +
          spec.block_type() +
          " block: " +
          e.message(),
        )
    }
    let extra = "{" + block[1:block.length() - 1].to_owned() + ",\"extra\":1}"
    match PageIr::parse_json(wb_page_with_block(extra)) {
      Ok(_) =>
        abort("strict parser accepted extra field on " + spec.block_type())
      Err(e) =>
        assert_true(
          e.message().contains("unknown field"),
          msg="extra field error: " + e.message(),
        )
    }
    let expected_line = "- " +
      spec.block_type() +
      ": " +
      spec.fields().join(", ") +
      "\n"
    assert_true(
      guide.contains(expected_line),
      msg="field guide contains line for " +
        spec.block_type() +
        ": " +
        expected_line,
    )
  }
  assert_true(
    page_ir_block_allowed_fields("unknown-block") is None,
    msg="unknown block type has no field spec",
  )
}
