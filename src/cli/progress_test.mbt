// Human progress status channel tests (plan §9.4, cli row).
//
// Everything is deterministic: a fake clock advances in fixed steps and the
// sink renders milestone lines through the package's test renderer, so the
// elapsed/ETA formatting and the page/phase/retry rendering are asserted
// without sleeping and without touching stderr.

///|
test "status channel is isolated from the warning channel" {
  let (io, out, err, status) = @cli.capturing_stdio_with_status()
  (io.status)("[plan] milestone")
  (io.err)("warning: actionable")
  (io.out)("run_id: r")
  assert_true(status.length() == 1, msg="status captured separately")
  assert_true(err.length() == 1, msg="warnings stay on err")
  assert_true(out.length() == 1, msg="summary stays on out")
  assert_true(
    !str_contains(err[0], "milestone") && !str_contains(status[0], "warning"),
    msg="channels do not mix",
  )
}

///|
test "milestone lines carry elapsed and honest ETA text" {
  let (clock, advance) = @cli.fake_clock(1000L)
  let event = fn(
    kind : String,
    seq : Int32,
    payload : @spi.RunEventPayload,
  ) -> @spi.RunEvent {
    match @spi.RunEvent::make(kind, "r", seq, payload, None) {
      Ok(e) => e
      Err(_) => abort("event make")
    }
  }
  let stage = @spi.RunEventPayload::Stage("plan")
  let pages_total = @spi.RunEventPayload::Metric("pages_total", 2.0)
  let page = @spi.RunEventPayload::Text("pkg-a")
  let status = @cli.human_sink_render_steps(clock, advance, [
    (0L, event("generate.phase.start", 1, stage)),
    (0L, event("generate.metric", 2, pages_total)),
    (0L, event("page.start", 3, page)),
    // 10s of wall time, then the page completes.
    (10000L, event("page.done", 4, page)),
    (0L, event("page.start", 5, page)),
    (5000L, event("page.done", 6, page)),
  ])
  // 0 ms elapsed: no completed-page sample -> "estimating", never a number.
  let planned = status[2]
  assert_true(
    str_contains(planned, "[plan] page 1/2: pkg-a"),
    msg="page line carries phase, k/N and id: " + planned,
  )
  assert_true(
    str_contains(planned, "elapsed 0:00") &&
    str_contains(planned, "remaining: estimating"),
    msg="no sample means estimating: " + planned,
  )
  let done = status[3]
  assert_true(
    str_contains(done, "done in 10.0s") && str_contains(done, "elapsed 0:10"),
    msg="done line carries duration and elapsed: " + done,
  )
  assert_true(
    str_contains(done, "remaining ~10s"),
    msg="one 10s sample, one page left: " + done,
  )
  // All pages finished: no ETA suffix after the plan is complete.
  let last = status[status.length() - 1]
  assert_true(
    !str_contains(last, "remaining"),
    msg="no ETA after all pages finished: " + last,
  )
  // Phase milestones render on both sides with elapsed time.
  assert_true(
    str_contains(status[0], "[plan] started (elapsed 0:00)"),
    msg="phase start milestone: " + status[0],
  )
}

///|
test "retry and model-failure lines parse the stable key=value text" {
  let (clock, advance) = @cli.fake_clock(5000L)
  let event = fn(kind : String, seq : Int32, text : String) -> @spi.RunEvent {
    match
      @spi.RunEvent::make(
        kind,
        "r",
        seq,
        @spi.RunEventPayload::Text(text),
        None,
      ) {
      Ok(e) => e
      Err(_) => abort("event make")
    }
  }
  let status = @cli.human_sink_render_steps(clock, advance, [
    (
      5000L,
      event(
        "model.retry", 1, "page=pkg-a attempt=2 delay_ms=2000 class=retryable_timeout",
      ),
    ),
    (0L, event("model.failed", 2, "page=pkg-b attempt=3 class=fatal_auth")),
  ])
  let retry = status[0]
  assert_true(
    str_contains(retry, "retry page pkg-a") &&
    str_contains(retry, "attempt 2") &&
    str_contains(retry, "wait 2s") &&
    str_contains(retry, "class=retryable_timeout") &&
    str_contains(retry, "elapsed 0:05"),
    msg="retry line parses page/attempt/wait/class: " + retry,
  )
  let failed = status[1]
  assert_true(
    str_contains(failed, "page failed: pkg-b") &&
    str_contains(failed, "class=fatal_auth"),
    msg="failure line carries the safe short class: " + failed,
  )
}

