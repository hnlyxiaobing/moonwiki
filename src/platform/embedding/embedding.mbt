///|
priv struct RawVector {
  index : Int32
  values : Array[Double]
}

///|
struct EmbeddingProviderImpl {
  config : EmbeddingConfig
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ]
}

///|
pub fn EmbeddingProviderImpl::new(
  config : EmbeddingConfig,
) -> Result[EmbeddingProviderImpl, @spi.SpiError] {
  EmbeddingProviderImpl::new_with_transport(config, fn(
    network : @local.NetworkConfig,
    request : @local.HttpRequest,
    is_cancelled : (() -> Bool)?,
  ) {
    @local.send_http(network, request, is_cancelled)
  })
}

///|
fn EmbeddingProviderImpl::new_with_transport(
  config : EmbeddingConfig,
  transport : (@local.NetworkConfig, @local.HttpRequest, (() -> Bool)?) -> Result[
    @local.HttpResponse,
    @local.HttpError,
  ],
) -> Result[EmbeddingProviderImpl, @spi.SpiError] {
  match validate_config(config) {
    Ok(_) => ()
    Err(error) => return Err(error)
  }
  Ok(EmbeddingProviderImpl::{ config, transport, })
}

///|
pub impl @spi.EmbeddingProvider for EmbeddingProviderImpl with fn capabilities(
  self : EmbeddingProviderImpl,
) -> @spi.EmbeddingCapabilities {
  self.config.capabilities()
}

///|
pub impl @spi.EmbeddingProvider for EmbeddingProviderImpl with fn[
  T : @spi.CancellationToken,
] embed(self : EmbeddingProviderImpl, batch : @spi.EmbeddingBatch, cancel : T) -> Result[
  @spi.EmbeddingResponse,
  @spi.SpiError,
] {
  embed_batch(self, batch, cancel)
}

