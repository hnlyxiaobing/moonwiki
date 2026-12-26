///|
#derive(Eq, Debug)
pub(all) struct EmbeddingCapabilities {
  max_batch_size : Int32
  max_dimensions : Int32
  supports_normalization : Bool
}

///|
#derive(Eq, Debug)
pub struct EmbeddingItem {
  content : String
}

///|
pub fn EmbeddingItem::make(content : String) -> Result[EmbeddingItem, SpiError] {
  let normalized = content.trim().to_owned()
  if normalized.length() == 0 {
    return Err(InvalidArgument("embedding item content is empty"))
  }
  Ok(EmbeddingItem::{ content: normalized, })
}

///|
pub fn EmbeddingItem::content(self : EmbeddingItem) -> String {
  self.content
}

///|
#derive(Eq, Debug)
pub struct EmbeddingBatch {
  request_id : String
  model : String
  revision : String?
  dimensions : Int32?
  items : Array[EmbeddingItem]
}

///|
pub fn EmbeddingBatch::make(
  request_id : String,
  model : String,
  revision : String?,
  dimensions : Int32?,
  items : Array[EmbeddingItem],
) -> Result[EmbeddingBatch, SpiError] {
  if request_id.length() == 0 {
    return Err(InvalidArgument("request_id is empty"))
  }
  if model.length() == 0 {
    return Err(InvalidArgument("model is empty"))
  }
  match dimensions {
    Some(d) =>
      if d < 1 {
        return Err(InvalidArgument("dimensions must be >= 1"))
      }
    None => ()
  }
  Ok(EmbeddingBatch::{ request_id, model, revision, dimensions, items, })
}

///|
pub fn EmbeddingBatch::request_id(self : EmbeddingBatch) -> String {
  self.request_id
}

///|
pub fn EmbeddingBatch::model(self : EmbeddingBatch) -> String {
  self.model
}

///|
pub fn EmbeddingBatch::revision(self : EmbeddingBatch) -> String? {
  self.revision
}

///|
pub fn EmbeddingBatch::dimensions(self : EmbeddingBatch) -> Int32? {
  self.dimensions
}

///|
pub fn EmbeddingBatch::items(self : EmbeddingBatch) -> ArrayView[EmbeddingItem] {
  self.items.clamped_view()
}

///|
pub fn EmbeddingBatch::item_count(self : EmbeddingBatch) -> Int32 {
  self.items.length()
}

///|
pub fn EmbeddingBatch::fingerprint(self : EmbeddingBatch) -> String {
  let mut out = "m=" + self.model
  out = out + "|r=" + opt_s(self.revision)
  let d_str = match self.dimensions {
    Some(d) => d.to_string()
    None => ""
  }
  out = out + "|d=" + d_str
  let mut i = 0
  while i < self.items.length() {
    out = out + "|c=" + self.items[i].content()
    i = i + 1
  }
  out
}

///|
#derive(Eq, Debug)
pub struct EmbeddingVector {
  values : Array[Double]
  dimension : Int32?
}

///|
pub fn EmbeddingVector::make(
  values : Array[Double],
  dimension : Int32?,
) -> Result[EmbeddingVector, SpiError] {
  match dimension {
    Some(d) =>
      if d != values.length() {
        return Err(
          DimensionMismatch(
            "vector dimension " +
            d.to_string() +
            " != values length " +
            values.length().to_string(),
          ),
        )
      }
    None => ()
  }
  Ok(EmbeddingVector::{ values, dimension, })
}

///|
pub fn EmbeddingVector::values(self : EmbeddingVector) -> ArrayView[Double] {
  self.values.clamped_view()
}

///|
pub fn EmbeddingVector::dimension(self : EmbeddingVector) -> Int32? {
  self.dimension
}

///|
#derive(Eq, Debug)
pub struct EmbeddingResponse {
  request_id : String
  model : String
  vectors : Array[EmbeddingVector]
  usage : Usage
  usage_estimated : Bool
}

///|
pub fn EmbeddingResponse::make(
  request_id : String,
  model : String,
  vectors : Array[EmbeddingVector],
  usage : Usage,
  usage_estimated : Bool,
) -> Result[EmbeddingResponse, SpiError] {
  if request_id.length() == 0 {
    return Err(InvalidArgument("request_id is empty"))
  }
  if model.length() == 0 {
    return Err(InvalidArgument("model is empty"))
  }
  match known_dimensions(vectors) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  Ok(EmbeddingResponse::{ request_id, model, vectors, usage, usage_estimated, })
}

///|
pub fn EmbeddingResponse::request_id(self : EmbeddingResponse) -> String {
  self.request_id
}

///|
pub fn EmbeddingResponse::model(self : EmbeddingResponse) -> String {
  self.model
}

///|
pub fn EmbeddingResponse::vectors(
  self : EmbeddingResponse,
) -> ArrayView[EmbeddingVector] {
  self.vectors.clamped_view()
}

///|
pub fn EmbeddingResponse::usage(self : EmbeddingResponse) -> Usage {
  self.usage
}

///|
pub fn EmbeddingResponse::usage_estimated(self : EmbeddingResponse) -> Bool {
  self.usage_estimated
}

///|
fn known_dimensions(vectors : Array[EmbeddingVector]) -> Result[Unit, SpiError] {
  let mut seen : Int32? = None
  let mut i = 0
  while i < vectors.length() {
    match vectors[i].dimension() {
      Some(d) =>
        match seen {
          None => seen = Some(d)
          Some(s) =>
            if s != d {
              return Err(
                DimensionMismatch("vectors have inconsistent known dimensions"),
              )
            }
        }
      None => ()
    }
    i = i + 1
  }
  Ok(())
}

///|
fn opt_s(s : String?) -> String {
  match s {
    Some(x) => x
    None => ""
  }
}

///|
pub(open) trait EmbeddingProvider {
  fn capabilities(Self) -> EmbeddingCapabilities
  fn[T : CancellationToken] embed(Self, batch : EmbeddingBatch, cancel : T) -> Result[
    EmbeddingResponse,
    SpiError,
  ]
}
