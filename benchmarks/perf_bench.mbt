///|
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
const PERF_LINE : String = "the quick brown fox jumps over the lazy dog"

///|
test "bench: normalize_newlines (LF-only, 1 MB)" (b : @bench.T) {
  let text = perf_document(25000, PERF_LINE, "\n")
  b.bench(() => b.keep(@local.normalize_newlines(text)))
}

///|
test "bench: normalize_newlines (LF-only, 4.7 MB)" (b : @bench.T) {
  let text = perf_document(118000, PERF_LINE, "\n")
  b.bench(() => b.keep(@local.normalize_newlines(text)))
}

///|
test "bench: normalize_newlines (CRLF, 64 KB)" (b : @bench.T) {
  let text = perf_document(1600, PERF_LINE, "\r\n")
  b.bench(() => b.keep(@local.normalize_newlines(text)))
}

///|
test "bench: normalize_newlines (CRLF, 4.7 MB)" (b : @bench.T) {
  let text = perf_document(118000, PERF_LINE, "\r\n")
  b.bench(() => b.keep(@local.normalize_newlines(text)))
}

///|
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
