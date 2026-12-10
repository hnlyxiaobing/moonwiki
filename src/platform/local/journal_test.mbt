// Blackbox L0 tests for platform:local journal persistence.

///|
async fn open_journal_or_fail(path : String) -> @local.Journal {
  match @local.Journal::open(path) {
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
async test "journal rejects an oversized file with an error" {
  let dir = temp_dir("moonwiki-journal-budget-")
  defer @fs.remove(dir, recursive=true, allow_missing=true)
  let path = dir + "/journal.log"
  @fs.write_text(path, "0\twrite\ta.md\n", create_mode=@fs.CreateNew)
  match @local.Journal::open(path, max_bytes=4) {
    Ok(_) => fail("oversized journal must be rejected")
    Err(e) => assert_true(e is @local.Io(_), msg=e.message())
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
