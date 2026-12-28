///|
pub(all) struct TomlEntryView {
  line : Int32
  section : String
  array_table : Bool
  key : String
  kind : String
  text : String
  strings : Array[String]?
}

///|
pub(all) struct TomlTableView {
  line : Int32
  name : String
  array_table : Bool
}

///|
pub(all) enum TomlEventView {
  TomlTableViewItem(TomlTableView)
  TomlEntryViewItem(TomlEntryView)
}

///|
pub fn parse_toml_events(text : String) -> Result[Array[TomlEventView], String] {
  let doc = match @toml.parse_toml_document(text) {
    Ok(d) => d
    Err(e) => return Err(e.message())
  }
  let out : Array[TomlEventView] = []
  for item in doc.items {
    match item {
      @toml.TomlTableItem(table) =>
        out.push(
          TomlTableViewItem(TomlTableView::{
            line: table.line,
            name: table.name,
            array_table: table.array_table,
          }),
        )
      @toml.TomlEntryItem(entry) => {
        let strings = match entry.value {
          @toml.TomlArray(_) =>
            match entry.value.array_strings() {
              Some(items) => Some(items)
              None => None
            }
          _ => None
        }
        let text_value = match entry.value.scalar_text() {
          Some(s) => s
          None => ""
        }
        out.push(
          TomlEntryViewItem(TomlEntryView::{
            line: entry.line,
            section: entry.section,
            array_table: entry.array_table,
            key: entry.key,
            kind: entry.value.kind(),
            text: text_value,
            strings,
          }),
        )
      }
    }
  }
  Ok(out)
}

///|
pub fn parse_toml_entries(
  text : String,
) -> Result[Array[TomlEntryView], String] {
  let events = match parse_toml_events(text) {
    Ok(values) => values
    Err(message) => return Err(message)
  }
  let out : Array[TomlEntryView] = []
  for event in events {
    match event {
      TomlEntryViewItem(entry) => out.push(entry)
      TomlTableViewItem(_) => ()
    }
  }
  Ok(out)
}
