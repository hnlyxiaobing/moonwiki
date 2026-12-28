///|
test "wbtest: parse_toml_array_items preserves non-BMP characters" {
  let (items, malformed) = parse_toml_array_items(
    "dependencies = [\"pkg-a @ file:///tmp/🎉-dir\", \"emoji-𠮷\"]",
  )
  match malformed {
    None => ()
    Some(message) => abort("expected well-formed array: " + message)
  }
  assert_eq(items.length(), 2)
  assert_true(
    items[0].contains("🎉"),
    msg="emoji in path item preserved: " + items[0],
  )
  assert_true(
    items[1].contains("𠮷"),
    msg="CJK Extension-B char preserved: " + items[1],
  )
}

///|
test "wbtest: parse_toml_array_items keeps commas inside quoted items" {
  let (items, malformed) = parse_toml_array_items(
    "dependencies = [\"src/a,b/**\", \"plain==1.0\"]",
  )
  match malformed {
    None => ()
    Some(message) => abort("expected well-formed array: " + message)
  }
  assert_eq(items.length(), 2)
  assert_true(
    items[0].contains("a,b"),
    msg="comma inside quoted value must not split the item: " + items[0],
  )
}
