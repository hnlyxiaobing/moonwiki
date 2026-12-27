///|
test "whitebox: page dependency sanitizer drops self loops duplicates and cycles deterministically" {
  let candidates : Array[(String, String)] = [
    ("a", "b"),
    ("b", "a"),
    ("a", "a"),
    ("c", "a"),
    ("a", "b"),
  ]
  let first = sanitize_page_dependency_edges(candidates)
  let second = sanitize_page_dependency_edges(candidates.rev())
  assert_eq(first.length(), 2)
  assert_eq(first[0].0, "a")
  assert_eq(first[0].1, "b")
  assert_eq(first[1].0, "c")
  assert_eq(first[1].1, "a")
  assert_eq(first, second)
  let chain : Array[(String, String)] = [("c", "b"), ("b", "a"), ("a", "c")]
  let sanitized = sanitize_page_dependency_edges(chain)
  assert_eq(sanitized, [("a", "c"), ("b", "a")])
}
