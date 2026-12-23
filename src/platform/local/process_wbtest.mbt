// Whitebox L0 regression for the ADR-029 concurrent process batch transport.

///|
test "run_process_batch waits for all slots and returns slot-aligned stdout" {
  let jobs : Array[String] = ["", ""]
  let env : Map[String, String] = Map([])
  let results = run_process_batch("git", ["--version"], jobs, env, 10_000, 2, fn() {
    false
  })
  inspect(results.length(), content="2")
  let mut index = 0
  while index < results.length() {
    match results[index] {
      Ok(stdout) =>
        assert_true(
          stdout.contains("git version"),
          msg="git --version output: " + stdout,
        )
      Err(error) => fail("expected worker batch success: " + error.message())
    }
    index = index + 1
  }
}

///|
test "run_process_batch marks undispatched slots cancelled when pre-cancelled" {
  let jobs : Array[String] = ["a", "b"]
  let env : Map[String, String] = Map([])
  let results = run_process_batch("git", ["--version"], jobs, env, 10_000, 2, fn() {
    true
  })
  inspect(results.length(), content="2")
  for result in results {
    match result {
      Err(WorkerCancelled) => ()
      Ok(_) => fail("pre-cancelled batch must not run a process")
      Err(other) => fail("unexpected batch error: " + other.message())
    }
  }
}
