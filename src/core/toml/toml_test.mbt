///|
test "toml parses strings, literal strings, escapes, numbers, booleans and arrays" {
  let doc = match
    @toml.parse_toml_document(
      "[s]\n" +
      "basic = \"a\\tb\\u4e2d\\U0001F389\"\n" +
      "literal = 'C:\\temp\\raw'\n" +
      "int = -12\n" +
      "float = 0.75\n" +
      "flag = true\n" +
      "arr = [\"src/a,b/**\", 'x', \"y\"]\n" +
      "multi = [\n  \"one\", # comment\n  \"two\",\n]\n",
    ) {
    Ok(d) => d
    Err(e) => abort("valid TOML rejected: " + e.message())
  }
  let values : Array[(String, @toml.TomlValue)] = []
  for item in doc.items {
    match item {
      @toml.TomlEntryItem(entry) => values.push((entry.key, entry.value))
      @toml.TomlTableItem(_) => ()
    }
  }
  assert_eq(values.length(), 7)
  assert_eq(values[0].1.scalar_text(), Some("a\tb中🎉"))
  assert_eq(values[1].1.scalar_text(), Some("C:\\temp\\raw"))
  assert_eq(values[2].1.kind(), "integer")
  assert_eq(values[3].1.kind(), "float")
  assert_eq(values[4].1.scalar_text(), Some("true"))
  assert_eq(values[5].1.array_strings(), Some(["src/a,b/**", "x", "y"]))
  assert_eq(values[6].1.array_strings(), Some(["one", "two"]))
}

///|
test "toml rejects invalid escapes, unterminated strings, mixed bad arrays and tables" {
  for
    text in [
      "a = \"bad\\q\"\n", "a = \"open\n", "a = 'open\n", "a = \"\\uD800\"\n", "a = [\"x\", 1\n",
      "not a line\n", "[bad\n", "a = nope\n", "a = 1 trailing\n",
    ] {
    match @toml.parse_toml_document(text) {
      Ok(_) => abort("bad TOML accepted: " + text)
      Err(e) => {
        assert_true(e.line >= 1, msg="error has line number")
        assert_true(e.message().length() > 0, msg="error has message")
      }
    }
  }
  let bad_array = match @toml.parse_toml_value("[\"x\", 1]") {
    Ok(@toml.TomlArray(items)) => items
    Ok(_) => abort("expected array")
    Err(e) => abort("array parse failed: " + e.message())
  }
  assert_eq(bad_array.length(), 2)
  match @toml.TomlArray(bad_array).array_strings() {
    None => ()
    Some(_) => abort("mixed array must not coerce to string array")
  }
}

///|
test "toml parses array tables in order and tolerates CRLF and comments" {
  let doc = match
    @toml.parse_toml_document(
      "# head\r\n[[member]]\r\nid = \"a\"\r\npath = 'r\\x'\r\n[[member]]\r\nid = \"b\"\r\n",
    ) {
    Ok(d) => d
    Err(e) => abort(e.message())
  }
  let tables = doc.items.filter(fn(item) {
    match item {
      @toml.TomlTableItem(t) => t.array_table && t.name == "member"
      _ => false
    }
  })
  assert_eq(tables.length(), 2)
  let entries = doc.items.filter(fn(item) {
    match item {
      @toml.TomlEntryItem(e) => e.array_table && e.section == "member"
      _ => false
    }
  })
  assert_eq(entries.length(), 3)
}
