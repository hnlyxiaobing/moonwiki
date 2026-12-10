// Blackbox L0 tests for page inputs and manual-edit decisions
// (contract: core:change@v1).

///|
test "PageState records caller-supplied fields" {
  let page = test_page_state(
    "modules/a",
    ["src/a.mbt"],
    ["src/core/a"],
    Some("generated"),
    Some("current"),
    Some("plan-1"),
    Some("plan-2"),
    Some("fp-1"),
    Some("fp-2"),
  )
  assert_true(page.page_id() == "modules/a", msg="page id")
  assert_true(test_paths(page.depends_on_files()) == ["src/a.mbt"], msg="files")
  assert_true(
    test_package_strings(page.depends_on_packages()) == ["src/core/a"],
    msg="packages",
  )
  assert_true(page.last_generated_hash() == Some("generated"), msg="generated")
  assert_true(page.current_content_hash() == Some("current"), msg="current")
  assert_true(page.previous_plan_hash() == Some("plan-1"), msg="prev plan")
  assert_true(page.current_plan_hash() == Some("plan-2"), msg="cur plan")
  assert_true(page.previous_fingerprint() == Some("fp-1"), msg="prev fp")
  assert_true(page.current_fingerprint() == Some("fp-2"), msg="cur fp")
}

///|
test "PageState rejects an empty page id" {
  match
    @change.PageState::make("", [], [], None, None, None, None, None, None) {
    Ok(_) => assert_true(false, msg="empty page id must be rejected")
    Err(error) =>
      assert_true(error.message().contains("page id"), msg=error.message())
  }
}

///|
test "PageState rejects an empty hash field" {
  match
    @change.PageState::make("p", [], [], Some(""), None, None, None, None, None) {
    Ok(_) => assert_true(false, msg="empty hash must be rejected")
    Err(error) =>
      assert_true(
        error.message().contains("last_generated_hash"),
        msg=error.message(),
      )
  }
}

///|
test "PageState sorts and de-duplicates dependency files" {
  let page = test_page("p", ["b.mbt", "a.mbt", "a.mbt", "B.mbt"], [])
  assert_true(
    test_paths(page.depends_on_files()) == ["B.mbt", "a.mbt", "b.mbt"],
    msg="sorted and deduplicated",
  )
}

///|
test "PageState sorts and de-duplicates dependency packages" {
  let page = test_page("p", [], ["z", "a", "z"])
  assert_true(
    test_package_strings(page.depends_on_packages()) == ["a", "z"],
    msg="sorted and deduplicated",
  )
}

///|
test "differing hashes mark a manual edit that should be preserved" {
  let page = test_page_state(
    "p",
    [],
    [],
    Some("generated"),
    Some("edited"),
    None,
    None,
    None,
    None,
  )
  assert_true(
    page.manual_edit_status() == @change.ManualEditStatus::ManualEdit,
    msg="manual edit",
  )
  let status = @change.ManualEditStatus::ManualEdit
  assert_true(
    status.disposition() == @change.PageDisposition::Preserve,
    msg="manual edit disposition",
  )
  assert_true(
    page.default_disposition() == @change.PageDisposition::Preserve,
    msg="preserve",
  )
}

///|
test "equal hashes mark a page unmodified and overwritable" {
  let page = test_page_state(
    "p",
    [],
    [],
    Some("same"),
    Some("same"),
    None,
    None,
    None,
    None,
  )
  assert_true(
    page.manual_edit_status() == @change.ManualEditStatus::Unmodified,
    msg="unmodified",
  )
  assert_true(
    page.default_disposition() == @change.PageDisposition::Overwrite,
    msg="overwrite",
  )
}

///|
test "a generated page missing on disk is not a manual edit" {
  let page = test_page_state(
    "p",
    [],
    [],
    Some("generated"),
    None,
    None,
    None,
    None,
    None,
  )
  assert_true(
    page.manual_edit_status() == @change.ManualEditStatus::Missing,
    msg="missing",
  )
  assert_true(
    page.default_disposition() == @change.PageDisposition::Overwrite,
    msg="overwrite",
  )
}

///|
test "a page without a generated hash is never generated" {
  let page = test_page_state(
    "p",
    [],
    [],
    None,
    Some("current"),
    None,
    None,
    None,
    None,
  )
  assert_true(
    page.manual_edit_status() == @change.ManualEditStatus::NeverGenerated,
    msg="never generated",
  )
  assert_true(
    page.default_disposition() == @change.PageDisposition::Overwrite,
    msg="overwrite",
  )
}

///|
test "plan changes are detected from previous and current hashes" {
  let stable = test_page_state("p", [], [], None, None, None, None, None, None)
  assert_true(!stable.plan_changed(), msg="no plan, no change")
  let appeared = test_page_state(
    "p",
    [],
    [],
    None,
    None,
    None,
    Some("plan"),
    None,
    None,
  )
  assert_true(appeared.plan_changed(), msg="plan appeared")
  let same = test_page_state(
    "p",
    [],
    [],
    None,
    None,
    Some("plan"),
    Some("plan"),
    None,
    None,
  )
  assert_true(!same.plan_changed(), msg="equal plan")
  let changed = test_page_state(
    "p",
    [],
    [],
    None,
    None,
    Some("plan-1"),
    Some("plan-2"),
    None,
    None,
  )
  assert_true(changed.plan_changed(), msg="different plan")
}

///|
test "fingerprint changes are detected from previous and current hashes" {
  let stable = test_page_state(
    "p",
    [],
    [],
    None,
    None,
    None,
    None,
    Some("fp"),
    Some("fp"),
  )
  assert_true(!stable.fingerprint_changed(), msg="equal fingerprint")
  let changed = test_page_state(
    "p",
    [],
    [],
    None,
    None,
    None,
    None,
    Some("fp-1"),
    Some("fp-2"),
  )
  assert_true(changed.fingerprint_changed(), msg="different fingerprint")
  let removed = test_page_state(
    "p",
    [],
    [],
    None,
    None,
    None,
    None,
    Some("fp"),
    None,
  )
  assert_true(removed.fingerprint_changed(), msg="fingerprint removed")
}

///|
test "dependency order does not affect page state equality" {
  let first = test_page("p", ["b", "a"], ["z", "a"])
  let second = test_page("p", ["a", "b"], ["a", "z"])
  assert_true(first == second, msg="normalised page state")
}
