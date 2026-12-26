///|
pub const DEFAULT_RRF_K : Int32 = 60

///|
#derive(Eq, Debug)
pub struct FusedResult {
  id : String
  score : Double
}

///|
pub fn FusedResult::id(self : FusedResult) -> String {
  self.id
}

///|
pub fn FusedResult::score(self : FusedResult) -> Double {
  self.score
}

///|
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
pub fn fuse_default(rankings : Array[Array[String]]) -> Array[FusedResult] {
  fuse(rankings, DEFAULT_RRF_K)
}
