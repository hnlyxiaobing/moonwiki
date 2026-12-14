// Deterministic micro-benchmarks for the wiki-generation hot paths
// (PERF-00 / M0 of the performance plan).
//
// These are regression baselines, not claims: every number is machine
// dependent, so compare interleaved runs on the same machine and build mode.
//
// Run with:
//   moon bench -p benchmarks --release
//
// The cases mirror the shapes that were measured on the reference repository
// (~4.7 MB of chunk text, ~40-character lines): newline normalization over
// LF-only artifacts (the publish fast path) and over CR-heavy input (the
// linear rebuild fallback), plus chunking of a heading-rich document (which
// exercises UTF-8 byte accounting, line splitting and joining).

///|
/// A document of `n` lines, each `line`, joined with `sep` and without a
/// trailing separator.
fn perf_document(n : Int32, line : String, sep : String) -> String {
  let buf = StringBuilder()
  for i in 0..<n {
    if i > 0 {
      buf.write_string(sep)
    }
    buf.write_string(line)
  }
  buf.to_string()
}

///|
/// One reference-shaped line (about 40 ASCII characters).
const PERF_LINE : String = "the quick brown fox jumps over the lazy dog"

///|
/// LF-only input: the publish fast path must scan once and return the same
/// string without copying.
test "bench: normalize_newlines (LF-only, 1 MB)" (b : @bench.T) {
  let text = perf_document(25000, PERF_LINE, "\n")
  b.bench(() => b.keep(@local.normalize_newlines(text)))
}

///|
/// LF-only input at artifact scale (~4.7 MB, the reference `chunks.jsonl`).
test "bench: normalize_newlines (LF-only, 4.7 MB)" (b : @bench.T) {
  let text = perf_document(118000, PERF_LINE, "\n")
  b.bench(() => b.keep(@local.normalize_newlines(text)))
}

///|
/// CRLF input: the fallback path must rebuild once, still linearly.
test "bench: normalize_newlines (CRLF, 64 KB)" (b : @bench.T) {
  let text = perf_document(1600, PERF_LINE, "\r\n")
  b.bench(() => b.keep(@local.normalize_newlines(text)))
}

///|
/// CRLF input at artifact scale. The pre-PERF-01 implementation appended one
/// character at a time and could not finish this size; keep this case as the
/// regression guard for the linear rebuild.
test "bench: normalize_newlines (CRLF, 4.7 MB)" (b : @bench.T) {
  let text = perf_document(118000, PERF_LINE, "\r\n")
  b.bench(() => b.keep(@local.normalize_newlines(text)))
}

///|
/// A heading-rich Markdown document: heading tracking allocates per line and
/// every line goes through UTF-8 byte accounting.
fn perf_markdown(sections : Int32) -> String {
  let buf = StringBuilder()
  for i in 0..<sections {
    buf.write_string("## Section ")
    buf.write_string(i.to_string())
    buf.write_char('\n')
    for j in 0..<8 {
      buf.write_string("- item ")
      buf.write_string(j.to_string())
      buf.write_string(" of section ")
      buf.write_string(i.to_string())
      buf.write_string(" with enough text to look like prose\n")
    }
    buf.write_char('\n')
  }
  buf.to_string()
}

///|
/// Chunk a Markdown document with the documented default policy.
test "bench: chunk_file (markdown, 400 sections)" (b : @bench.T) {
  let text = perf_markdown(400)
  let input = match
    @retrieval.ChunkInput::make(
      perf_path("docs/guide.md"),
      "markdown",
      @model.FileKind::Documentation,
      "sha256:perf",
      text,
    ) {
    Ok(x) => x
    Err(_) => abort("invalid bench chunk input")
  }
  let policy = @retrieval.ChunkPolicy::default()
  b.bench(() => b.keep(@retrieval.chunk_file(input, policy)))
}

///|
/// Chunk a CJK source file: every line is multi-byte, so this isolates the
/// UTF-8 byte accounting from ASCII fast paths.
test "bench: chunk_file (CJK source, 1200 lines)" (b : @bench.T) {
  let line = "  let 值 = 计算(参数) // 中文注释用于字节预算"
  let text = perf_document(1200, line, "\n")
  let input = match
    @retrieval.ChunkInput::make(
      perf_path("src/perf.mbt"),
      "moonbit",
      @model.FileKind::Source,
      "sha256:perf",
      text,
    ) {
    Ok(x) => x
    Err(_) => abort("invalid bench chunk input")
  }
  let policy = @retrieval.ChunkPolicy::default()
  b.bench(() => b.keep(@retrieval.chunk_file(input, policy)))
}

///|
fn perf_path(p : String) -> @model.RepoPath {
  match @model.RepoPath::parse(p) {
    Ok(x) => x
    Err(_) => abort("invalid bench fixture path")
  }
}
