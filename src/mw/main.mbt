// Thin `mw` entry: delegate everything to the cli package so the installed
// binary has the product name without duplicating argument/exit-code logic.

///|
fn main {
  @cli.run_main()
}
