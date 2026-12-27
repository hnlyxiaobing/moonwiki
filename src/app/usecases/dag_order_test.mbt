///|
fn dag_order_git() -> @spi.FakeGitAccess {
  gen_git([
    gen_file("moon.mod", "name = \"dag-demo\"\n"),
    gen_file("moon.pkg", ""),
    gen_file(
      "README.md", "# Dag Demo\n\nRoot documentation for the page DAG fixture.\n",
    ),
    gen_file("root.mbt", "/// Root helper.\npub fn root_value() -> Int { 0 }\n"),
    gen_file("arch/go.work", "go 1.22\n"),
    gen_file("arch/moon.pkg", ""),
    gen_file(
      "arch/arch.mbt", "/// Architecture helper.\npub fn arch_value() -> Int { 1 }\n",
    ),
    gen_file("pkg/moon.pkg", ""),
    gen_file(
      "pkg/pkg.mbt", "/// Module helper.\npub fn pkg_value() -> Int { 2 }\n",
    ),
  ])
}

///|
fn dag_order_request_suffix(request : @spi.ModelRequest) -> String {
  let id = request.request_id()
  let prefix = "run-gen:"
  if id.has_prefix(prefix) {
    id[prefix.length():id.length()].to_owned()
  } else {
    id
  }
}

///|
fn dag_order_user(request : @spi.ModelRequest) -> String {
  if request.messages().length() >= 2 {
    request.messages()[1].content()
  } else {
    ""
  }
}

///|
test "page DAG orders module pages before architecture before overview summaries" {
  let model = CompatModel::make(model_caps(), gen_script("# Page\n\nbody", 8))
  let services = @usecases.Services::make(
    dag_order_git(),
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
    "DAG generate",
  )
  assert_true(report.accepted_count() == 3, msg="three DAG pages accepted")
  let requests = model.recorded_requests()
  let mut pkg_idx = -1
  let mut arch_idx = -1
  let mut overview_idx = -1
  let mut arch_user = ""
  let mut overview_user = ""
  let mut pkg_user = ""
  let mut i = 0
  while i < requests.length() {
    let suffix = dag_order_request_suffix(requests[i])
    if suffix == "pkg" {
      pkg_idx = i
      pkg_user = dag_order_user(requests[i])
    } else if suffix == "arch" {
      arch_idx = i
      arch_user = dag_order_user(requests[i])
    } else if suffix == "" {
      overview_idx = i
      overview_user = dag_order_user(requests[i])
    }
    i = i + 1
  }
  assert_true(
    pkg_idx >= 0 && arch_idx >= 0 && overview_idx >= 0,
    msg="all page requests recorded",
  )
  assert_true(
    pkg_idx < arch_idx,
    msg="module page generated before architecture",
  )
  assert_true(
    arch_idx < overview_idx,
    msg="architecture generated before overview",
  )
  assert_true(
    pkg_user.contains("Generate the wiki page for package: pkg"),
    msg="module request identified",
  )
  assert_true(
    !pkg_user.contains("Two-phase synthesis context:"),
    msg="ordinary module page has no synthesis context",
  )
  assert_true(
    arch_user.contains("Two-phase synthesis context:"),
    msg="architecture request carries synthesis context",
  )
  assert_true(
    arch_user.contains("id=modules/pkg; kind=Module"),
    msg="architecture consumes module summary: " + arch_user[:2000].to_owned(),
  )
  assert_true(
    overview_user.contains("id=architecture/arch; kind=Architecture"),
    msg="overview consumes architecture summary: " +
      overview_user[:2000].to_owned(),
  )
  assert_true(
    overview_user.contains("id=modules/pkg; kind=Module"),
    msg="overview consumes module summary too",
  )
}

