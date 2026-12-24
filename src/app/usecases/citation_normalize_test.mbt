// L1 offline regression tests for ADR-045 pre-render normalization of bare
// whitelisted evidence ids and unique `#L` anchors in process_page_output.
// Non-whitelist and ambiguous bare tokens must remain untouched and stay
// subject to the unchanged rendered-citation audit and withhold pipeline.

///|
priv enum CnMode {
  CnNormalizeWhitelisted
  CnNonWhitelistId
  CnAmbiguousAnchor
}

///|
priv struct CnBareModel {
  caps : @spi.ModelCapabilities
  mode : CnMode
  calls : Array[Int32]
  first_key : Array[String]
  injected : Array[Bool]
  expected_ids : Array[String]
}

///|
fn CnBareModel::make(
  caps : @spi.ModelCapabilities,
  mode : CnMode,
) -> CnBareModel {
  CnBareModel::{
    caps,
    mode,
    calls: [0],
    first_key: [""],
    injected: [false],
    expected_ids: [],
  }
}

///|
fn cn_all_whitelist_ids(user : String) -> Array[String] {
  let out : Array[String] = []
  for raw in user.split("\n") {
    let line = raw.to_owned()
    if !line.has_prefix("<<<MOONWIKI_UNTRUSTED_EVIDENCE id=") {
      continue
    }
    for part in line.split(" ") {
      let token = part.to_owned()
      if token.has_prefix("id=") {
        let id = token[3:token.length()].to_owned()
        if id.length() > 0 && !out.contains(id) {
          out.push(id)
        }
      }
    }
  }
  out
}

///|
fn cn_anchor_suffix_of(id : String) -> String? {
  let n = id.length()
  let mut i = n - 3
  while i >= 0 {
    let code = id.at(i + 2).to_int()
    if id.at(i).to_int() == 35 &&
      id.at(i + 1).to_int() == 76 &&
      code >= 48 &&
      code <= 57 {
      return Some(id[i:n].to_owned())
    }
    i = i - 1
  }
  None
}

///|
fn cn_suffix_count(ids : Array[String], suffix : String) -> Int32 {
  let mut count = 0
  for id in ids {
    if cn_anchor_suffix_of(id) == Some(suffix) {
      count = count + 1
    }
  }
  count
}

///|
/// Pick an `#L...` suffix from `ids` occurring in exactly one id (`unique`
/// true) or at least two ids (`unique` false), excluding `exclude` suffixes.
fn cn_pick_suffix(
  ids : Array[String],
  unique : Bool,
  exclude : Array[String],
) -> String? {
  for id in ids {
    match cn_anchor_suffix_of(id) {
      Some(suffix) =>
        if !exclude.contains(suffix) {
          let count = cn_suffix_count(ids, suffix)
          if (unique && count == 1) || (!unique && count >= 2) {
            return Some(suffix)
          }
        }
      None => ()
    }
  }
  None
}

///|
fn cn_id_with_suffix(ids : Array[String], suffix : String) -> String {
  for id in ids {
    if cn_anchor_suffix_of(id) == Some(suffix) {
      return id
    }
  }
  ""
}

///|
fn cn_callout_json(text : String, evidence_id : String) -> String {
  "{\"type\":\"callout\",\"kind\":\"warning\",\"text\":\"" +
  legacy_json_escape(text) +
  "\",\"evidence_ids\":[\"" +
  legacy_json_escape(evidence_id) +
  "\"]}"
}

///|
impl @spi.ModelProvider for CnBareModel with fn capabilities(self : CnBareModel) -> @spi.ModelCapabilities {
  self.caps
}

