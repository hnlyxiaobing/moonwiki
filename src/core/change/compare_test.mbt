// Blackbox L0 tests for snapshot manifest comparison (contract: core:change@v1).

///|
test "compare classifies added, removed and modified paths" {
  let previous = test_snapshot("old", [
    test_entry("a.mbt", "h-a"),
    test_entry("b.mbt", "h-b"),
    test_entry("c.mbt", "h-c"),
  ])
  let current = test_snapshot("new", [
    test_entry("a.mbt", "h-a"),
    test_entry("b.mbt", "h-b2"),
    test_entry("d.mbt", "h-d"),
  ])
  let changes = @change.compare_snapshots(previous, current)
  assert_true(test_paths(changes.added()) == ["d.mbt"], msg="added d")
  assert_true(test_paths(changes.removed()) == ["c.mbt"], msg="removed c")
  assert_true(test_paths(changes.modified()) == ["b.mbt"], msg="modified b")
}

///|
test "same content at a different path is not a modification" {
  let previous = test_snapshot("old", [
    test_entry("old/name.mbt", "same"),
    test_entry("keep.mbt", "keep"),
  ])
  let current = test_snapshot("new", [
    test_entry("new/name.mbt", "same"),
    test_entry("keep.mbt", "keep"),
  ])
  let changes = @change.compare_snapshots(previous, current)
  assert_true(changes.added_count() == 1, msg="one added")
  assert_true(changes.removed_count() == 1, msg="one removed")
  assert_true(changes.modified_count() == 0, msg="no modified")
}

///|
test "equal snapshots yield an empty change set" {
  let snapshot = test_snapshot("same", [
    test_entry("a.mbt", "h-a"),
    test_entry("b.mbt", "h-b"),
  ])
  let changes = @change.compare_snapshots(snapshot, snapshot)
  assert_true(changes.is_empty(), msg="empty change set")
}

///|
test "an empty previous snapshot makes every path added and sorted" {
  let previous = test_snapshot("old", [])
  let current = test_snapshot("new", [
    test_entry("z.mbt", "h-z"),
    test_entry("A.mbt", "h-A"),
    test_entry("a.mbt", "h-a"),
  ])
  let changes = @change.compare_snapshots(previous, current)
  assert_true(
    test_paths(changes.added()) == ["A.mbt", "a.mbt", "z.mbt"],
    msg="sorted additions",
  )
  assert_true(changes.removed_count() == 0, msg="no removals")
  assert_true(changes.modified_count() == 0, msg="no modifications")
}

///|
test "an empty current snapshot makes every path removed" {
  let previous = test_snapshot("old", [
    test_entry("b.mbt", "h-b"),
    test_entry("a.mbt", "h-a"),
  ])
  let current = test_snapshot("new", [])
  let changes = @change.compare_snapshots(previous, current)
  assert_true(
    test_paths(changes.removed()) == ["a.mbt", "b.mbt"],
    msg="sorted removals",
  )
  assert_true(changes.added_count() == 0, msg="no additions")
  assert_true(changes.modified_count() == 0, msg="no modifications")
}

///|
test "two empty snapshots yield an empty change set" {
  let changes = @change.compare_snapshots(
    test_snapshot("old", []),
    test_snapshot("new", []),
  )
  assert_true(changes.is_empty(), msg="empty")
  assert_true(changes.changed_paths().length() == 0, msg="no changed paths")
}

///|
test "changed_paths is the sorted union of all categories" {
  let previous = test_snapshot("old", [
    test_entry("removed.mbt", "h-old"),
    test_entry("modified.mbt", "h-1"),
    test_entry("keep.mbt", "h-keep"),
  ])
  let current = test_snapshot("new", [
    test_entry("added.mbt", "h-add"),
    test_entry("modified.mbt", "h-2"),
    test_entry("keep.mbt", "h-keep"),
  ])
  let changes = @change.compare_snapshots(previous, current)
  let paths : Array[String] = []
  for path in changes.changed_paths() {
    paths.push(path.to_string())
  }
  assert_true(
    paths == ["added.mbt", "modified.mbt", "removed.mbt"],
    msg="sorted union",
  )
}

///|
test "repeated comparison of equal input yields equal change sets" {
  let previous = test_snapshot("old", [
    test_entry("a.mbt", "h-1"),
    test_entry("b.mbt", "h-2"),
  ])
  let current = test_snapshot("new", [
    test_entry("a.mbt", "h-9"),
    test_entry("c.mbt", "h-3"),
  ])
  let first = @change.compare_snapshots(previous, current)
  let second = @change.compare_snapshots(previous, current)
  assert_true(first == second, msg="deterministic comparison")
}
