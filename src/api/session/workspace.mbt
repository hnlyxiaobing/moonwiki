///|
pub let workspace_manifest_file : String = @workspace.WORKSPACE_MANIFEST_FILE

///|
pub type WorkspaceMember = @workspace.WorkspaceMember

///|
pub type WorkspaceManifest = @workspace.WorkspaceManifest

///|
pub type WorkspaceSearchHit = @workspace.WorkspaceSearchHit

///|
pub type WorkspaceMemberHits = @workspace.WorkspaceMemberHits

///|
pub type MemberCoverage = @workspace.MemberCoverage

///|
pub type WorkspaceCoverageSummary = @workspace.WorkspaceCoverageSummary

///|
pub fn parse_workspace_manifest(
  text : String,
) -> Result[WorkspaceManifest, String] {
  @workspace.parse_workspace_manifest(text)
}

///|
pub fn merge_workspace_hits(
  inputs : Array[WorkspaceMemberHits],
  limit : Int32,
) -> Array[WorkspaceSearchHit] {
  @workspace.merge_workspace_hits(inputs, limit)
}

///|
pub fn parse_workspace_member_coverage(
  member_id : String,
  text : String,
) -> Result[MemberCoverage, String] {
  @workspace.parse_member_coverage(member_id, text)
}

///|
pub fn aggregate_workspace_coverage(
  included : Array[MemberCoverage],
  missing_members : Array[String],
) -> Result[WorkspaceCoverageSummary, String] {
  @workspace.aggregate_workspace_coverage(included, missing_members)
}

///|
pub fn search_hit_symbol(heading_path : Array[String], text : String) -> String {
  @retrieval.symbol_from_parts(heading_path, text)
}
