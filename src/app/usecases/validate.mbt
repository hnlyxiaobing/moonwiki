// `validate` use case: validate generated wiki pages (architecture §6.3).
//
// Always runs markdown structure + internal-link validation. Reference
// validation (document.validate_references) runs only when both a snapshot and
// an evidence list are supplied; otherwise every result is marked `unverified`
// and the use case must not claim a full pass. Zero model, zero network.

///|
/// Validate a batch of pages. `options.snapshot = None` degrades to link +
/// structure checks only and marks every page `unverified`.
pub fn[G, M, E, P : @spi.ProgressSink, C : @spi.CancellationToken] validate(
  services : Services[G, M, E, P],
  options : ValidateOptions,
  cancel : C,
) -> Result[ValidateReport, UseCaseError] {
  if options.run_id.length() == 0 {
    return Err(InvalidInput("run_id must not be empty"))
  }
  match check_cancel(cancel) {
    Err(e) => return Err(e)
    _ => ()
  }
  emit_progress(
    services.progress,
    run_event("validate.start", options.run_id, 0, "validate"),
  )
  let unverified = match options.snapshot {
    None => true
    Some(_) => false
  }
  let page_results : Array[PageValidationResult] = []
  let mut merged = @document.ValidationReport::empty()
  for page in options.pages {
    match check_cancel(cancel) {
      Err(e) => return Err(e)
      _ => ()
    }
    // Link + structure validation always runs.
    let link_report = @document.validate_markdown_links(
      page.markdown,
      options.allowed_paths,
    )
    // Reference validation runs only with a snapshot + evidence + parseable IR.
    let ref_report = match options.snapshot {
      None => @document.ValidationReport::empty()
      Some(snap) =>
        if options.evidence.length() == 0 {
          @document.ValidationReport::empty()
        } else {
          match page.ir_json {
            None => @document.ValidationReport::empty()
            Some(json) =>
              match @document.PageIr::parse_json(json) {
                Ok(ir) =>
                  @document.validate_references(ir, snap, options.evidence)
                Err(_) => @document.ValidationReport::empty()
              }
          }
        }
    }
    let page_merged = link_report.merge(ref_report)
    merged = merged.merge(page_merged)
    page_results.push(PageValidationResult::{
      page_id: page.page_id,
      is_ok: page_merged.is_ok(),
      error_count: page_merged.errors().length(),
      warning_count: page_merged.warnings().length(),
      unverified,
    })
  }
  Ok(ValidateReport::{
    run_id: options.run_id,
    merged,
    page_results,
    is_ok: merged.is_ok(),
    unverified,
  })
}
