// Shared fixtures for the blackbox L0 test package.
//
// Every test uses its own system temporary directory; no test depends on the
// developer machine's layout and no test touches the network.

///|
async fn temp_dir(prefix : String) -> String {
  @fs.tmpdir(prefix~)
}

///|
async fn read_text_or_fail(path : String) -> String {
  match @local.read_text_bounded(path, 1048576) {
    Ok(text) => text
    Err(e) => fail("cannot read back " + path + ": " + e.message())
  }
}
