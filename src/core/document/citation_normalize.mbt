///|
fn cn_merge_evidence_ids(
  existing : Array[String],
  collected : Array[String],
) -> Array[String] {
  let merged = existing.copy()
  let seen : Map[String, Bool] = Map([])
  for id in existing {
    seen[id] = true
  }
  for id in collected {
    if !seen.contains(id) {
      seen[id] = true
      merged.push(id)
    }
  }
  merged
}

///|
fn cn_evidence_anchor_suffix(id : String) -> String? {
  let n = id.length()
  let mut i = n - 3
  while i >= 0 {
    if id.at(i).to_int() == 35 &&
      id.at(i + 1).to_int() == 76 &&
      is_digit_code(id.at(i + 2).to_int()) {
      return Some(id[i:n].to_owned())
    }
    i = i - 1
  }
  None
}

///|
fn cn_is_space_strip_punct(code : Int32) -> Bool {
  code == 33 ||
  code == 41 ||
  code == 44 ||
  code == 46 ||
  code == 58 ||
  code == 59 ||
  code == 63 ||
  code == 93 ||
  code == 0x3001 ||
  code == 0x3002 ||
  code == 0xFF01 ||
  code == 0xFF09 ||
  code == 0xFF0C ||
  code == 0xFF1A ||
  code == 0xFF1B ||
  code == 0xFF1F
}

///|
fn cn_cleanup_erased_text(raw : String) -> String {
  let n = raw.length()
  let mut collapsed = ""
  let mut prev_space = false
  let mut i = 0
  while i < n {
    let code = raw.at(i).to_int()
    if code == 32 {
      if !prev_space {
        collapsed = collapsed + " "
        prev_space = true
      }
    } else {
      collapsed = collapsed + raw[i:i + 1].to_owned()
      prev_space = false
    }
    i = i + 1
  }
  let m = collapsed.length()
  let mut out = ""
  let mut j = 0
  while j < m {
    let code = collapsed.at(j).to_int()
    if code == 32 {
      let next = if j + 1 >= m { -1 } else { collapsed.at(j + 1).to_int() }
      if next != -1 && !cn_is_space_strip_punct(next) {
        out = out + " "
      }
    } else {
      out = out + collapsed[j:j + 1].to_owned()
    }
    j = j + 1
  }
  out.trim().to_owned()
}

///|
fn cn_match_whitelisted_at(
  text : String,
  pos : Int32,
  sorted_ids : Array[String],
  suffix_buckets : Map[String, Array[String]],
) -> (Int32, String)? {
  let n = text.length()
  for id in sorted_ids {
    let len = id.length()
    if pos + len <= n &&
      audit_has_at(text, pos, id) &&
      id_boundary_before(text, pos) &&
      id_boundary_after(text, pos + len) {
      return Some((pos + len, id))
    }
  }
  if pos + 2 < n &&
    text.at(pos).to_int() == 35 &&
    text.at(pos + 1).to_int() == 76 &&
    is_digit_code(text.at(pos + 2).to_int()) &&
    id_boundary_before(text, pos) {
    let mut end = pos + 2
    while end < n && is_digit_code(text.at(end).to_int()) {
      end = end + 1
    }
    if end + 2 <= n &&
      text.at(end).to_int() == 45 &&
      text.at(end + 1).to_int() == 76 {
      let mut d = end + 2
      while d < n && is_digit_code(text.at(d).to_int()) {
        d = d + 1
      }
      if d > end + 2 {
        end = d
      }
    }
    if id_boundary_after(text, end) {
      let snippet = text[pos:end].to_owned()
      match suffix_buckets.get(snippet) {
        Some(bucket) =>
          if bucket.length() == 1 {
            return Some((end, bucket[0]))
          }
        None => ()
      }
    }
  }
  None
}

///|
fn cn_extract_bare_ids(
  text : String,
  sorted_ids : Array[String],
  suffix_buckets : Map[String, Array[String]],
) -> (String, Array[String]) {
  let n = text.length()
  let spans : Array[(Int32, Int32)] = []
  let collected : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  let mut pos = 0
  while pos < n {
    match cn_match_whitelisted_at(text, pos, sorted_ids, suffix_buckets) {
      Some((end, id)) => {
        spans.push((pos, end))
        if !seen.contains(id) {
          seen[id] = true
          collected.push(id)
        }
        pos = end
      }
      None => pos = pos + 1
    }
  }
  if spans.length() == 0 {
    return (text, [])
  }
  let mut raw = ""
  let mut last = 0
  for span in spans {
    raw = raw + text[last:span.0].to_owned()
    last = span.1
  }
  if last < n {
    raw = raw + text[last:n].to_owned()
  }
  (cn_cleanup_erased_text(raw), collected)
}

///|
fn cn_normalize_block(
  block : Block,
  sorted_ids : Array[String],
  suffix_buckets : Map[String, Array[String]],
) -> Block {
  match block {
    Claim(claim) => {
      let (cleaned, collected) = cn_extract_bare_ids(
        claim.text(),
        sorted_ids,
        suffix_buckets,
      )
      if collected.length() == 0 || cleaned.length() == 0 {
        return block
      }
      let merged = cn_merge_evidence_ids(block.evidence_ids(), collected)
      Claim(ClaimBlock::{
        kind: claim.kind(),
        text: cleaned,
        evidence_ids: merged,
      })
    }
    Callout(callout) => {
      let (cleaned, collected) = cn_extract_bare_ids(
        callout.text(),
        sorted_ids,
        suffix_buckets,
      )
      if collected.length() == 0 || cleaned.length() == 0 {
        return block
      }
      let merged = cn_merge_evidence_ids(block.evidence_ids(), collected)
      Callout(CalloutBlock::{
        kind: callout.kind(),
        text: cleaned,
        evidence_ids: merged,
      })
    }
    Paragraph(paragraph) => {
      let (cleaned, collected) = cn_extract_bare_ids(
        paragraph.text(),
        sorted_ids,
        suffix_buckets,
      )
      if collected.length() == 0 || cleaned.length() == 0 {
        return block
      }
      Claim(ClaimBlock::{ kind: Fact, text: cleaned, evidence_ids: collected, })
    }
    _ => block
  }
}

///|
pub fn normalize_whitelisted_bare_citations(
  ir : PageIr,
  whitelist_ids : Array[String],
) -> PageIr {
  let unique_ids : Array[String] = []
  let wl_set : Map[String, Bool] = Map([])
  for id in whitelist_ids {
    if id.length() > 0 && !wl_set.contains(id) {
      wl_set[id] = true
      unique_ids.push(id)
    }
  }
  if unique_ids.length() == 0 {
    return ir
  }
  let sorted_ids = unique_ids.copy()
  sorted_ids.sort_by(fn(a, b) {
    if a.length() != b.length() {
      b.length() - a.length()
    } else {
      a.lexical_compare(b)
    }
  })
  let suffix_buckets : Map[String, Array[String]] = Map([])
  for id in unique_ids {
    match cn_evidence_anchor_suffix(id) {
      Some(suffix) =>
        match suffix_buckets.get(suffix) {
          Some(bucket) => bucket.push(id)
          None => suffix_buckets[suffix] = [id]
        }
      None => ()
    }
  }
  let out_blocks : Array[Block] = []
  for block in ir.blocks() {
    out_blocks.push(cn_normalize_block(block, sorted_ids, suffix_buckets))
  }
  PageIr::{
    schema_version: ir.schema_version(),
    page_id: ir.page_id(),
    confidence: ir.confidence(),
    blocks: out_blocks,
  }
}
