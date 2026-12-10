// Blackbox L0 tests for Reciprocal Rank Fusion (segment 2 of core:retrieval,
// frozen as core:retrieval@v1).

///|
test "fuse with no rankings returns nothing" {
  let results = @retrieval.fuse([], 60)
  assert_true(results.length() == 0, msg="empty input")
}

///|
test "fuse with empty inner rankings returns nothing" {
  let results = @retrieval.fuse([[], []], 60)
  assert_true(results.length() == 0, msg="empty lists")
}

///|
test "fuse single ranking preserves its order" {
  let results = @retrieval.fuse([["b", "a", "c"]], 60)
  assert_true(join_fused_ids(results) == "b|a|c", msg=join_fused_ids(results))
}

///|
test "fuse two rankings orders by summed reciprocal rank" {
  let results = @retrieval.fuse([["a", "b"], ["b", "c"]], 60)
  assert_true(join_fused_ids(results) == "b|a|c", msg=join_fused_ids(results))
}

///|
test "fuse default k equals the documented constant" {
  let rankings : Array[Array[String]] = [["a", "b"], ["b", "c"]]
  let explicit = @retrieval.fuse(rankings, 60)
  let defaulted = @retrieval.fuse_default(rankings)
  assert_true(defaulted == explicit, msg="default k is 60")
}

///|
test "fuse k parameter changes scores but not single-list order" {
  let rankings : Array[Array[String]] = [["a", "b"]]
  let sharp = @retrieval.fuse(rankings, 0)
  let smooth = @retrieval.fuse(rankings, 60)
  assert_true(join_fused_ids(sharp) == "a|b", msg=join_fused_ids(sharp))
  assert_true(join_fused_ids(smooth) == "a|b", msg=join_fused_ids(smooth))
  assert_true(sharp[0].score() > smooth[0].score(), msg="k dampens scores")
  assert_true(approx_equal(sharp[0].score(), 1.0), msg="rank one with k=0")
  assert_true(approx_equal(smooth[0].score(), 1.0 / 61.0), msg="rank one k=60")
}

///|
test "fuse negative k is clamped to zero" {
  let rankings : Array[Array[String]] = [["a", "b"]]
  let clamped = @retrieval.fuse(rankings, -10)
  let zero = @retrieval.fuse(rankings, 0)
  assert_true(clamped == zero, msg="negative k behaves like zero")
  assert_true(approx_equal(clamped[0].score(), 1.0), msg="rank one score")
}

///|
test "fuse duplicate ids inside one list keep the first rank" {
  let results = @retrieval.fuse([["a", "a", "b"]], 60)
  assert_true(join_fused_ids(results) == "a|b", msg=join_fused_ids(results))
  assert_true(approx_equal(results[0].score(), 1.0 / 61.0), msg="a at rank 1")
  assert_true(approx_equal(results[1].score(), 1.0 / 62.0), msg="b at rank 2")
}

///|
test "fuse sums the same id across lists" {
  let results = @retrieval.fuse([["a", "b"], ["a", "c"]], 60)
  assert_true(results.length() == 3, msg="three documents")
  assert_true(results[0].id() == "a", msg="shared id first")
  assert_true(
    approx_equal(results[0].score(), 2.0 / 61.0),
    msg="two rank-one contributions",
  )
}

///|
test "fuse breaks score ties by id ascending" {
  let results = @retrieval.fuse([["b", "a"], ["a", "b"]], 60)
  assert_true(join_fused_ids(results) == "a|b", msg=join_fused_ids(results))
  assert_true(
    approx_equal(results[0].score(), results[1].score()),
    msg="symmetric lists tie",
  )
}

///|
test "fuse is deterministic" {
  let rankings : Array[Array[String]] = [["a", "b", "c"], ["c", "a"]]
  let first = @retrieval.fuse(rankings, 60)
  let second = @retrieval.fuse(rankings, 60)
  assert_true(first == second, msg="same input yields equal results")
}

///|
test "fuse ignores empty lists when numbering ranks" {
  let with_empty = @retrieval.fuse([["a"], []], 60)
  let without_empty = @retrieval.fuse([["a"]], 60)
  assert_true(with_empty == without_empty, msg="empty lists do not shift ranks")
}
