// Whitebox tests for per-line stdout flushing (NDJSON streaming to consumers
// such as the VS Code client). `println` is block-buffered when stdout is a
// pipe, so the CLI flushes stdout after each `out` line.

///|
test "stdio_with_flush flushes after every out line and preserves channel order" {
  let events : Array[String] = []
  let io = stdio_with_flush(
    fn(s : String) { events.push("out:" + s) },
    fn(s : String) { events.push("err:" + s) },
    fn(s : String) { events.push("status:" + s) },
    fn() { events.push("flush") },
  )
  io.out("line1")
  io.out("line2")
  io.err("boom")
  io.status("progress")
  assert_eq(events, [
    "out:line1", "flush", "out:line2", "flush", "err:boom", "status:progress",
  ])
}

///|
test "real_stdio is wired to the native stdout flush stub" {
  let io = real_stdio()
  io.out("moonwiki-stdio-flush-wbtest")
  io.err("moonwiki-stdio-flush-wbtest-err")
}
