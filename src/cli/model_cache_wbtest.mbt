// Whitebox tests for --no-cache flag conversion across generate/update routes.

///|
test "--no-cache survives generate-scope-changed and update flag conversion" {
  let generate_flags = GenerateFlags::{
    ..dry_generate_flags("/tmp/repo"),
    no_cache: true,
  }
  let update_flags = update_flags_of_generate(generate_flags)
  assert_true(
    update_flags.no_cache,
    msg="generate --scope changed keeps --no-cache for the update route",
  )
  let update_flags_direct = UpdateFlags::{
    ..dry_update_flags("/tmp/repo"),
    no_cache: true,
  }
  let back_to_generate = generate_flags_of_update(update_flags_direct)
  assert_true(
    back_to_generate.no_cache,
    msg="update model assembly keeps --no-cache",
  )
}
