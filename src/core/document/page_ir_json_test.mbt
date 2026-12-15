// Blackbox L0 tests for deterministic PageIr JSON serialization.

///|
test "PageIr::to_json round-trips every block kind and escapes text" {
  let json = "{\"schema_version\":1,\"page_id\":\"modules/p\",\"confidence\":\"medium\",\"blocks\":[" +
    "{\"type\":\"heading\",\"level\":1,\"text\":\"标题 \\\"A\\\"\"}," +
    "{\"type\":\"toc\"}," +
    "{\"type\":\"paragraph\",\"text\":\"line1\\\\line2\"}," +
    "{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"事实\",\"evidence_ids\":[\"a.mbt#L1-L2\"]}," +
    "{\"type\":\"mermaid\",\"source\":\"flowchart TD\\n  A --> B\",\"evidence_ids\":[\"a.mbt#L1-L2\"]}," +
    "{\"type\":\"table\",\"headers\":[\"H1\",\"H2\"],\"rows\":[[\"c1\",\"c2\"]],\"evidence_ids\":[\"a.mbt#L1-L2\"]}," +
    "{\"type\":\"code\",\"language\":\"mbt\",\"text\":\"fn a() {}\",\"evidence_ids\":[\"a.mbt#L1-L2\"]}," +
    "{\"type\":\"list\",\"ordered\":true,\"items\":[\"one\",\"two\"],\"evidence_ids\":[\"a.mbt#L1-L2\"]}," +
    "{\"type\":\"callout\",\"kind\":\"note\",\"text\":\"提示\",\"evidence_ids\":[\"a.mbt#L1-L2\"]}," +
    "{\"type\":\"citation\",\"evidence_ids\":[\"a.mbt#L1-L2\"]}" +
    "]}"
  let parsed = match @document.PageIr::parse_json(json) {
    Ok(p) => p
    Err(e) => abort("fixture parse: " + e.message())
  }
  let serialized = parsed.to_json()
  let reparsed = match @document.PageIr::parse_json(serialized) {
    Ok(p) => p
    Err(e) =>
      abort("round-trip parse failed: " + e.message() + " json=" + serialized)
  }
  assert_true(reparsed == parsed, msg="round-trip equality: " + serialized)
  assert_true(
    serialized == reparsed.to_json(),
    msg="serialization deterministic",
  )
}
