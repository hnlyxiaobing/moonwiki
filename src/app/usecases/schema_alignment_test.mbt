// Blackbox L1 tests for ADR-024: block field guide, paragraph evidence_ids
// normalization and targeted malformed-json repair diagnostics.

///|
struct SchemaAlignmentModel {
  caps : @spi.ModelCapabilities
  mode : String
  calls : Array[Int32]
  recorded : Array[@spi.ModelRequest]
}

///|
fn SchemaAlignmentModel::make(
  caps : @spi.ModelCapabilities,
  mode : String,
) -> SchemaAlignmentModel {
  SchemaAlignmentModel::{ caps, mode, calls: [0], recorded: [], }
}

///|
impl @spi.ModelProvider for SchemaAlignmentModel with fn capabilities(
  self : SchemaAlignmentModel,
) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for SchemaAlignmentModel with fn[
  T : @spi.CancellationToken,
] complete(self : SchemaAlignmentModel, request : @spi.ModelRequest, cancel : T) -> Result[
  @spi.ModelResponse,
  @spi.SpiError,
] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.recorded.push(request)
  let user = if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
  let usage = match @spi.Usage::make(100, 50, 150) {
    Ok(u) => u
    Err(e) => return Err(e)
  }
  let bindings = protocol_evidence_bindings(user)
  let id0 = if bindings.length() > 0 { bindings[0].1 } else { "ev-missing" }
  let body = if self.mode == "normalize" {
    let block = "{\"type\":\"paragraph\",\"text\":\"证据段落。\",\"evidence_ids\":[\"" +
      id0 +
      "\"]}"
    legacy_json_page_with_blocks(user, [block])
  } else if self.calls[0] == 0 {
    let block = "{\"type\":\"paragraph\",\"text\":\"缺少证据段落。\",\"evidence_ids\":[]}"
    legacy_json_page_with_blocks(user, [block])
  } else {
    legacy_json_page_from_markdown(user, "# Page\n\nbody")
  }
  self.calls[0] = self.calls[0] + 1
  Ok(@spi.ModelResponse::make(body, @spi.FinishReason::Stop, usage, false))
}

///|
fn schema_alignment_generate(
  model : SchemaAlignmentModel,
) -> @usecases.GenerateReport {
  let services = @usecases.Services::make(
    protocol_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  must(
    @usecases.generate(
      services,
      base_options(),
      @spi.FakeCancellationToken::make(),
    ),
    "schema alignment generate ok",
  )
}

///|
test "ADR-024 paragraph evidence_ids normalizes to claim with an explicit warning" {
  let model = SchemaAlignmentModel::make(model_caps(), "normalize")
  let report = schema_alignment_generate(model)
  assert_true(
    report.pages.length() == 1 && report.pages[0].success,
    msg="normalized page is accepted",
  )
  assert_true(
    report.pages[0].validation_ok,
    msg="normalized page passes validation",
  )
  assert_true(
    gen_contains(
      report.warnings,
      "schema-normalized: paragraph evidence_ids -> claim (1)",
    ),
    msg="normalization warning is recorded: " + report.warnings.join(" | "),
  )
  let request = model.recorded[0]
  let user = request.messages()[1].content()
  assert_true(
    user.contains("Block field contract"),
    msg="request carries the canonical field guide",
  )
  assert_true(
    user.contains("- paragraph: type, text"),
    msg="request states the paragraph closed key set",
  )
  assert_true(
    user.contains("Write the JSON string values in English."),
    msg="request style constraint honors the en language",
  )
}

///|
test "ADR-024 malformed paragraph evidence_ids retry gets a targeted diagnostic" {
  let model = SchemaAlignmentModel::make(model_caps(), "repair")
  let report = schema_alignment_generate(model)
  assert_true(
    report.pages.length() == 1 && report.pages[0].success,
    msg="corrected page is accepted",
  )
  assert_true(
    gen_contains(
      report.warnings,
      "model output withheld (malformed-json); retrying once with a correction instruction",
    ),
    msg="first malformed output triggers one correction retry",
  )
  assert_true(
    gen_contains(
      report.warnings,
      "malformed-json diagnostic unknown-field:evidence_ids",
    ),
    msg="content-free parse diagnostic is recorded: " +
      report.warnings.join(" | "),
  )
  assert_true(
    model.recorded.length() >= 2,
    msg="a second model request was issued for the correction retry",
  )
  let second_user = model.recorded[1].messages()[1].content()
  assert_true(
    second_user.contains("Correction instruction:"),
    msg="second request carries a correction instruction",
  )
  assert_true(
    second_user.contains("a paragraph accepts only type and text") &&
    second_user.contains("use a claim block"),
    msg="repair instruction names the exact paragraph/claim shape",
  )
}