///|
test "index export progress metrics render rate-limited file counts" {
  let (clock, advance) = @cli.fake_clock(0L)
  let event = fn(
    kind : String,
    seq : Int32,
    payload : @spi.RunEventPayload,
  ) -> @spi.RunEvent {
    match @spi.RunEvent::make(kind, "r", seq, payload, None) {
      Ok(e) => e
      Err(_) => abort("event make")
    }
  }
  let status = @cli.human_sink_render_steps(clock, advance, [
    (0L, event("index.export.start", 0, @spi.RunEventPayload::Text("chunks"))),
    (
      0L,
      event(
        "index.export.progress",
        1,
        @spi.RunEventPayload::Metric("files_total", 530.0),
      ),
    ),
    (
      0L,
      event(
        "index.export.progress",
        2,
        @spi.RunEventPayload::Metric("files_done", 530.0),
      ),
    ),
    (0L, event("index.export.done", 3, @spi.RunEventPayload::Text("chunks"))),
    // Sensitive-finding metrics stay silent on the human channel.
    (
      0L,
      event(
        "generate.metric",
        4,
        @spi.RunEventPayload::Metric("sensitive_findings_total", 42.0),
      ),
    ),
  ])
  assert_true(
    str_contains(status[0], "[index] exporting index chunks"),
    msg="export start rendered: " + status[0],
  )
  // files_total stores silently; the files_done metric renders the count.
  assert_true(
    str_contains(status[1], "530/530"),
    msg="file counts render with the known total: " + status[1],
  )
  assert_true(
    str_contains(status[2], "[index] index export done"),
    msg="export done rendered: " + status[2],
  )
  // Sensitive aggregate metrics never render on the human channel.
  assert_true(
    !any_contains(status, "sensitive_findings") &&
    !any_contains(status, "sensitive scan"),
    msg="sensitive aggregates are verbose/JSON-only",
  )
}

///|
test "persisted generate renders the startup line before work and additive summary keys" {
  let (session, _model) = fake_session()
  let (clock, _advance) = @cli.fake_clock(0L)
  let (io, out, _err, status) = @cli.capturing_stdio_with_status()
  let (fs, _files, _dirs) = @cli.fake_file_system()
  let f = @cli.dry_generate_flags("/tmp/repo")
  let outcome = @cli.run_generate_persist_human_fake(f, session, fs, io, clock)
  session.close()
  assert_true(@cli.exit_code_of(outcome) == 0, msg="dry run succeeds")
  // The startup line is the FIRST status line, before any stage work.
  assert_true(status.length() >= 2, msg="milestones were rendered")
  assert_true(
    str_contains(status[0], "mw generate: starting (source="),
    msg="startup line comes first: " + status[0],
  )
  assert_true(
    str_contains(status[0], "run_id=moonwiki-cli") &&
    !str_contains(status[0], "token"),
    msg="startup line names the run and carries no credential: " + status[0],
  )
  // The summary keeps the old keys and appends elapsed/output/next.
  assert_true(any_contains(out, "run_id:"), msg="old key kept")
  assert_true(any_contains(out, "elapsed:"), msg="elapsed appended")
  assert_true(any_contains(out, "output:"), msg="output appended")
  assert_true(any_contains(out, "next:"), msg="next hint appended")
}
