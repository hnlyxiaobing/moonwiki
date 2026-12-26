///|
pub struct RecordingModelProvider {
  caps : ModelCapabilities
  scripted : Array[ModelResponse]
  cursor : Array[Int32]
  recorded : Array[ModelRequest]
}

///|
pub fn RecordingModelProvider::make(
  caps : ModelCapabilities,
  scripted : Array[ModelResponse],
) -> RecordingModelProvider {
  RecordingModelProvider::{ caps, scripted, cursor: [0], recorded: [], }
}

///|
pub fn RecordingModelProvider::recorded_count(
  self : RecordingModelProvider,
) -> Int32 {
  self.recorded.length()
}

///|
pub fn RecordingModelProvider::recorded_requests(
  self : RecordingModelProvider,
) -> ArrayView[ModelRequest] {
  self.recorded.clamped_view()
}

///|
pub fn RecordingModelProvider::scripted_remaining(
  self : RecordingModelProvider,
) -> Int32 {
  let remaining = self.scripted.length() - self.cursor[0]
  if remaining < 0 {
    0
  } else {
    remaining
  }
}

///|
pub fn RecordingModelProvider::capabilities(
  self : RecordingModelProvider,
) -> ModelCapabilities {
  self.caps
}

///|
pub impl ModelProvider for RecordingModelProvider with fn capabilities(
  self : RecordingModelProvider,
) -> ModelCapabilities {
  RecordingModelProvider::capabilities(self)
}

///|
pub fn[T : CancellationToken] RecordingModelProvider::complete(
  self : RecordingModelProvider,
  request : ModelRequest,
  cancel : T,
) -> Result[ModelResponse, SpiError] {
  if cancel.is_cancelled() {
    return Err(Cancelled)
  }
  self.recorded.push(request)
  if self.cursor[0] >= self.scripted.length() {
    return Err(ScriptExhausted("no scripted model response remaining"))
  }
  let response = self.scripted[self.cursor[0]]
  self.cursor[0] = self.cursor[0] + 1
  Ok(response)
}

///|
pub impl ModelProvider for RecordingModelProvider with fn[T : CancellationToken] complete(
  self : RecordingModelProvider,
  request : ModelRequest,
  cancel : T,
) -> Result[ModelResponse, SpiError] {
  RecordingModelProvider::complete(self, request, cancel)
}

///|
pub struct ReplayModelProvider {
  caps : ModelCapabilities
  keys : Array[String]
  responses : Array[ModelResponse]
  consumed : Array[Bool]
}

///|
pub fn ReplayModelProvider::make(
  caps : ModelCapabilities,
) -> ReplayModelProvider {
  ReplayModelProvider::{ caps, keys: [], responses: [], consumed: [], }
}

///|
pub fn ReplayModelProvider::add(
  self : ReplayModelProvider,
  key : String,
  response : ModelResponse,
) -> Unit {
  self.keys.push(key)
  self.responses.push(response)
  self.consumed.push(false)
}

///|
pub fn ReplayModelProvider::entry_count(self : ReplayModelProvider) -> Int32 {
  self.keys.length()
}

///|
pub fn ReplayModelProvider::capabilities(
  self : ReplayModelProvider,
) -> ModelCapabilities {
  self.caps
}

///|
pub impl ModelProvider for ReplayModelProvider with fn capabilities(
  self : ReplayModelProvider,
) -> ModelCapabilities {
  ReplayModelProvider::capabilities(self)
}

///|
pub fn[T : CancellationToken] ReplayModelProvider::complete(
  self : ReplayModelProvider,
  request : ModelRequest,
  cancel : T,
) -> Result[ModelResponse, SpiError] {
  if cancel.is_cancelled() {
    return Err(Cancelled)
  }
  let mut idx = find_index(self, request.request_id())
  if idx < 0 {
    idx = find_index(self, request.fingerprint())
  }
  if idx < 0 {
    return Err(ReplayMiss(request.request_id()))
  }
  if self.consumed[idx] {
    return Err(ReplayConsumed(request.request_id()))
  }
  self.consumed[idx] = true
  Ok(self.responses[idx])
}

///|
pub impl ModelProvider for ReplayModelProvider with fn[T : CancellationToken] complete(
  self : ReplayModelProvider,
  request : ModelRequest,
  cancel : T,
) -> Result[ModelResponse, SpiError] {
  ReplayModelProvider::complete(self, request, cancel)
}

///|
fn find_index(self : ReplayModelProvider, key : String) -> Int32 {
  let mut i = 0
  while i < self.keys.length() {
    if self.keys[i] == key {
      return i
    }
    i = i + 1
  }
  -1
}
