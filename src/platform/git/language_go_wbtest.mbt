// Whitebox L0 test for ADR-042 Go extension language mapping in inventory
// manifest and local-directory adapters (pure, no filesystem access).

///|
test "language_of and local_language_of map .go to go while unknown stays text" {
  assert_eq(language_of("cmd/server/main.go"), "go")
  assert_eq(local_language_of("cmd/server/main.go"), "go")
  assert_eq(language_of("README.md"), "markdown")
  assert_eq(language_of("scripts/tool.py"), "python")
  assert_eq(language_of("src/Main.java"), "java")
  assert_eq(local_language_of("src/Main.java"), "java")
  assert_eq(language_of("src/lib.rs"), "rust")
  assert_eq(language_of("notes.txt"), "text")
}

///|
test "language_of maps ESM/CJS JS/TS module extensions to script languages" {
  assert_eq(language_of("rollup.config.mjs"), "javascript")
  assert_eq(local_language_of("scripts/check-size.mjs"), "javascript")
  assert_eq(language_of("scripts/smoke.cjs"), "javascript")
  assert_eq(language_of("vitest.config.mts"), "typescript")
  assert_eq(local_language_of("webpack.config.cts"), "typescript")
  assert_eq(language_of("src/App.jsx"), "javascript")
  assert_eq(local_language_of("src/view.tsx"), "typescript")
  assert_eq(language_of("packages/ui/page.tsx"), "typescript")
  assert_eq(language_of("packages/ui/Widget.vue"), "vue")
  assert_eq(local_language_of("packages/ui/Widget.vue"), "vue")
}