///|
impl @spi.ModelProvider for CnBareModel with fn[T : @spi.CancellationToken] complete(
  self : CnBareModel,
  request : @spi.ModelRequest,
  cancel : T,
) -> Result[@spi.ModelResponse, @spi.SpiError] {
  if cancel.is_cancelled() {
    return Err(@spi.SpiError::Cancelled)
  }
  self.calls[0] = self.calls[0] + 1
  let user = legacy_prompt_user(request)
  let key = test_page_key(user)
  if self.first_key[0].length() == 0 {
    self.first_key[0] = key
  }
  let is_first = key == self.first_key[0]
  let ids = cn_all_whitelist_ids(user)
  let blocks : Array[String] = []
  match self.mode {
    CnNormalizeWhitelisted =>
      if !self.injected[0] && ids.length() >= 2 {
        match cn_pick_suffix(ids, true, []) {
          Some(unique_a) => {
            let owner_a = cn_id_with_suffix(ids, unique_a)
            let mut full_id = ""
            for id in ids {
              if id != owner_a {
                full_id = id
                break
              }
            }
            if full_id.length() > 0 {
              self.injected[0] = true
              self.expected_ids.push(full_id)
              self.expected_ids.push(owner_a)
              blocks.push(
                legacy_block_paragraph(
                  "段落提及 " +
                  full_id +
                  " 中的实现职责与边界处理。",
                ),
              )
              blocks.push(
                legacy_block_claim(
                  "断言提及锚点 " + unique_a + " 处的关键逻辑。",
                  full_id,
                ),
              )
              blocks.push(
                cn_callout_json(
                  "注意 " + full_id + " 对应的边界条件。",
                  owner_a,
                ),
              )
            }
          }
          None => ()
        }
      }
    CnNonWhitelistId =>
      if is_first {
        blocks.push(
          legacy_block_paragraph(
            "正文包含外部裸标识 src/nonexistent_evil.mbt#L111-L222 必须被审计拦截。",
          ),
        )
      }
    CnAmbiguousAnchor =>
      if is_first {
        match cn_pick_suffix(ids, false, []) {
          Some(shared) =>
            blocks.push(
              legacy_block_paragraph(
                "正文包含跨文件歧义锚点 " +
                shared +
                " 必须被审计拦截。",
              ),
            )
          None =>
            blocks.push(
              legacy_block_paragraph(
                "正文包含裸锚点 #L1 #L2 必须被审计拦截。",
              ),
            )
        }
      }
  }
  Ok(legacy_model_response(legacy_json_page_with_blocks(user, blocks)))
}

///|
fn cn_report_has_leak_code(report : @usecases.GenerateReport) -> Bool {
  for page in report.pages {
    for item in page.validation_items {
      if item.code() == "citation_id_leaked" {
        return true
      }
    }
  }
  match report.report {
    Some(r) =>
      for item in r.validation().items() {
        if item.code() == "citation_id_leaked" {
          return true
        }
      }
    None => ()
  }
  false
}

///|
test "ADR-045 bare whitelisted ids and unique anchors normalize into citations and pass audit" {
  let model = CnBareModel::make(model_caps(), CnNormalizeWhitelisted)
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
    "bare citation normalization generate",
  )
  assert_true(model.injected[0], msg="rich bare-citation blocks were injected")
  assert_eq(model.expected_ids.length(), 2)
  assert_true(!report.partial, msg="all pages pass after normalization")
  assert_true(report.pages.length() >= 1)
  assert_eq(report.accepted_count(), report.pages.length())
  assert_true(!cn_report_has_leak_code(report))
  for page in report.pages {
    assert_true(page.success, msg="page accepted: " + page.page_id)
    assert_true(page.validation_ok, msg="validation ok: " + page.page_id)
  }
  let mut rich_found = false
  for page in report.pages {
    match page.ir_json {
      Some(text) => {
        let mut all = true
        for expected in model.expected_ids {
          if !text.contains("\"" + expected + "\"") {
            all = false
          }
        }
        if all {
          rich_found = true
        }
      }
      None => ()
    }
  }
  assert_true(
    rich_found,
    msg="one published IR cites all extracted paragraph/claim/callout ids",
  )
}

///|
test "ADR-045 non-whitelist bare evidence id is not rewritten and is withheld by audit" {
  let model = CnBareModel::make(model_caps(), CnNonWhitelistId)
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
    "non-whitelist bare id generate",
  )
  assert_true(report.partial, msg="forged bare id keeps run partial")
  assert_true(
    cn_report_has_leak_code(report),
    msg="citation_id_leaked preserved for non-whitelist id",
  )
  let mut withheld = false
  for page in report.pages {
    if !page.success {
      withheld = true
      assert_true(page.ir_json is None)
      assert_true(
        page.markdown.contains("validation-failed"),
        msg="withheld placeholder: " + page.markdown,
      )
      assert_true(
        !page.markdown.contains("nonexistent_evil"),
        msg="raw non-whitelist body never published",
      )
    }
  }
  assert_true(withheld, msg="non-whitelist page withheld")
}

///|
test "ADR-045 ambiguous or multi-match bare anchors are not rewritten and stay audited" {
  let model = CnBareModel::make(model_caps(), CnAmbiguousAnchor)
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
    "ambiguous bare anchor generate",
  )
  assert_true(report.partial, msg="ambiguous bare anchor keeps run partial")
  assert_true(
    cn_report_has_leak_code(report),
    msg="citation_id_leaked preserved for ambiguous bare anchor",
  )
  let mut withheld = false
  for page in report.pages {
    if !page.success {
      withheld = true
      assert_true(page.ir_json is None)
    }
  }
  assert_true(withheld, msg="ambiguous anchor page withheld")
}
