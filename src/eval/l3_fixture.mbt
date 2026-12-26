///|
pub fn default_rubric_runs() -> Int32 {
  3
}

///|
pub fn default_rubric_judge_config() -> JudgeConfig {
  match
    JudgeConfig::make("eval-judge", "judge-rev-1", 0.0, rubric_prompt_version()) {
    Ok(config) => config
    Err(_) => abort("eval: builtin rubric judge config cannot be invalid")
  }
}

///|
pub fn default_support_judge_config() -> JudgeConfig {
  match
    JudgeConfig::make(
      "eval-support-judge",
      "support-rev-1",
      0.0,
      support_prompt_version(),
    ) {
    Ok(config) => config
    Err(_) => abort("eval: builtin support judge config cannot be invalid")
  }
}

///|
pub(all) struct RubricFixturePage {
  page_id : String
  markdown : String
  outputs_by_run : Array[String]
  expected_score : Double?
  expected_variance : Double?
}

///|
pub(all) struct RubricFixture {
  name : String
  pages : Array[RubricFixturePage]
  expected_aggregate : Double?
}

///|
fn rubric_output(
  accuracy : Int32,
  completeness : Int32,
  clarity : Int32,
  evidence : Int32,
) -> String {
  "{\"dimensions\":{\"accuracy\":" +
  accuracy.to_string() +
  ",\"completeness\":" +
  completeness.to_string() +
  ",\"clarity\":" +
  clarity.to_string() +
  ",\"evidence\":" +
  evidence.to_string() +
  "},\"rationale\":\"offline calibration script\"}"
}

///|
fn rubric_page(
  page_id : String,
  markdown : String,
  outputs_by_run : Array[String],
  expected_score : Double?,
  expected_variance : Double?,
) -> RubricFixturePage {
  RubricFixturePage::{
    page_id,
    markdown,
    outputs_by_run,
    expected_score,
    expected_variance,
  }
}

///|
pub fn rubric_fixture(name : String) -> Result[RubricFixture, JudgeError] {
  if name == "rubric-calibration" {
    Ok(RubricFixture::{
      name,
      pages: [
        rubric_page(
          "page-full",
          "# Page full\n\nThe validator rejects empty page ids and the pipeline writes pages atomically.\n",
          [rubric_output(5, 5, 5, 5)],
          Some(100.0),
          None,
        ),
        rubric_page(
          "page-partial",
          "# Page partial\n\nThe validator rejects empty page ids; the paragraph about atomic writes is vague.\n",
          [rubric_output(5, 4, 3, 2)],
          Some(75.0),
          None,
        ),
        rubric_page(
          "page-none",
          "# Page none\n\nUnsupported claims with no useful content.\n",
          [rubric_output(1, 1, 1, 1)],
          Some(0.0),
          None,
        ),
      ],
      expected_aggregate: Some(175.0 / 3.0),
    })
  } else if name == "rubric-variance" {
    Ok(RubricFixture::{
      name,
      pages: [
        rubric_page(
          "page-var",
          "# Page variance\n\nSame page, three different judge grades across runs.\n",
          [
            rubric_output(5, 5, 5, 5),
            rubric_output(5, 4, 3, 2),
            rubric_output(3, 3, 3, 3),
          ],
          Some(75.0),
          Some(1250.0 / 3.0),
        ),
      ],
      expected_aggregate: Some(75.0),
    })
  } else if name == "rubric-unscored" {
    Ok(RubricFixture::{
      name,
      pages: [
        rubric_page(
          "page-bad",
          "# Page bad\n\nJudge output is missing dimensions.\n",
          ["{\"dimensions\":{\"accuracy\":5}}"],
          None,
          None,
        ),
      ],
      expected_aggregate: None,
    })
  } else {
    Err(InvalidFixture("unknown rubric fixture: " + name))
  }
}

///|
pub fn rubric_fixture_script(
  fixture : RubricFixture,
  runs : Int32,
) -> Array[@spi.ModelResponse] {
  let script : Array[@spi.ModelResponse] = []
  for page in fixture.pages {
    let count = page.outputs_by_run.length()
    let mut run_index = 0
    while run_index < runs {
      let text = if count == 0 {
        ""
      } else {
        page.outputs_by_run[run_index % count]
      }
      script.push(model_resp(text))
      run_index = run_index + 1
    }
  }
  script
}

///|
fn support_file(path : String, line_count : Int32) -> SnapshotFile {
  SnapshotFile::{ path, line_count, }
}

///|
fn evidence(
  evidence_id : String,
  path : String,
  start_line : Int32,
  end_line : Int32,
  excerpt : String,
) -> EvidenceSpan {
  EvidenceSpan::{
    evidence_id,
    path,
    snapshot_id: "snap-1",
    start_line,
    end_line,
    excerpt,
  }
}

///|
fn assertion(
  id : String,
  text : String,
  evidence_ids : Array[String],
) -> Assertion {
  Assertion::{ id, text, evidence_ids, }
}

///|
fn manual(
  assertion_id : String,
  reviewer : String,
  verdict : String?,
) -> ManualSample {
  ManualSample::{ assertion_id, reviewer, verdict, }
}

///|
fn support_page(
  page_id : String,
  evidence_spans : Array[EvidenceSpan],
  assertions : Array[Assertion],
  manual_samples : Array[ManualSample],
) -> SupportPage {
  SupportPage::{
    page_id,
    markdown: "# " +
    page_id +
    "\n\nCalibration page body for assertion-support evaluation.\n",
    snapshot_id: "snap-1",
    snapshot_files: [
      support_file("src/a.mbt", 100),
      support_file("docs/b.md", 40),
    ],
    evidence: evidence_spans,
    assertions,
    manual_samples,
  }
}

