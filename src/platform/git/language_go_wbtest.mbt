// Whitebox L0 test for ADR-042 Go extension language mapping in inventory
// manifest and local-directory adapters (pure, no filesystem access).

///|
test "language_of and local_language_of map .go to go while unknown stays text" {
  assert_eq(language_of("cmd/server/main.go"), "go")
  assert_eq(local_language_of("cmd/server/main.go"), "go")
  assert_eq(language_of("README.md"), "markdown")
  assert_eq(language_of("scripts/tool.py"), "python")
  assert_eq(language_of("src/lib.rs"), "rust")
  assert_eq(language_of("notes.txt"), "text")
}
