///|
#derive(Eq, Debug)
pub struct PageIrBlockFieldSpec {
  block_type : String
  fields : Array[String]
}

///|
pub fn PageIrBlockFieldSpec::block_type(self : PageIrBlockFieldSpec) -> String {
  self.block_type
}

///|
pub fn PageIrBlockFieldSpec::fields(
  self : PageIrBlockFieldSpec,
) -> Array[String] {
  self.fields.copy()
}

///|
fn block_field_specs() -> Array[PageIrBlockFieldSpec] {
  [
    PageIrBlockFieldSpec::{
      block_type: "heading",
      fields: ["type", "level", "text"],
    },
    PageIrBlockFieldSpec::{
      block_type: "claim",
      fields: ["type", "kind", "text", "evidence_ids"],
    },
    PageIrBlockFieldSpec::{ block_type: "paragraph", fields: ["type", "text"], },
    PageIrBlockFieldSpec::{
      block_type: "mermaid",
      fields: ["type", "source", "evidence_ids"],
    },
    PageIrBlockFieldSpec::{
      block_type: "table",
      fields: ["type", "headers", "rows", "evidence_ids"],
    },
    PageIrBlockFieldSpec::{
      block_type: "code",
      fields: ["type", "language", "text", "evidence_ids"],
    },
    PageIrBlockFieldSpec::{
      block_type: "list",
      fields: ["type", "ordered", "items", "evidence_ids"],
    },
    PageIrBlockFieldSpec::{
      block_type: "callout",
      fields: ["type", "kind", "text", "evidence_ids"],
    },
    PageIrBlockFieldSpec::{ block_type: "toc", fields: ["type"], },
    PageIrBlockFieldSpec::{
      block_type: "citation",
      fields: ["type", "evidence_ids"],
    },
  ]
}

///|
pub fn page_ir_block_field_specs() -> Array[PageIrBlockFieldSpec] {
  block_field_specs()
}

///|
pub fn page_ir_block_allowed_fields(block_type : String) -> Array[String]? {
  for spec in block_field_specs() {
    if spec.block_type == block_type {
      return Some(spec.fields)
    }
  }
  None
}

///|
pub fn page_ir_block_field_guide() -> String {
  let mut out = "Block field contract (closed key set: use exactly these keys for each block type; any extra key is rejected):\n"
  for spec in block_field_specs() {
    out = out + "- " + spec.block_type + ": " + spec.fields.join(", ") + "\n"
  }
  out
}

///|
pub fn page_ir_field_name_is_schema_field(name : String) -> Bool {
  let known : Array[String] = [
    "schema_version", "page_id", "confidence", "blocks", "type", "level", "text",
    "kind", "source", "headers", "rows", "language", "ordered", "items", "evidence_ids",
  ]
  for candidate in known {
    if candidate == name {
      return true
    }
  }
  false
}
