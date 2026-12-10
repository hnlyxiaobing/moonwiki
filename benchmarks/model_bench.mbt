///|
/// Fixed micro-benchmarks for `core:model@v1` hot paths.
///
/// These are baselines, not claims. Every number reported by `moon bench` is
/// machine-dependent; compare interleaved runs on the same machine only.
/// Run with: `moon bench -p benchmarks --release`

///|
fn bench_path(p : String) -> @model.RepoPath {
  match @model.RepoPath::parse(p) {
    Ok(x) => x
    Err(_) => abort("invalid bench fixture path")
  }
}

///|
fn bench_entry(i : Int32) -> @model.FileEntry {
  match
    @model.FileEntry::make(
      bench_path("src/pkg\{i}/mod\{i}.mbt"),
      100,
      "moonbit",
      @model.FileKind::Source,
      "h\{i}",
      true,
      None,
      @model.Sensitivity::Normal,
    ) {
    Ok(x) => x
    Err(_) => abort("invalid bench fixture entry")
  }
}

///|
fn bench_entries(n : Int32) -> Array[@model.FileEntry] {
  let entries : Array[@model.FileEntry] = []
  for i in 0..<n {
    entries.push(bench_entry(i))
  }
  entries
}

///|
fn bench_snapshot(n : Int32) -> @model.Snapshot {
  match
    @model.Snapshot::make(
      "snap-bench",
      None,
      @model.SourceKind::LocalDirectory,
      "",
      "policy-h",
      "manifest-h",
      bench_entries(n),
    ) {
    Ok(x) => x
    Err(_) => abort("invalid bench fixture snapshot")
  }
}

///|
test "bench: RepoPath::compare" (b : @bench.T) {
  let a = bench_path("src/core/model/enums.mbt")
  let c = bench_path("src/core/model/snapshot.mbt")
  b.bench(() => b.keep(a.compare(c)))
}

///|
/// Baseline for the current linear `find_entry` scan over 10_000 entries.
/// Re-run after any index/binary-search change to prove the delta.
test "bench: Snapshot::find_entry (10k entries)" (b : @bench.T) {
  let snap = bench_snapshot(10000)
  let target = bench_path("src/pkg9999/mod9999.mbt")
  b.bench(() => b.keep(snap.find_entry(target)))
}

///|
/// Baseline for snapshot construction (sort + duplicate check) at 10_000 entries.
test "bench: Snapshot::make (10k entries)" (b : @bench.T) {
  let entries = bench_entries(10000)
  b.bench(() => {
    let snap = match
      @model.Snapshot::make(
        "snap-bench",
        None,
        @model.SourceKind::LocalDirectory,
        "",
        "policy-h",
        "manifest-h",
        entries.copy(),
      ) {
      Ok(x) => x
      Err(_) => abort("invalid bench fixture snapshot")
    }
    b.keep(snap.entry_count())
  })
}
