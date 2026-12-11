// Blackbox L0 tests for platform:local journal persistence.

///|
async fn open_journal_or_fail(
  path : String,
  max_bytes~ : Int32 = 16777216,
) -> @local.Journal {
  match @local.Journal::open(path, max_bytes~) {
    Ok(journal) => journal
    Err(e) => fail("cannot open journal: " + e.message())
  }
}

///|
async test "journal starts empty when the file does not exist" {
  let dir = temp_dir("moonwiki-journal-empty-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let journal = open_journal_or_fail(dir + "/journal.log")
  inspect(journal.length(), content="0")
  inspect(journal.next_seq(), content="0")
  assert_false(@fs.exists(dir + "/journal.log"))
}

///|
async test "journal appends and reloads records in order" {
  let dir = temp_dir("moonwiki-journal-roundtrip-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  let journal = open_journal_or_fail(path)
  match journal.append("write", "a.md") {
    Ok(record) => inspect(record.seq, content="0")
    Err(e) => fail("append failed: " + e.message())
  }
  match journal.append("commit", "state.json") {
    Ok(record) => inspect(record.seq, content="1")
    Err(e) => fail("append failed: " + e.message())
  }
  inspect(journal.length(), content="2")
  let reloaded = open_journal_or_fail(path)
  inspect(reloaded.length(), content="2")
  let entries = reloaded.entries()
  inspect(entries[0].kind, content="write")
  inspect(entries[0].payload, content="a.md")
  inspect(entries[1].kind, content="commit")
  inspect(entries[1].payload, content="state.json")
  inspect(reloaded.next_seq(), content="2")
}

///|
async test "journal escapes tabs and newlines in payloads" {
  let dir = temp_dir("moonwiki-journal-escape-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  let journal = open_journal_or_fail(path)
  match journal.append("note", "line1\nline2\twith tab\\end") {
    Ok(_) => ()
    Err(e) => fail("append failed: " + e.message())
  }
  let reloaded = open_journal_or_fail(path)
  inspect(reloaded.length(), content="1")
  inspect(reloaded.entries()[0].payload, content="line1\nline2\twith tab\\end")
}

///|
async test "journal rejects a corrupt line instead of dropping it" {
  let dir = temp_dir("moonwiki-journal-corrupt-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  @fs.write_text(
    path,
    "0\twrite\ta.md\nbroken line\n",
    create_mode=@fs.CreateNew,
  )
  match @local.Journal::open(path) {
    Ok(_) => fail("corrupt journal must be rejected")
    Err(e) => {
      assert_true(e is @local.Corrupt(_, 2), msg=e.message())
      assert_true(e.message().contains("line 2"), msg=e.message())
    }
  }
}

///|
async test "journal rejects non-increasing sequence numbers" {
  let dir = temp_dir("moonwiki-journal-seq-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  @fs.write_text(
    path,
    "1\twrite\ta.md\n1\twrite\tb.md\n",
    create_mode=@fs.CreateNew,
  )
  match @local.Journal::open(path) {
    Ok(_) => fail("duplicate sequence must be rejected")
    Err(e) => assert_true(e is @local.Corrupt(_, 2), msg=e.message())
  }
}

///|
async test "journal recovers from a stale temporary file" {
  let dir = temp_dir("moonwiki-journal-stale-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  let journal = open_journal_or_fail(path)
  match journal.append("write", "a.md") {
    Ok(_) => ()
    Err(e) => fail("append failed: " + e.message())
  }
  // Simulate a writer that crashed between temp write and rename.
  @fs.write_text(
    path + ".tmp",
    "half-written",
    create_mode=@fs.CreateOrTruncate,
  )
  let reloaded = open_journal_or_fail(path)
  inspect(reloaded.length(), content="1")
  inspect(reloaded.entries()[0].payload, content="a.md")
  assert_false(@fs.exists(path + ".tmp"))
}

///|
async test "journal rejects an invalid record before writing anything" {
  let dir = temp_dir("moonwiki-journal-invalid-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  let journal = open_journal_or_fail(path)
  match journal.append("", "payload") {
    Ok(_) => fail("empty kind must be rejected")
    Err(e) => assert_true(e is @local.InvalidRecord(_), msg=e.message())
  }
  match journal.append("note", "null\u{0}byte") {
    Ok(_) => fail("NUL payload must be rejected")
    Err(e) => assert_true(e is @local.InvalidRecord(_), msg=e.message())
  }
  inspect(journal.length(), content="0")
  assert_false(@fs.exists(path))
}

///|
async test "journal rejects an oversized file before reading it" {
  let dir = temp_dir("moonwiki-journal-budget-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  @fs.write_text(path, "0\twrite\ta.md\n", create_mode=@fs.CreateNew)
  match @local.Journal::open(path, max_bytes=4) {
    Ok(_) => fail("oversized journal must be rejected")
    Err(e) => assert_true(e is @local.TooLarge(4, _), msg=e.message())
  }
}

///|
async test "journal entries accessor returns an independent copy" {
  let dir = temp_dir("moonwiki-journal-copy-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  let journal = open_journal_or_fail(path)
  match journal.append("write", "a.md") {
    Ok(_) => ()
    Err(e) => fail("append failed: " + e.message())
  }
  let entries = journal.entries()
  entries.clear()
  inspect(journal.length(), content="1")
}

///|
async test "journal rejects unescaped C0 payloads so every record round-trips" {
  let dir = temp_dir("moonwiki-journal-c0-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  let journal = open_journal_or_fail(path)
  match journal.append("write", "a.md") {
    Ok(_) => ()
    Err(e) => fail("append failed: " + e.message())
  }
  match journal.append("note", "bad\u{1}byte") {
    Ok(_) => fail("C0 control byte must be rejected")
    Err(e) => assert_true(e is @local.InvalidRecord(_), msg=e.message())
  }
  match journal.append("note", "vertical\u{0B}tab") {
    Ok(_) => fail("VT control byte must be rejected")
    Err(e) => assert_true(e is @local.InvalidRecord(_), msg=e.message())
  }
  // The previously acknowledged record is still readable.
  let reloaded = open_journal_or_fail(path)
  inspect(reloaded.length(), content="1")
  inspect(reloaded.entries()[0].payload, content="a.md")
}

///|
async test "journal append enforces the open-time byte budget" {
  let dir = temp_dir("moonwiki-journal-append-budget-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  let journal = open_journal_or_fail(path, max_bytes=40)
  match journal.append("write", "a.md") {
    Ok(_) => ()
    Err(e) => fail("append failed: " + e.message())
  }
  let mut long_payload = ""
  for _ in 0..<40 {
    long_payload = long_payload + "x"
  }
  match journal.append("write", long_payload) {
    Ok(_) => fail("append above the byte budget must be rejected")
    Err(e) => assert_true(e is @local.TooLarge(40, _), msg=e.message())
  }
  // The rejected record is not visible and the journal stays readable.
  let reloaded = open_journal_or_fail(path, max_bytes=40)
  inspect(reloaded.length(), content="1")
}

///|
async test "journal rejects raw control characters in a stored line" {
  let dir = temp_dir("moonwiki-journal-raw-control-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  @fs.write_text(path, "0\twrite\ta\u{1}.md\n", create_mode=@fs.CreateNew)
  match @local.Journal::open(path) {
    Ok(_) => fail("raw control character must be rejected")
    Err(e) => assert_true(e is @local.Corrupt(_, 1), msg=e.message())
  }
}

///|
async test "journal rejects unknown and dangling escapes" {
  let dir = temp_dir("moonwiki-journal-escape-errors-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let unknown = dir + "/unknown.log"
  @fs.write_text(unknown, "0\twrite\ta\\q.md\n", create_mode=@fs.CreateNew)
  match @local.Journal::open(unknown) {
    Ok(_) => fail("unknown escape must be rejected")
    Err(e) => assert_true(e is @local.Corrupt(_, 1), msg=e.message())
  }
  let dangling = dir + "/dangling.log"
  @fs.write_text(dangling, "0\twrite\ta.md\\\n", create_mode=@fs.CreateNew)
  match @local.Journal::open(dangling) {
    Ok(_) => fail("dangling escape must be rejected")
    Err(e) => assert_true(e is @local.Corrupt(_, 1), msg=e.message())
  }
}

///|
async test "journal normalizes CRLF line endings on read" {
  let dir = temp_dir("moonwiki-journal-crlf-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  // A Windows checkout/editor may have converted the journal to CRLF; the
  // records must still parse instead of being reported as corrupt.
  @fs.write_text(
    path,
    "0\twrite\ta.md\r\n1\tcommit\tstate.json\r\n",
    create_mode=@fs.CreateNew,
  )
  let reloaded = open_journal_or_fail(path)
  inspect(reloaded.length(), content="2")
  inspect(reloaded.entries()[0].kind, content="write")
  inspect(reloaded.entries()[0].payload, content="a.md")
  inspect(reloaded.entries()[1].payload, content="state.json")
}
