// L1 regression tests for the ADR-059 adaptive repair budget: a page has at
// most three adaptive rounds, so a second targeted repair (e.g. an
// invalid-references reply followed by a malformed-json repair reply) may use
// the remaining round instead of withholding the page early. Offline fake
// model only; no network or real provider.

///|
struct RepairSequenceModel {
  caps : @spi.ModelCapabilities
  /// 0 = invalid-references then malformed-json then valid; 1 = always forged.
  mode : Int32
  calls : Array[Int32]
  first_page_calls : Array[Int32]
  first_key : Array[String]
}

///|
fn RepairSequenceModel::make(
  caps : @spi.ModelCapabilities,
  mode : Int32,
) -> RepairSequenceModel {
  RepairSequenceModel::{
    caps,
    mode,
    calls: [0],
    first_page_calls: [0],
    first_key: [""],
  }
}

///|
impl @spi.ModelProvider for RepairSequenceModel with fn capabilities(
  self : RepairSequenceModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
fn repair_sequence_forged_refs_body() -> String {
  "{\"schema_version\":1,\"page_id\":\"overview\",\"confidence\":\"high\",\"blocks\":[{\"type\":\"claim\",\"kind\":\"fact\",\"text\":\"x\",\"evidence_ids\":[\"ev-forged\"]}]}"
}

///|
impl @spi.ModelProvider for RepairSequenceModel with fn[
  T : @spi.CancellationToken,
] complete(self : RepairSequenceModel, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let key = test_page_key(user)
  if self.first_key[0].length() == 0 {
    self.first_key[0] = key
  }
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  let body = if key == self.first_key[0] {
    let n = self.first_page_calls[0]
    self.first_page_calls[0] = n + 1
    if self.mode == 1 {
      repair_sequence_forged_refs_body()
    } else if n == 0 {
      repair_sequence_forged_refs_body()
    } else if n == 1 {
      "<html>not strict PageIr JSON</html>"
    } else {
      protocol_json_page(user)
    }
  } else {
    protocol_json_page(user)
  }
  self.calls[0] = self.calls[0] + 1
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
test "ADR-059 two distinct repairable failures recover within the three-round budget" {
  let model = RepairSequenceModel::make(model_caps(), 0)
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "invalid-references then malformed-json recovers on the third round",
  )
  assert_true(
    report.accepted_count() == report.pages.length(),
    msg="all pages accepted: " +
      report.accepted_count().to_string() +
      "/" +
      report.pages.length().to_string(),
  )
  assert_true(
    model.first_page_calls[0] == 3,
    msg="first page used all three adaptive rounds: " +
      model.first_page_calls[0].to_string(),
  )
  assert_true(
    gen_contains(
      report.warnings,
      "model output withheld (invalid-references); retrying once with a correction instruction",
    ),
    msg="first repair warning recorded: " + report.warnings.join(" | "),
  )
  assert_true(
    gen_contains(
      report.warnings,
      "model output withheld (malformed-json); retrying again with a correction instruction",
    ),
    msg="second repair warning recorded: " + report.warnings.join(" | "),
  )
}

///|
test "ADR-059 repair retries stay bounded by the three-round page budget" {
  let model = RepairSequenceModel::make(model_caps(), 1)
  let services = @usecases.Services::make(
    protocol_multi_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "always-invalid page is withheld after three rounds",
  )
  assert_true(
    model.first_page_calls[0] == 3,
    msg="first page stopped at the three-round bound: " +
      model.first_page_calls[0].to_string(),
  )
  let mut saw_withheld = false
  for page in report.pages {
    if !page.success {
      saw_withheld = true
      assert_true(
        page.markdown.contains("output withheld: invalid-references"),
        msg="placeholder names invalid-references: " + page.markdown,
      )
    }
  }
  assert_true(saw_withheld, msg="the always-invalid page is withheld")
  assert_true(
    gen_contains(
      report.warnings,
      "model output withheld (invalid-references); retrying again with a correction instruction",
    ),
    msg="second repair warning recorded: " + report.warnings.join(" | "),
  )
}