///|
test "page DAG update regenerates module pages before architecture before overview" {
  let dry_services = @usecases.Services::make(
    dag_order_git(),
    CompatModel::make(model_caps(), []),
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let prev = must(
    @usecases.generate(
      dry_services,
      with_dry_run(base_options()),
      @spi.FakeCancellationToken::make(),
    ),
    "DAG prev dry-run",
  )
  let states : Array[@change.PageState] = []
  for page in prev.plan.pages() {
    if page.included() {
      states.push(fingerprint_changed_page(page.page_identity()))
    }
  }
  assert_eq(states.length(), 3)
  let model = CompatModel::make(
    model_caps(),
    gen_script("# Page\n\nupdated", 8),
  )
  let services = @usecases.Services::make(
    dag_order_git(),
    model,
    gen_embedding(),
    @spi.RecordingProgressSink::make(),
  )
  let report = must(
    @usecases.update(
      services,
      @usecases.UpdateOptions::make(base_options(), prev.snapshot, states),
      @spi.FakeCancellationToken::make(),
    ),
    "DAG update",
  )
  assert_true(
    report.regenerated_count() == 3,
    msg="all three pages regenerated",
  )
  let requests = model.recorded_requests()
  let mut pkg_idx = -1
  let mut arch_idx = -1
  let mut overview_idx = -1
  let mut arch_user = ""
  let mut overview_user = ""
  let mut i = 0
  while i < requests.length() {
    let suffix = dag_order_request_suffix(requests[i])
    if suffix == "pkg" {
      pkg_idx = i
    } else if suffix == "arch" {
      arch_idx = i
      arch_user = dag_order_user(requests[i])
    } else if suffix == "" {
      overview_idx = i
      overview_user = dag_order_user(requests[i])
    }
    i = i + 1
  }
  assert_true(
    pkg_idx >= 0 && arch_idx >= 0 && overview_idx >= 0,
    msg="all update requests",
  )
  assert_true(
    pkg_idx < arch_idx && arch_idx < overview_idx,
    msg="update respects DAG order",
  )
  assert_true(
    arch_user.contains("id=modules/pkg; kind=Module"),
    msg="update architecture receives module summary",
  )
  assert_true(
    overview_user.contains("id=architecture/arch; kind=Architecture"),
    msg="update overview receives architecture summary",
  )
}

///|
fn dag_concurrent_generate(concurrency : Int32) -> @usecases.GenerateReport {
  if concurrency <= 1 {
    let services = @usecases.Services::make(
      dag_order_git(),
      ConcPageModel::make(),
      gen_embedding(),
      @spi.RecordingProgressSink::make(),
    )
    return conc_must(
      @usecases.generate(
        services,
        with_concurrency(base_options(), 1),
        @spi.FakeCancellationToken::make(),
      ),
      "serial DAG generate",
    )
  }
  let batches : Array[Int32] = []
  let inner = ConcPageModel::make()
  let runner = conc_runner(inner, batches, true)
  let services = @usecases.Services::with_page_worker(
    @usecases.Services::make(
      dag_order_git(),
      ConcPageModel::make(),
      gen_embedding(),
      @spi.RecordingProgressSink::make(),
    ),
    runner,
  )
  let report = conc_must(
    @usecases.generate(
      services,
      with_concurrency(base_options(), concurrency),
      @spi.FakeCancellationToken::make(),
    ),
    "concurrent DAG generate",
  )
  if batches.length() == 0 {
    abort("worker batches dispatched")
  }
  report
}

///|
test "page DAG concurrency 1/2/4 produces byte-identical page and report outputs" {
  let serial = dag_concurrent_generate(1)
  let two = dag_concurrent_generate(2)
  let four = dag_concurrent_generate(4)
  let serial_json = match serial.report {
    Some(rendered) => rendered.to_json()
    None => abort("serial report missing")
  }
  for (label, report) in [("2", two), ("4", four)] {
    let json = match report.report {
      Some(rendered) => rendered.to_json()
      None => abort("concurrent report missing: c=" + label)
    }
    assert_eq(json, serial_json)
    assert_eq(report.pages.length(), serial.pages.length())
    assert_eq(report.accepted_count(), serial.accepted_count())
    let mut i = 0
    while i < serial.pages.length() {
      let a = serial.pages[i]
      let b = report.pages[i]
      assert_eq(b.page_id, a.page_id)
      assert_eq(b.package_root, a.package_root)
      assert_eq(b.markdown, a.markdown)
      assert_eq(b.fingerprint, a.fingerprint)
      assert_eq(b.ir_json, a.ir_json)
      assert_eq(b.success, a.success)
      assert_eq(b.validation_ok, a.validation_ok)
      assert_eq(b.compact_min_chars, a.compact_min_chars)
      i = i + 1
    }
    assert_eq(report.committed_tokens, serial.committed_tokens)
    assert_eq(report.warnings.join("\n"), serial.warnings.join("\n"))
  }
}
