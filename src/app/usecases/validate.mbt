// `validate` use case: validate generated wiki pages (architecture §6.3).
//
// Always runs markdown link/structure validation, Mermaid fence validation and
// (when present) rendered frontmatter shape validation. Reference validation
// (document.validate_references) runs only when a snapshot, a non-empty
// evidence list AND a parseable PageIr JSON are all supplied. When those
// preconditions are missing for a page that page is marked `unverified` (and
// the report carries `unverified = true`), so the use case never claims a full
// pass it did not perform (architecture §6.3). Zero model, zero network.

///|
/// Package root scope of a canonical page id: `overview` is the repository root
/// page, every other page id is its package root (module page).
fn page_scope_root(page_id : String) -> String {
  if page_id.length() == 0 || page_id == "overview" {
    ""
  } else {
    page_id
  }
}

///|
/// Validate a batch of pages. Reference validation is `unverified` whenever it
/// cannot run: `options.snapshot = None`, an empty `options.evidence`, or a page
/// without parseable `ir_json` all leave that page (and the report) unverified.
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
  // Reference validation can only run when a snapshot AND a non-empty
  // evidence pool are supplied. When either is missing every page is
  // `unverified`, so validate never claims a pass it did not perform
  // (architecture §6.3).
  let refs_possible = match options.snapshot {
    None => false
    Some(_) => options.evidence.length() > 0
  }
  let mut any_unverified = false
  let page_results : Array[PageValidationResult] = []
  let mut merged = @document.ValidationReport::empty()
  for page in options.pages {
    match check_cancel(cancel) {
      Err(e) => return Err(e)
      _ => ()
    }
    // Link + structure + Mermaid validation always runs; rendered frontmatter
    // is validated by shape whenever the page carries a leading block.
    let link_report = @document.validate_markdown_links(
      page.markdown,
      options.allowed_paths,
    )
    let mermaid_report = @document.validate_markdown_mermaid(page.markdown)
    let frontmatter_report = @document.validate_rendered_frontmatter_if_present_shape(
      page.markdown,
    )
    // Reference validation runs only with a snapshot + evidence + parseable
    // IR. `verified` records whether it actually ran for this page; when it
    // could not run the page is reported `unverified`.
    let (ref_report, verified) = match options.snapshot {
      None => (@document.ValidationReport::empty(), false)
      Some(snap) =>
        if options.evidence.length() == 0 {
          (@document.ValidationReport::empty(), false)
        } else {
          match page.ir_json {
            None => (@document.ValidationReport::empty(), false)
            Some(json) =>
              match @document.PageIr::parse_json(json) {
                Ok(ir) =>
                  (
                    @document.validate_references_with_available_sources(
                      ir,
                      snap,
                      options.evidence,
                      page_available_sources(
                        snap,
                        page_scope_root(ir.page_id()),
                      ),
                    ),
                    true,
                  )
                Err(_) => (@document.ValidationReport::empty(), false)
              }
          }
        }
    }
    let page_unverified = !verified
    let page_merged = link_report
      .merge(ref_report)
      .merge(mermaid_report)
      .merge(frontmatter_report)
    merged = merged.merge(page_merged)
    if page_unverified {
      any_unverified = true
    }
    page_results.push(PageValidationResult::{
      page_id: page.page_id,
      is_ok: page_merged.is_ok(),
      error_count: page_merged.errors().length(),
      warning_count: page_merged.warnings().length(),
      unverified: page_unverified,
    })
  }
  Ok(ValidateReport::{
    run_id: options.run_id,
    merged,
    page_results,
    is_ok: merged.is_ok(),
    unverified: !refs_possible || any_unverified,
  })
}
