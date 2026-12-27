///|
test "artifact contract: state v1 output keeps required fields and accepts additive fields" {
  let state = match @session.parse_workspace_state(state_min_json()) {
    Ok(value) => value
    Err(e) => abort("state fixture: " + e.message())
  }
  let text = state.to_json()
  assert_eq(text, state_min_json())
  assert_true(!text.contains("\r"), msg="state uses LF")
  for
    key in [
      "\"schema_version\":1", "\"commit\":null", "\"snapshot_id\":\"snap-1\"", "\"last_complete_commit\":null",
      "\"complete\":false", "\"plan_hash\":\"plan-1\"", "\"generation_policy_hash\":\"policy-1\"",
      "\"prompt_version\":\"page-json@1\"", "\"index_schema\":1", "\"citation_policy\":null",
      "\"commit_reason\":null", "\"pages\":{}",
    ] {
    assert_true(text.contains(key), msg="state missing " + key)
  }
  let additive = state_replace(
    state_min_json(),
    "{\"schema_version\":1,",
    "{\"schema_version\":1,\"future_minor_field\":{\"additive\":true},",
  )
  match @session.parse_workspace_state(additive) {
    Ok(parsed) => {
      assert_true(parsed.schema_version == 1, msg="additive field keeps v1")
      assert_eq(parsed.snapshot_id, "snap-1")
    }
    Err(e) => abort("additive state field must be tolerated: " + e.message())
  }
  let future = state_replace(
    state_min_json(),
    "\"schema_version\":1",
    "\"schema_version\":2",
  )
  match @session.parse_workspace_state(future) {
    Ok(_) => abort("future state schema must be rejected")
    Err(_) => ()
  }
}
