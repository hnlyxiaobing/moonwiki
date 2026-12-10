///|
/// Model SPI DTOs and the `ModelProvider` extension boundary (architecture §5.4).
/// Providers never retry: a failed `complete` is reported as `Err`, and the
/// caller (budget / app layer) decides whether to reserve another attempt.

// ---------------------------------------------------------------------------
// Message
// ---------------------------------------------------------------------------

///|
/// The role of a chat message.
#derive(Eq, Debug)
pub(all) enum MessageRole {
  System
  User
  Assistant
  Tool
}

///|
pub fn MessageRole::to_string(self : MessageRole) -> String {
  match self {
    System => "system"
    User => "user"
    Assistant => "assistant"
    Tool => "tool"
  }
}

///|
/// A single chat message. `content` must be non-empty.
#derive(Eq, Debug)
pub struct Message {
  role : MessageRole
  content : String
  name : String?
}

///|
pub fn Message::make(
  role : MessageRole,
  content : String,
  name : String?,
) -> Result[Message, SpiError] {
  if content.length() == 0 {
    return Err(InvalidArgument("message content is empty"))
  }
  Ok(Message::{ role, content, name, })
}

///|
pub fn Message::role(self : Message) -> MessageRole {
  self.role
}

///|
pub fn Message::content(self : Message) -> String {
  self.content
}

///|
pub fn Message::name(self : Message) -> String? {
  self.name
}

// ---------------------------------------------------------------------------
// Usage / finish reason / capabilities
// ---------------------------------------------------------------------------

///|
/// Token usage reported by a model or embedding call. All counts are >= 0.
#derive(Eq, Debug)
pub struct Usage {
  input_tokens : Int32
  output_tokens : Int32
  total_tokens : Int32
}

///|
pub fn Usage::make(
  input_tokens : Int32,
  output_tokens : Int32,
  total_tokens : Int32,
) -> Result[Usage, SpiError] {
  if input_tokens < 0 {
    return Err(InvalidArgument("input_tokens must be >= 0"))
  }
  if output_tokens < 0 {
    return Err(InvalidArgument("output_tokens must be >= 0"))
  }
  if total_tokens < 0 {
    return Err(InvalidArgument("total_tokens must be >= 0"))
  }
  Ok(Usage::{ input_tokens, output_tokens, total_tokens, })
}

///|
pub fn Usage::input_tokens(self : Usage) -> Int32 {
  self.input_tokens
}

///|
pub fn Usage::output_tokens(self : Usage) -> Int32 {
  self.output_tokens
}

///|
pub fn Usage::total_tokens(self : Usage) -> Int32 {
  self.total_tokens
}

///|
/// Why a model completion ended.
#derive(Eq, Debug)
pub(all) enum FinishReason {
  Stop
  Length
  ContentFilter
  ToolCalls
  Other(String)
}

///|
pub fn FinishReason::to_string(self : FinishReason) -> String {
  match self {
    Stop => "stop"
    Length => "length"
    ContentFilter => "content_filter"
    ToolCalls => "tool_calls"
    Other(s) => "other:" + s
  }
}

///|
/// Declared limits of a model provider. Plain data with no invariants.
#derive(Eq, Debug)
pub(all) struct ModelCapabilities {
  max_input_tokens : Int32
  max_output_tokens : Int32
  context_window : Int32
  supports_tools : Bool
  supports_structured_output : Bool
}

// ---------------------------------------------------------------------------
// ModelRequest / ModelResponse
// ---------------------------------------------------------------------------

///|
/// A complete model completion request. Carries everything needed to reproduce
/// the call offline (Recording/Replay): request id, model/revision, schema,
/// language, temperature, max output tokens and the full message list.
#derive(Eq, Debug)
pub struct ModelRequest {
  request_id : String
  model : String
  revision : String?
  schema : String?
  language : String?
  temperature : Double?
  max_output_tokens : Int32?
  messages : Array[Message]
}

///|
pub fn ModelRequest::make(
  request_id : String,
  model : String,
  revision : String?,
  schema : String?,
  language : String?,
  temperature : Double?,
  max_output_tokens : Int32?,
  messages : Array[Message],
) -> Result[ModelRequest, SpiError] {
  if request_id.length() == 0 {
    return Err(InvalidArgument("request_id is empty"))
  }
  if model.length() == 0 {
    return Err(InvalidArgument("model is empty"))
  }
  if messages.length() == 0 {
    return Err(InvalidArgument("messages is empty"))
  }
  match temperature {
    Some(t) =>
      if t < 0.0 || t > 2.0 {
        return Err(InvalidArgument("temperature must be in [0.0, 2.0]"))
      }
    None => ()
  }
  match max_output_tokens {
    Some(m) =>
      if m < 0 {
        return Err(InvalidArgument("max_output_tokens must be >= 0"))
      }
    None => ()
  }
  Ok(ModelRequest::{
    request_id,
    model,
    revision,
    schema,
    language,
    temperature,
    max_output_tokens,
    messages,
  })
}

