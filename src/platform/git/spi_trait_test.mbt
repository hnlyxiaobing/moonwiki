// Blackbox L0 tests for the frozen `api:spi@v2` GitAccess implementation.

///|
fn[A : @spi.GitAccess] spi_prepare(
  access : A,
  source : @spi.Source,
  pol : @spi.InventoryPolicy,
  cancel : @spi.FakeCancellationToken,
) -> Result[@spi.SnapshotHandle, @spi.SpiError] {
  access.prepare(source, pol, cancel)
}

///|
fn[A : @spi.GitAccess] spi_manifest(
  access : A,
  snapshot : @spi.SnapshotHandle,
) -> Result[@spi.ManifestStream, @spi.SpiError] {
  access.manifest(snapshot)
}

///|
fn[A : @spi.GitAccess] spi_read(
  access : A,
  snapshot : @spi.SnapshotHandle,
  path : String,
  byte_limit : Int32,
) -> Result[@spi.ReadOutput, @spi.SpiError] {
  access.read(snapshot, path, byte_limit)
}

///|
fn[A : @spi.GitAccess] spi_compare(
  access : A,
  previous : @spi.SnapshotHandle,
  current : @spi.SnapshotHandle,
) -> Result[@spi.ChangeCandidates?, @spi.SpiError] {
  access.compare(previous, current)
}

///|
fn[A : @spi.GitAccess] spi_churn(
  access : A,
  snapshot : @spi.SnapshotHandle,
  window : String,
) -> Result[@spi.ChurnData?, @spi.SpiError] {
  access.churn(snapshot, window)
}

///|
test "GitCliAccess satisfies the frozen GitAccess SPI for all five methods" {
  let steps = prepare_steps("commit-1")
  steps.push(step("cat-file blob h-a", "0123456789"))
  steps.push(step("diff --name-status -z", "M\u{0}README.md\u{0}"))
  steps.push(step("log --since=1w", "src/a.mbt\u{0}README.md\u{0}\u{0}"))
  let (access, calls) = scripted_access(steps)
  let source = local_source("repo", "")
  let handle = match spi_prepare(access, source, allow_all(), token()) {
    Ok(h) => h
    Err(e) => abort("spi prepare: " + e.message())
  }
  let stream = match spi_manifest(access, handle) {
    Ok(s) => s
    Err(e) => abort("spi manifest: " + e.message())
  }
  assert_true(manifest_paths(stream).length() == 5, msg="spi manifest entries")
  let out = match spi_read(access, handle, "src/a.mbt", 4) {
    Ok(o) => o
    Err(e) => abort("spi read: " + e.message())
  }
  assert_true(out.byte_length() == 4, msg="spi read length")
  assert_true(out.truncated(), msg="spi read truncation")
  let changes = match spi_compare(access, handle, handle) {
    Ok(Some(c)) => c
    Ok(None) => abort("spi compare returned None")
    Err(e) => abort("spi compare: " + e.message())
  }
  assert_true(changes.modified.length() == 1, msg="spi compare modified")
  let churn = match spi_churn(access, handle, "1w") {
    Ok(Some(c)) => c
    Ok(None) => abort("spi churn returned None")
    Err(e) => abort("spi churn: " + e.message())
  }
  assert_true(churn.change_count == 2, msg="spi churn count")
  assert_true(calls.length() == 5, msg="prepare x2 calls plus three plumbing")
}