///|
fn[T : @spi.CancellationToken] embed_batch(
  provider : EmbeddingProviderImpl,
  batch : @spi.EmbeddingBatch,
  cancel : T,
) -> Result[@spi.EmbeddingResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let config = provider.config
  let capabilities = config.capabilities()
  let item_count = batch.item_count()
  if item_count == 0 {
    return Err(@spi.EmptyBatch)
  }
  if item_count > capabilities.max_batch_size {
    return Err(
      @spi.InvalidArgument(
        "embedding batch has " +
        item_count.to_string() +
        " items, exceeding the configured max_batch_size of " +
        capabilities.max_batch_size.to_string(),
      ),
    )
  }
  let requested_dimensions = batch.dimensions()
  let has_dimensions = match requested_dimensions {
    Some(_) => true
    None => false
  }
  let send_dimensions = config.supports_dimensions() && has_dimensions
  match requested_dimensions {
    Some(dimensions) =>
      if send_dimensions &&
        capabilities.max_dimensions > 0 &&
        dimensions > capabilities.max_dimensions {
        return Err(
          @spi.InvalidArgument(
            "embedding batch requests " +
            dimensions.to_string() +
            " dimensions, exceeding the configured max_dimensions of " +
            capabilities.max_dimensions.to_string(),
          ),
        )
      }
    None => ()
  }
  let request = match
    @local.HttpRequest::make(
      @local.Post,
      embeddings_url(config.network().base_url()),
      headers=request_headers(config),
      body=request_body(batch, send_dimensions),
    ) {
    Ok(request) => request
    Err(error) => return Err(map_http_error(error))
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  let response = match
    (provider.transport)(
      config.network(),
      request,
      Some(fn() -> Bool { cancel.is_cancelled() }),
    ) {
    Ok(response) => response
    Err(error) => return Err(map_http_error(error))
  }
  if cancel.is_cancelled() {
    return Err(@spi.Cancelled)
  }
  if !response.is_success() {
    return Err(
      @spi.Provider(
        @local.encode_provider_failure(
          @local.classify_status(response.status()),
          response.status(),
          response.retry_after_ms(),
          "embeddings endpoint rejected the request",
        ),
      ),
    )
  }
  let sent_dimensions = if send_dimensions {
    requested_dimensions
  } else {
    None
  }
  parse_response(batch, response.body(), sent_dimensions)
}

///|
fn map_http_error(error : @local.HttpError) -> @spi.SpiError {
  match error {
    @local.HttpError::Cancelled => @spi.Cancelled
    _ => @spi.Provider(error.provider_message())
  }
}

///|
fn embeddings_url(base_url : String) -> String {
  let mut base = base_url
  while base.has_suffix("/") {
    base = base[:base.length() - 1].to_owned()
  }
  base + "/embeddings"
}

///|
fn request_headers(config : EmbeddingConfig) -> Array[(String, String)] {
  let headers : Array[(String, String)] = [
    ("content-type", "application/json"),
    ("accept", "application/json"),
  ]
  match config.api_key {
    Some(key) => headers.push(("authorization", "Bearer " + key))
    None => ()
  }
  headers
}

///|
fn request_body(batch : @spi.EmbeddingBatch, send_dimensions : Bool) -> String {
  let input : Array[@json.Json] = []
  for item in batch.items() {
    input.push(@json.Json::string(item.content()))
  }
  let fields : Map[String, @json.Json] = Map([])
  fields["model"] = @json.Json::string(batch.model())
  fields["input"] = @json.Json::array(input)
  if send_dimensions {
    match batch.dimensions() {
      Some(dimensions) => fields["dimensions"] = @json.to_json(dimensions)
      None => ()
    }
  }
  @json.Json::object(fields).stringify()
}

///|
fn protocol_failure(detail : String) -> @spi.SpiError {
  @spi.Provider(
    @local.encode_provider_failure(@local.FatalProtocol, 200, 0, detail),
  )
}

///|
fn parse_response(
  batch : @spi.EmbeddingBatch,
  body : String,
  sent_dimensions : Int32?,
) -> Result[@spi.EmbeddingResponse, @spi.SpiError] {
  let parsed = @json.parse(body) catch {
    _ =>
      return Err(protocol_failure("embeddings response body is not valid JSON"))
  }
  let root = match parsed {
    @json.Json::Object(fields) => fields
    _ =>
      return Err(protocol_failure("embeddings response is not a JSON object"))
  }
  let data = match root.get("data") {
    Some(@json.Json::Array(elements)) => elements
    Some(_) =>
      return Err(
        protocol_failure("embeddings response \"data\" is not an array"),
      )
    None =>
      return Err(protocol_failure("embeddings response is missing \"data\""))
  }
  let expected_count = batch.item_count()
  if data.length() != expected_count {
    return Err(
      protocol_failure(
        "embeddings response data count " +
        data.length().to_string() +
        " does not match the batched item count " +
        expected_count.to_string(),
      ),
    )
  }
  let raws : Array[RawVector] = []
  let mut position = 0
  for element in data {
    let fields = match element {
      @json.Json::Object(fields) => fields
      _ =>
        return Err(
          protocol_failure("embeddings response data element is not an object"),
        )
    }
    let values_json = match fields.get("embedding") {
      Some(@json.Json::Array(values)) => values
      Some(_) =>
        return Err(
          protocol_failure("embeddings response \"embedding\" is not an array"),
        )
      None =>
        return Err(
          protocol_failure(
            "embeddings response data element has no \"embedding\"",
          ),
        )
    }
    let values : Array[Double] = []
    for value in values_json {
      match value {
        @json.Json::Number(number, ..) => values.push(number)
        _ =>
          return Err(
            protocol_failure(
              "embeddings response \"embedding\" contains a non-numeric value",
            ),
          )
      }
    }
    let index = match fields.get("index") {
      Some(value) =>
        match json_non_negative_int(value) {
          Some(index) => index.to_int()
          None =>
            return Err(
              protocol_failure(
                "embeddings response data element has an invalid \"index\"",
              ),
            )
        }
      None => position
    }
    raws.push(RawVector::{ index, values, })
    position = position + 1
  }
  raws.sort_by(fn(left, right) { left.index.compare(right.index) })
  let mut expected_index = 0
  while expected_index < raws.length() {
    if raws[expected_index].index != expected_index {
      return Err(
        protocol_failure(
          "embeddings response data indices are not a permutation of the batch items",
        ),
      )
    }
    expected_index = expected_index + 1
  }
  match validate_vector_dimensions(raws, sent_dimensions) {
    Ok(dimension) => {
      let vectors : Array[@spi.EmbeddingVector] = []
      for raw in raws {
        let vector = match
          @spi.EmbeddingVector::make(raw.values, Some(dimension)) {
          Ok(vector) => vector
          Err(_) =>
            return Err(
              @spi.DimensionMismatch(
                "embedding vector dimension does not match its value count",
              ),
            )
        }
        vectors.push(vector)
      }
      let usage = match parse_usage(root) {
        Ok(usage) => usage
        Err(error) => return Err(error)
      }
      let (usage, usage_estimated) = usage
      let response_model = match root.get("model") {
        Some(@json.Json::String(model)) =>
          if model.length() > 0 {
            model
          } else {
            batch.model()
          }
        _ => batch.model()
      }
      @spi.EmbeddingResponse::make(
        batch.request_id(),
        response_model,
        vectors,
        usage,
        usage_estimated,
      )
    }
    Err(error) => Err(error)
  }
}

///|
fn validate_vector_dimensions(
  raws : Array[RawVector],
  sent_dimensions : Int32?,
) -> Result[Int32, @spi.SpiError] {
  let mut dimension : Int32? = None
  for raw in raws {
    let length = raw.values.length().to_int()
    if length == 0 {
      return Err(
        protocol_failure(
          "embeddings response contains an empty embedding vector",
        ),
      )
    }
    match dimension {
      None => dimension = Some(length)
      Some(expected) =>
        if expected != length {
          return Err(
            @spi.DimensionMismatch(
              "embedding vectors have inconsistent lengths " +
              expected.to_string() +
              " and " +
              length.to_string(),
            ),
          )
        }
    }
  }
  let actual = match dimension {
    Some(dimension) => dimension
    None =>
      return Err(
        protocol_failure("embeddings response contains no embedding vectors"),
      )
  }
  match sent_dimensions {
    Some(requested) =>
      if requested != actual {
        return Err(
          @spi.DimensionMismatch(
            "requested dimensions " +
            requested.to_string() +
            " but the provider returned " +
            actual.to_string(),
          ),
        )
      }
    None => ()
  }
  Ok(actual)
}

///|
fn parse_usage(
  root : Map[String, @json.Json],
) -> Result[(@spi.Usage, Bool), @spi.SpiError] {
  let mut estimated = false
  let mut input_tokens = 0
  let mut total_tokens = 0
  match root.get("usage") {
    Some(@json.Json::Object(usage)) => {
      match usage.get("prompt_tokens") {
        Some(value) =>
          match json_non_negative_int(value) {
            Some(tokens) => input_tokens = tokens
            None => estimated = true
          }
        None => estimated = true
      }
      match usage.get("total_tokens") {
        Some(value) =>
          match json_non_negative_int(value) {
            Some(tokens) => total_tokens = tokens
            None => {
              total_tokens = input_tokens
              estimated = true
            }
          }
        None => {
          total_tokens = input_tokens
          estimated = true
        }
      }
      if total_tokens < input_tokens {
        total_tokens = input_tokens
        estimated = true
      }
    }
    _ => estimated = true
  }
  let output_tokens = total_tokens - input_tokens
  match @spi.Usage::make(input_tokens, output_tokens, total_tokens) {
    Ok(usage) => Ok((usage, estimated))
    Err(_) =>
      Err(
        protocol_failure(
          "embeddings response contains inconsistent usage counts",
        ),
      )
  }
}

///|
fn json_non_negative_int(value : @json.Json) -> Int32? {
  match value {
    @json.Json::Number(number, ..) => {
      if number != number || number < 0.0 || number > 2147483647.0 {
        return None
      }
      let converted = number.to_int()
      if converted.to_double() != number {
        return None
      }
      Some(converted)
    }
    _ => None
  }
}