///|
pub fn ModelRequest::request_id(self : ModelRequest) -> String {
  self.request_id
}

///|
pub fn ModelRequest::model(self : ModelRequest) -> String {
  self.model
}

///|
pub fn ModelRequest::revision(self : ModelRequest) -> String? {
  self.revision
}

///|
pub fn ModelRequest::schema(self : ModelRequest) -> String? {
  self.schema
}

///|
pub fn ModelRequest::language(self : ModelRequest) -> String? {
  self.language
}

///|
pub fn ModelRequest::temperature(self : ModelRequest) -> Double? {
  self.temperature
}

///|
pub fn ModelRequest::max_output_tokens(self : ModelRequest) -> Int32? {
  self.max_output_tokens
}

///|
pub fn ModelRequest::messages(self : ModelRequest) -> ArrayView[Message] {
  self.messages.clamped_view()
}

///|
/// A deterministic, normalized fingerprint of the request (no clock, no
/// randomness). Used by Replay to match a recorded response by the full
/// normalized request when request-id matching is not desired.
pub fn ModelRequest::fingerprint(self : ModelRequest) -> String {
  let mut out = "m=" + self.model
  out = out + "|r=" + opt(self.revision)
  out = out + "|s=" + opt(self.schema)
  out = out + "|l=" + opt(self.language)
  let t_str = match self.temperature {
    Some(t) => t.to_string()
    None => ""
  }
  out = out + "|t=" + t_str
  let mt_str = match self.max_output_tokens {
    Some(m) => m.to_string()
    None => ""
  }
  out = out + "|mt=" + mt_str
  let mut i = 0
  while i < self.messages.length() {
    let msg = self.messages[i]
    out = out +
      "|" +
      msg.role().to_string() +
      ":" +
      msg.content() +
      ":n=" +
      opt(msg.name())
    i = i + 1
  }
  out
}

///|
/// A model completion response. `usage` and `usage_estimated` are always present
/// (never dropped); an empty text with `Length` is a valid response, never an
/// empty success fabricated on error.
#derive(Eq, Debug)
pub struct ModelResponse {
  text : String
  finish_reason : FinishReason
  usage : Usage
  usage_estimated : Bool
}

///|
pub fn ModelResponse::make(
  text : String,
  finish_reason : FinishReason,
  usage : Usage,
  usage_estimated : Bool,
) -> ModelResponse {
  ModelResponse::{ text, finish_reason, usage, usage_estimated, }
}

///|
pub fn ModelResponse::text(self : ModelResponse) -> String {
  self.text
}

///|
pub fn ModelResponse::finish_reason(self : ModelResponse) -> FinishReason {
  self.finish_reason
}

///|
pub fn ModelResponse::usage(self : ModelResponse) -> Usage {
  self.usage
}

///|
pub fn ModelResponse::usage_estimated(self : ModelResponse) -> Bool {
  self.usage_estimated
}

///|
fn opt(s : String?) -> String {
  match s {
    Some(x) => x
    None => ""
  }
}

// ---------------------------------------------------------------------------
// ModelProvider trait
// ---------------------------------------------------------------------------

///|
/// The model extension boundary. No `retry` method and no hidden retry policy:
/// the caller owns attempt budgeting. `complete` checks the cancellation token
/// and returns `Err(Cancelled)` instead of a fabricated response.
///
/// Declared `pub(open)` (api:spi@v2) so downstream `platform/**` adapters can
/// implement it: a plain `pub trait` is readonly and rejects cross-package
/// `impl` with `[4145]`. The method set and semantics are unchanged.
pub(open) trait ModelProvider {
  /// Declared capabilities of this provider/model.
  fn capabilities(Self) -> ModelCapabilities
  /// Run one completion. Expected failures (cancel, provider error, ...) are
  /// `Err`; never a silent empty response. Generic over the token type because
  /// MoonBit traits are not first-class types.
  fn[T : CancellationToken] complete(Self, request : ModelRequest, cancel : T) -> Result[
    ModelResponse,
    SpiError,
  ]
}
