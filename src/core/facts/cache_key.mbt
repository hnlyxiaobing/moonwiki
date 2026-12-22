// Deterministic compiler cache identity (ADR-033 Phase 4).
//
// The deterministic fact card and block compiler are pure functions of
// `PageFacts` + output language + the compiler/protocol versions below. The
// cache key is a canonical, collision-resistant, length-prefixed serialization
// of that complete input (never a truncated hash): any fact, language or
// version change yields a different key, so cache entries invalidate
// automatically. The key contains only sanitized facts (build_page_facts
// derives every fact from sanitized evidence) and no credential or clock.

///|
/// Deterministic compiler cache key version. Bump whenever the key format or
/// the deterministic compiler output changes in a way not already captured by
/// the facts payload, language, slot schema or structure/protocol versions.
pub const DETERMINISTIC_CACHE_KEY_VERSION : String = "moonwiki-deterministic-cache@1"

///|
fn ck_str(out : StringBuilder, tag : String, value : String) -> Unit {
  out.write_string(tag)
  out.write_char('=')
  out.write_string(value.length().to_string())
  out.write_char(':')
  out.write_string(value)
  out.write_char('\n')
}

///|
fn ck_opt_str(out : StringBuilder, tag : String, value : String?) -> Unit {
  match value {
    Some(text) => {
      out.write_string(tag)
      out.write_string("=1:")
      out.write_string(text.length().to_string())
      out.write_char(':')
      out.write_string(text)
      out.write_char('\n')
    }
    None => {
      out.write_string(tag)
      out.write_string("=0\n")
    }
  }
}

///|
fn ck_str_list(
  out : StringBuilder,
  tag : String,
  values : Array[String],
) -> Unit {
  out.write_string(tag)
  out.write_char('=')
  out.write_string(values.length().to_string())
  out.write_char('\n')
  let mut i = 0
  while i < values.length() {
    ck_str(out, "s", values[i])
    i = i + 1
  }
}

///|
fn ck_opt_flag(out : StringBuilder, tag : String, value : Bool?) -> Unit {
  match value {
    Some(flag) => {
      out.write_string(tag)
      out.write_string(if flag { "=1\n" } else { "=0\n" })
    }
    None => {
      out.write_string(tag)
      out.write_string("=-\n")
    }
  }
}

///|
fn ck_package_fact(out : StringBuilder, value : FactPackage?) -> Unit {
  match value {
    Some(pkg) => {
      out.write_string("package_fact=1\n")
      ck_str(out, "root", pkg.root)
      ck_str(out, "role", pkg.role)
      ck_str(out, "kind", pkg.kind)
      ck_opt_str(out, "manifest_path", pkg.manifest_path)
      ck_opt_str(out, "manifest_kind", pkg.manifest_kind)
      ck_opt_str(out, "entry_path", pkg.entry_path)
      ck_opt_str(out, "entry_kind", pkg.entry_kind)
      ck_str_list(out, "evidence_ids", pkg.evidence_ids)
    }
    None => out.write_string("package_fact=0\n")
  }
}

