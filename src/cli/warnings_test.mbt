// Warning classification / single-render tests (plan §9.4, cli row).

///|
test "classify_warning separates actionable, verbose and internal lines" {
  // Actionable: budget / scope / plan / page failure warnings.
  match @cli.classify_warning("budget exhausted: page (tokens)") {
    @cli.Actionable => ()
    _ => abort("budget warning must stay actionable")
  }
  match
    @cli.classify_warning("content may be insufficient: only 3 pages planned") {
    @cli.Actionable => ()
    _ => abort("plan warning must stay actionable")
  }
  match @cli.classify_warning("pkg-a: model output withheld (unsafe-markup)") {
    @cli.Actionable => ()
    _ => abort("page failure must stay actionable")
  }
  // VerboseOnly: pricing/config provenance diagnostics.
  match @cli.classify_warning("pricing: using .moonwiki/pricing.toml") {
    @cli.VerboseOnly => ()
    _ => abort("pricing provenance is verbose-only")
  }
  match @cli.classify_warning("config: using user-level trusted config") {
    @cli.VerboseOnly => ()
    _ => abort("config provenance is verbose-only")
  }
  // ADR-026: recovery details and info-level scan/coverage notes stay in the
  // report and --verbose output, not the default warning stream.
  match
    @cli.classify_warning(
      "src/cli: truncated-output at max_output_tokens=4250; retrying once with compact completeness",
    ) {
    @cli.VerboseOnly => ()
    _ => abort("truncation retry detail is verbose-only")
  }
  match
    @cli.classify_warning(
      "src/app/runner: model output withheld (malformed-json); retrying once with a correction instruction",
    ) {
    @cli.VerboseOnly => ()
    _ => abort("intermediate correction retry is verbose-only")
  }
  match
    @cli.classify_warning(
      "malformed-json diagnostic missing-field:evidence_ids",
    ) {
    @cli.VerboseOnly => ()
    _ => abort("parse diagnostic detail is verbose-only")
  }
  match
    @cli.classify_warning(
      "sensitive content in src/cli/moon.pkg: 1 finding(s) (high_entropy_string:1, severity=info)",
    ) {
    @cli.VerboseOnly => ()
    _ => abort("info-level sensitive summary is verbose-only")
  }
  match
    @cli.classify_warning(
      "documented coverage 132/535 is below configured threshold (quality.coverage_warn_below)",
    ) {
    @cli.VerboseOnly => ()
    _ => abort("coverage threshold note is verbose-only")
  }
  match
    @cli.classify_warning(
      "sensitive content in src/core/context/safety_test.mbt: 3 finding(s) (access_token:1,high_entropy_string:1,private_key_block:1, severity=warn)",
    ) {
    @cli.Actionable => ()
    _ => abort("warn-level sensitive summary stays actionable")
  }
  // InternalOnly: per-finding sensitive lines (current and old shapes).
  match
    @cli.classify_warning(
      "sensitive kind=access_token evidence=ev-1 path=src/a.mbt offset=12",
    ) {
    @cli.InternalOnly => ()
    _ => abort("per-finding sensitive lines are internal")
  }
  match @cli.classify_warning("legacy evidence=ev-1 path=docs/x.md offset=42") {
    @cli.InternalOnly => ()
    _ => abort("old-format finding lines are defensively dropped")
  }
  match @cli.classify_warning("") {
    @cli.InternalOnly => ()
    _ => abort("blank lines are noise")
  }
}

///|
test "visible_warnings drops internal lines, honours verbose and dedupes" {
  let raw : Array[String] = [
    "budget warning: token usage 80 of 100 reached 80% of --max-tokens", "sensitive kind=high_entropy_string evidence=ev-2 path=docs/a.md offset=7",
    "budget warning: token usage 80 of 100 reached 80% of --max-tokens", "", "pkg-a: model output withheld (unsafe-markup)",
    "pricing: using .moonwiki/pricing.toml",
  ]
  let default = @cli.visible_warnings(raw, false)
  assert_true(
    default.length() == 2,
    msg="internal/verbose/blank dropped, duplicate collapsed",
  )
  for w in default {
    assert_true(
      !str_contains(w, "sensitive kind=") && !str_contains(w, " evidence="),
      msg="finding lines never survive the filter",
    )
  }
  let verbose = @cli.visible_warnings(raw, true)
  assert_true(
    verbose.length() == 3,
    msg="verbose keeps the provenance line once",
  )
}

///|
test "emit_warnings prints each actionable warning exactly once" {
  let (io, _out, err, _status) = @cli.capturing_stdio_with_status()
  let raw : Array[String] = [
    "budget warning: token usage 80 of 100 reached 80% of --max-tokens", "sensitive kind=access_token evidence=ev-1 path=.env offset=0",
    "budget warning: token usage 80 of 100 reached 80% of --max-tokens",
  ]
  @cli.emit_warnings(raw, false, io)
  assert_true(
    err.length() == 1,
    msg="dedupe + filter: exactly one stderr line, got " +
      err.length().to_string(),
  )
  assert_true(
    str_contains(err[0], "warning: budget warning:"),
    msg="the warning prefix is preserved",
  )
}

///|
test "the verbose sensitive aggregate line carries counts only" {
  let (io, _out, err, _status) = @cli.capturing_stdio_with_status()
  let by_kind : Array[(String, Int32)] = [
    ("access_token", 2),
    ("high_entropy_string", 40),
  ]
  @cli.emit_sensitive_verbose_line(Some((42, by_kind)), io)
  assert_true(err.length() == 1, msg="exactly one aggregate line")
  assert_true(
    str_contains(
      err[0],
      "sensitive scan: 42 findings sanitized (access_token=2, high_entropy_string=40)",
    ),
    msg="counts only: " + err[0],
  )
  assert_true(
    !str_contains(err[0], "path=") &&
    !str_contains(err[0], "offset=") &&
    !str_contains(err[0], "evidence="),
    msg="no finding detail: " + err[0],
  )
  // No scan / zero findings -> silent.
  @cli.emit_sensitive_verbose_line(None, io)
  @cli.emit_sensitive_verbose_line(Some((0, [])), io)
  assert_true(err.length() == 1, msg="silent when absent or zero")
}
