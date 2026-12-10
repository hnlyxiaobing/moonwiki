///|
/// Embedding SPI DTOs and the `EmbeddingProvider` extension boundary
/// (architecture §5.4). Vector dimension, when unknown, is expressed as `None`
/// rather than fabricated; `usage` and `usage_estimated` are always present.

// ---------------------------------------------------------------------------
// Capabilities / item / batch
// ---------------------------------------------------------------------------

///|
/// Declared limits of an embedding provider. Plain data with no invariants.
#derive(Eq, Debug)
pub(all) struct EmbeddingCapabilities {
  max_batch_size : Int32
  max_dimensions : Int32
  supports_normalization : Bool
}

///|
/// One normalized content item in an embedding batch. Content is trimmed on
/// construction and must be non-empty.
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
/// The normalized (trimmed) content.
pub fn EmbeddingItem::content(self : EmbeddingItem) -> String {
  self.content
}

///|
/// A batch embedding request. `dimensions` is optional: `None` means "use the
/// model default"; when set it must be >= 1. The batch may be empty at
/// construction time, but `embed` rejects an empty batch with `EmptyBatch`.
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
/// Deterministic normalized fingerprint of the batch (no clock, no randomness),
/// used by Replay to match by the full request.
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

// ---------------------------------------------------------------------------
// Vector / response
// ---------------------------------------------------------------------------

///|
/// One embedding vector. `dimension` is `None` when the dimension is unknown
/// (never fabricated as 0); when present it must equal `values.length()`.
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
/// Read-only view of the vector values.
pub fn EmbeddingVector::values(self : EmbeddingVector) -> ArrayView[Double] {
  self.values.clamped_view()
}

///|
/// Known dimension, or `None` when unknown.
pub fn EmbeddingVector::dimension(self : EmbeddingVector) -> Int32? {
  self.dimension
}

///|
/// A batch embedding response. `vectors` length matches the request item count;
/// all vectors with a known dimension must agree. `usage` and `usage_estimated`
/// are always present.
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
/// All known dimensions must be equal; vectors with unknown dimension are
/// ignored for this check (explicitly unknown, not a mismatch).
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

// ---------------------------------------------------------------------------
// EmbeddingProvider trait
// ---------------------------------------------------------------------------

///|
/// The embedding extension boundary. No retry method and no hidden retry policy.
/// `embed` checks the cancellation token and returns `Err(Cancelled)` instead
/// of a fabricated response.
///
/// Declared `pub(open)` (api:spi@v2) so downstream `platform/**` adapters can
/// implement it: a plain `pub trait` is readonly and rejects cross-package
/// `impl` with `[4145]`. The method set and semantics are unchanged.
pub(open) trait EmbeddingProvider {
  /// Declared capabilities of this provider/model.
  fn capabilities(Self) -> EmbeddingCapabilities
  /// Embed one batch. An empty batch is `Err(EmptyBatch)`; expected failures
  /// are `Err`, never a silent empty success. Generic over the token type
  /// because MoonBit traits are not first-class types.
  fn[T : CancellationToken] embed(Self, batch : EmbeddingBatch, cancel : T) -> Result[
    EmbeddingResponse,
    SpiError,
  ]
}