///|
pub fn support_fixture(name : String) -> Result[SupportFixture, JudgeError] {
  if name == "support-full" {
    Ok(SupportFixture::{
      name,
      page: support_page(
        "page-full",
        [
          evidence(
            "e1", "src/a.mbt", 10, 20, "fn validate(page_id : String) -> Bool",
          ),
          evidence(
            "e2", "docs/b.md", 5, 8, "Pages are written atomically via temp+rename.",
          ),
        ],
        [
          assertion("a1", "validate rejects empty page ids.", ["e1"]),
          assertion("a2", "Pages are written atomically.", ["e2"]),
        ],
        [manual("a1", "human-sampler", Some("supported"))],
      ),
      judge_output: "{\"assertions\":[{\"id\":\"a1\",\"verdict\":\"supported\"},{\"id\":\"a2\",\"verdict\":\"supported\"}],\"rationale\":\"both claims are directly evidenced\"}",
      expected_support_rate: Some(1.0),
    })
  } else if name == "support-partial" {
    Ok(SupportFixture::{
      name,
      page: support_page(
        "page-partial",
        [
          evidence(
            "e1", "src/a.mbt", 30, 40, "fn validate(page_id : String) -> Bool",
          ),
          evidence("e2", "src/a.mbt", 190, 200, "out-of-range excerpt"),
          evidence(
            "e3", "docs/b.md", 10, 12, "The plan is a DAG over page specs.",
          ),
        ],
        [
          assertion("a1", "validate rejects empty page ids and retries.", [
            "e1", "e2",
          ]),
          assertion("a2", "The plan is a DAG.", ["e3"]),
        ],
        [manual("a2", "human-sampler", Some("partial"))],
      ),
      judge_output: "{\"assertions\":[{\"id\":\"a1\",\"verdict\":\"partial\"},{\"id\":\"a2\",\"verdict\":\"partial\"}],\"rationale\":\"each claim is only partly evidenced\"}",
      expected_support_rate: Some(0.5),
    })
  } else if name == "support-none" {
    Ok(SupportFixture::{
      name,
      page: support_page(
        "page-none",
        [evidence("e1", "docs/b.md", 1, 3, "README-style intro paragraph.")],
        [
          assertion("a1", "The cache uses a TTL of ten minutes.", ["e1"]),
          assertion("a2", "The index is rebuilt on every request.", [
            "e_missing",
          ]),
        ],
        [manual("a1", "human-sampler", Some("unsupported"))],
      ),
      judge_output: "{\"assertions\":[{\"id\":\"a1\",\"verdict\":\"unsupported\"},{\"id\":\"a2\",\"verdict\":\"unsupported\"}],\"rationale\":\"evidence does not mention the claims\"}",
      expected_support_rate: Some(0.0),
    })
  } else if name == "support-unscored" {
    Ok(SupportFixture::{
      name,
      page: support_page(
        "page-unscored",
        [evidence("e1", "src/a.mbt", 1, 5, "package moonwiki")],
        [
          assertion("a1", "The package name is visible in a.mbt.", ["e1"]),
          assertion("a2", "The module graph is analyzed.", ["e1"]),
        ],
        [],
      ),
      judge_output: "{\"assertions\":[{\"id\":\"a1\",\"verdict\":\"supported\"}],\"rationale\":\"only one verdict emitted\"}",
      expected_support_rate: Some(1.0),
    })
  } else {
    Err(InvalidFixture("unknown support fixture: " + name))
  }
}

///|
pub fn support_fixture_script(
  fixture : SupportFixture,
) -> Array[@spi.ModelResponse] {
  [model_resp(fixture.judge_output)]
}

///|
pub fn assess_rubric(name : String) -> Result[RubricReport, JudgeError] {
  let config = default_rubric_judge_config()
  assess_rubric_cached(name, config, default_rubric_runs(), JudgeCache::make())
}

///|
pub fn assess_rubric_cached(
  name : String,
  config : JudgeConfig,
  runs : Int32,
  cache : JudgeCache,
) -> Result[RubricReport, JudgeError] {
  let fixture = match rubric_fixture(name) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let script = rubric_fixture_script(fixture, runs)
  let provider = @spi.RecordingModelProvider::make(model_caps(), script)
  run_rubric_with_provider(
    fixture,
    builtin_rubric(),
    config,
    runs,
    provider,
    cache,
  )
}

///|
pub fn assess_support(name : String) -> Result[SupportReport, JudgeError] {
  let fixture = match support_fixture(name) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let provider = @spi.RecordingModelProvider::make(
    model_caps(),
    support_fixture_script(fixture),
  )
  run_support_with_provider(fixture, default_support_judge_config(), provider)
}

///|
pub fn assess_localization(
  name : String,
) -> Result[LocalizationReport, JudgeError] {
  let fixture = match support_fixture(name) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  Ok(assess_localization_page(name, fixture.page))
}

///|
pub fn scripted_model_response(text : String) -> @spi.ModelResponse {
  model_resp(text)
}

///|
pub fn build_judge_replay(
  requests : Array[@spi.ModelRequest],
  responses : Array[@spi.ModelResponse],
) -> @spi.ReplayModelProvider {
  let exchanges : Array[RecordedExchange] = []
  let n = requests.length()
  let mut index = 0
  while index < n {
    if index < responses.length() {
      exchanges.push(RecordedExchange::{
        key: requests[index].request_id(),
        response: responses[index],
      })
    }
    index = index + 1
  }
  build_replay_from_exchanges(exchanges)
}