///|
/// Canonical identity of the deterministic base for one page. Two calls with
/// equal facts/language return the same string; any input change returns a
/// different string because every field is serialized with its length.
pub fn deterministic_cache_key(facts : PageFacts, language : String) -> String {
  let out = StringBuilder()
  ck_str(out, "key_version", DETERMINISTIC_CACHE_KEY_VERSION)
  ck_str(out, "slot_schema", SLOT_SCHEMA_VERSION.to_string())
  ck_str(out, "slot_protocol", SLOT_PROTOCOL_VERSION)
  ck_str(out, "structure", @document.structure_version)
  ck_str(
    out,
    "page_protocol",
    @document.OutputFormat::PageJson.protocol_version(),
  )
  ck_str(out, "language", language)
  ck_str(out, "page_id", facts.page_id)
  ck_str(out, "package_root", facts.package_root)
  ck_str(out, "doc_kind", facts.doc_kind.to_string())
  ck_str(out, "facts_language", facts.language)
  ck_package_fact(out, facts.package_fact)
  ck_str_list(out, "package_evidence_ids", facts.package_evidence_ids)
  out.write_string("files=")
  out.write_string(facts.files.length().to_string())
  out.write_char('\n')
  for file in facts.files {
    ck_str(out, "path", file.path)
    ck_str(out, "language", file.language)
    ck_str(out, "role", file.role)
    ck_str(out, "start_line", file.start_line.to_string())
    ck_str(out, "end_line", file.end_line.to_string())
    ck_str_list(out, "evidence_ids", file.evidence_ids)
  }
  out.write_string("symbols=")
  out.write_string(facts.symbols.length().to_string())
  out.write_char('\n')
  for sym in facts.symbols {
    ck_str(out, "path", sym.path)
    ck_str(out, "name", sym.name)
    ck_str(out, "kind", sym.kind)
    ck_opt_str(out, "container", sym.container)
    ck_str(out, "start_line", sym.start_line.to_string())
    ck_str(out, "end_line", sym.end_line.to_string())
    ck_str(out, "signature", sym.signature)
    ck_str(out, "language", sym.language)
    ck_str_list(out, "evidence_ids", sym.evidence_ids)
  }
  out.write_string("dependencies=")
  out.write_string(facts.dependencies.length().to_string())
  out.write_char('\n')
  for dep in facts.dependencies {
    ck_str(out, "from_path", dep.from_path)
    ck_str(out, "from_package", dep.from_package)
    ck_str(out, "to_package", dep.to_package)
    ck_str(out, "specifier", dep.specifier)
    ck_str(out, "to_path", dep.to_path)
    ck_str(out, "kind", dep.kind)
    ck_str(out, "line", dep.line.to_string())
    ck_str_list(out, "evidence_ids", dep.evidence_ids)
  }
  out.write_string("entries=")
  out.write_string(facts.entries.length().to_string())
  out.write_char('\n')
  for entry in facts.entries {
    ck_str(out, "package_root", entry.package_root)
    ck_str(out, "kind", entry.kind)
    ck_str(out, "path", entry.path)
    ck_str_list(out, "evidence_ids", entry.evidence_ids)
  }
  out.write_string("config_keys=")
  out.write_string(facts.config_keys.length().to_string())
  out.write_char('\n')
  for cfg in facts.config_keys {
    ck_str(out, "path", cfg.path)
    ck_str(out, "key", cfg.key)
    ck_str(out, "value", cfg.value)
    ck_str(out, "line", cfg.line.to_string())
    ck_opt_flag(out, "is_default", Some(cfg.is_default))
    ck_str_list(out, "evidence_ids", cfg.evidence_ids)
  }
  out.write_string("tests=")
  out.write_string(facts.tests.length().to_string())
  out.write_char('\n')
  for t in facts.tests {
    ck_str(out, "path", t.path)
    ck_str(out, "name", t.name)
    ck_str(out, "line", t.line.to_string())
    ck_str_list(out, "evidence_ids", t.evidence_ids)
  }
  out.write_string("coverage=")
  out.write_string(facts.coverage.length().to_string())
  out.write_char('\n')
  for cov in facts.coverage {
    ck_str(out, "label", cov.label)
    ck_str(out, "text", cov.text)
    ck_str_list(out, "evidence_ids", cov.evidence_ids)
  }
  out.write_string("evidence_coords=")
  out.write_string(facts.evidence_coords.length().to_string())
  out.write_char('\n')
  for coord in facts.evidence_coords {
    ck_str(out, "evidence_id", coord.evidence_id)
    ck_str(out, "path", coord.path)
    ck_str(out, "start_line", coord.start_line.to_string())
    ck_str(out, "end_line", coord.end_line.to_string())
  }
  out.write_string("excerpts=")
  out.write_string(facts.excerpts.length().to_string())
  out.write_char('\n')
  for ex in facts.excerpts {
    ck_str(out, "path", ex.path)
    ck_str(out, "language", ex.language)
    ck_str(out, "category", ex.category)
    ck_str(out, "evidence_id", ex.evidence_id)
    ck_str(out, "text", ex.text)
  }
  ck_str_list(out, "supported_languages", facts.supported_languages)
  ck_str_list(out, "unsupported_languages", facts.unsupported_languages)
  ck_str_list(out, "warnings", facts.warnings)
  ck_str(
    out,
    "dropped_sensitive_items",
    facts.dropped_sensitive_items.to_string(),
  )
  out.to_string()
}
