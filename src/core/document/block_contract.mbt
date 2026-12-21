// Canonical block field contract for PageIr (ADR-024).
//
// The JSON schema, the strict parser and the prompt-side field guide must
// agree on the exact closed key set of every block type. Keeping the field
// lists in one pure table prevents the prompt from inviting a field (for
// example `evidence_ids` on a paragraph) that the strict parser rejects.

///|
/// Closed field set for one PageIr block type.
#derive(Eq, Debug)
pub struct PageIrBlockFieldSpec {
  block_type : String
  fields : Array[String]
}

///|
/// The block type token (`heading`, `claim`, ...).
pub fn PageIrBlockFieldSpec::block_type(self : PageIrBlockFieldSpec) -> String {
  self.block_type
}

///|
/// Copy of the exact field names accepted for the block type.
pub fn PageIrBlockFieldSpec::fields(
  self : PageIrBlockFieldSpec,
) -> Array[String] {
  self.fields.copy()
}

///|
/// Canonical ordered block field table (ADR-024).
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
/// The canonical ordered field specs for every block type.
pub fn page_ir_block_field_specs() -> Array[PageIrBlockFieldSpec] {
  block_field_specs()
}

///|
/// Allowed fields for a block type, or `None` for an unknown block type.
pub fn page_ir_block_allowed_fields(block_type : String) -> Array[String]? {
  for spec in block_field_specs() {
    if spec.block_type == block_type {
      return Some(spec.fields)
    }
  }
  None
}

///|
/// Deterministic prompt-side field guide derived from the canonical table.
///
/// Every listed key is required and any extra key is rejected by the strict
/// parser; the guide never includes model-supplied text.
pub fn page_ir_block_field_guide() -> String {
  let mut out = "Block field contract (closed key set: use exactly these keys for each block type; any extra key is rejected):\n"
  for spec in block_field_specs() {
    out = out + "- " + spec.block_type + ": " + spec.fields.join(", ") + "\n"
  }
  out
}

///|
/// Whether `name` is a field name that belongs to the PageIr schema.
///
/// Used by the content-free parse diagnostic so an arbitrary unknown key
/// supplied by a model is never echoed into a warning or repair instruction.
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
