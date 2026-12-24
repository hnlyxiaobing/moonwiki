// Blackbox unit tests for qrels relevance metrics (ADR-044).

///|
fn approx_eq(actual : Double, expected : Double) -> Bool {
  let diff = if actual > expected {
    actual - expected
  } else {
    expected - actual
  }
  diff < 0.000001
}

///|
fn qrels_chunk(path : String, start : Int32, end : Int32) -> @retrieval.Chunk {
  match
    @retrieval.Chunk::make(
      fixture_path(path),
      start,
      end,
      "moonbit",
      @model.FileKind::Source,
      [],
      "sha256:qrels",
      "fn body() -> Int { 1 }",
    ) {
    Ok(c) => c
    Err(e) => abort("qrels chunk fixture failed: " + e.message())
  }
}

///|
test "recall_at_k deduplicates ranked paths and respects K cutoff" {
  let ranked = ["src/a.mbt", "src/a.mbt", "src/b.mbt", "src/c.mbt"]
  let relevant = ["src/a.mbt", "src/c.mbt", "src/d.mbt", "src/d.mbt"]
  assert_true(approx_eq(@retrieval.recall_at_k(ranked, relevant, 1), 1.0 / 3.0))
  assert_true(approx_eq(@retrieval.recall_at_k(ranked, relevant, 2), 1.0 / 3.0))
  assert_true(approx_eq(@retrieval.recall_at_k(ranked, relevant, 4), 2.0 / 3.0))
  assert_true(
    approx_eq(@retrieval.recall_at_k(ranked, relevant, 10), 2.0 / 3.0),
  )
}

///|
test "recall_at_k boundary inputs return zero without dividing by zero" {
  assert_true(@retrieval.recall_at_k(["a"], ["a"], 0) == 0.0)
  assert_true(@retrieval.recall_at_k(["a"], ["a"], -2) == 0.0)
  assert_true(@retrieval.recall_at_k(["a"], [], 5) == 0.0)
  assert_true(@retrieval.recall_at_k([], ["a"], 5) == 0.0)
}

///|
test "reciprocal_rank_at_k uses first hit after deduplication within K" {
  let ranked = ["x.mbt", "x.mbt", "y.mbt", "z.mbt"]
  assert_true(
    approx_eq(@retrieval.reciprocal_rank_at_k(ranked, ["y.mbt"], 3), 1.0 / 2.0),
  )
  assert_true(
    approx_eq(@retrieval.reciprocal_rank_at_k(ranked, ["y.mbt"], 2), 1.0 / 2.0),
  )
  assert_true(@retrieval.reciprocal_rank_at_k(ranked, ["y.mbt"], 1) == 0.0)
  assert_true(@retrieval.reciprocal_rank_at_k(ranked, ["y.mbt"], 0) == 0.0)
  assert_true(
    approx_eq(@retrieval.reciprocal_rank_at_k(ranked, ["x.mbt"], 1), 1.0),
  )
}

///|
test "chunk_matches_span handles path-only, overlap, and path separators" {
  let span_only = @retrieval.RelevantSpan::make("src/core/a.mbt")
  assert_true(
    @retrieval.chunk_matches_span("src/core/a.mbt", 50, 90, span_only),
  )
  assert_false(
    @retrieval.chunk_matches_span("src/core/ab.mbt", 50, 90, span_only),
  )

  let span_range = @retrieval.RelevantSpan::make(
    "src\\core\\a.mbt",
    start_line=20,
    end_line=30,
  )
  assert_true(
    @retrieval.chunk_matches_span("src/core/a.mbt", 1, 25, span_range),
  )
  assert_true(
    @retrieval.chunk_matches_span("src/core/a.mbt", 20, 30, span_range),
  )
  assert_true(
    @retrieval.chunk_matches_span("src/core/a.mbt", 28, 60, span_range),
  )
  assert_false(
    @retrieval.chunk_matches_span("src/core/a.mbt", 1, 19, span_range),
  )
  assert_false(
    @retrieval.chunk_matches_span("src/core/a.mbt", 31, 40, span_range),
  )

  // Non-positive target bounds degrade to path-only matching.
  let bad_bound = @retrieval.RelevantSpan::make(
    "src/core/a.mbt",
    start_line=0,
    end_line=10,
  )
  assert_true(
    @retrieval.chunk_matches_span("src/core/a.mbt", 99, 120, bad_bound),
  )
}

///|
test "span_hit_at_k and ranked_paths_of_chunks project chunks as documented" {
  let chunks = [
    qrels_chunk("src/a.mbt", 1, 100),
    qrels_chunk("src/a.mbt", 101, 200),
    qrels_chunk("src/b.mbt", 1, 50),
  ]
  let paths = @retrieval.ranked_paths_of_chunks(chunks)
  assert_eq(paths, ["src/a.mbt", "src/b.mbt"])
  let target = @retrieval.RelevantSpan::make(
    "src/a.mbt",
    start_line=150,
    end_line=160,
  )
  // File-level top-1 finds src/a.mbt, but the specific span only appears at rank 2.
  assert_true(@retrieval.recall_at_k(paths, ["src/a.mbt"], 1) == 1.0)
  assert_false(@retrieval.span_hit_at_k(chunks, target, 1))
  assert_true(@retrieval.span_hit_at_k(chunks, target, 2))
  assert_false(@retrieval.span_hit_at_k(chunks, target, 0))
}

///|
test "average computes mean and handles empty slice" {
  assert_true(approx_eq(@retrieval.average([0.5, 1.0, 0.0]), 0.5))
  assert_true(@retrieval.average([]) == 0.0)
}
