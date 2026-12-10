///|
/// Default Reciprocal Rank Fusion constant (`k = 60`), the value from the
/// original RRF paper.
pub const DEFAULT_RRF_K : Int32 = 60

///|
/// One fused document identifier with its reciprocal-rank score.
///
/// Results are sorted by descending score; equal scores are ordered by `id`
/// ascending, so the output is total and reproducible.
#derive(Eq, Debug)
pub struct FusedResult {
  id : String
  score : Double
}

///|
/// The fused document identifier.
pub fn FusedResult::id(self : FusedResult) -> String {
  self.id
}

///|
/// The reciprocal-rank fusion score (strictly positive).
pub fn FusedResult::score(self : FusedResult) -> Double {
  self.score
}

///|
/// Fuse ranked identifier lists with Reciprocal Rank Fusion.
///
/// Each ranking is an already-ordered list of document ids (the caller supplies
/// BM25 and, optionally, vector rankings; this package never computes
/// embeddings). For a document at 1-based rank `r` in a list, the contribution
/// is `1 / (k + r)`; contributions of the same id across lists are summed.
///
/// Duplicate ids inside one list are deterministic: the first occurrence keeps
/// its rank and later occurrences in the same list contribute nothing.
/// Negative `k` is clamped to `0` so every denominator stays positive; `k = 0`
/// degenerates to pure reciprocal rank. An empty input yields an empty array.
/// The function never panics.
pub fn fuse(rankings : Array[Array[String]], k : Int32) -> Array[FusedResult] {
  let effective_k = if k < 0 { 0 } else { k }
  let scores : @hashmap.HashMap[String, Double] = @hashmap.HashMap([])
  for ranking in rankings {
    let seen : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
    let mut rank = 0
    for id in ranking {
      if seen.contains(id) {
        continue
      }
      seen.set(id, ())
      rank = rank + 1
      let contribution = 1.0 / (effective_k.to_double() + rank.to_double())
      match scores.get(id) {
        Some(existing) => scores.set(id, existing + contribution)
        None => scores.set(id, contribution)
      }
    }
  }
  let out : Array[FusedResult] = []
  for (id, score) in scores.iter() {
    out.push(FusedResult::{ id, score, })
  }
  out.sort_by(fn(a, b) {
    if a.score() > b.score() {
      -1
    } else if a.score() < b.score() {
      1
    } else {
      a.id().lexical_compare(b.id())
    }
  })
  out
}

///|
/// Fuse ranked identifier lists with the documented default `DEFAULT_RRF_K`
/// (`60`); equivalent to `fuse(rankings, DEFAULT_RRF_K)`.
pub fn fuse_default(rankings : Array[Array[String]]) -> Array[FusedResult] {
  fuse(rankings, DEFAULT_RRF_K)
}
