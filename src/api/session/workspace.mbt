// Additive workspace read-only aggregation surface (ADR-067, api:session@v2
// additive only). All business rules live in core/workspace (pure functions);
// this file exposes them through the api re-export wall so `cli` never imports
// core directly.

///|
/// Workspace manifest file name (`.moonwiki-workspace.toml`) at a workspace
/// root.
pub let workspace_manifest_file : String = @workspace.WORKSPACE_MANIFEST_FILE

///|
/// One validated workspace member (re-exported from core/workspace, ADR-067).
pub type WorkspaceMember = @workspace.WorkspaceMember

///|
/// Parsed workspace manifest (re-exported from core/workspace, ADR-067).
pub type WorkspaceManifest = @workspace.WorkspaceManifest

///|
/// Cross-member search hit (re-exported from core/workspace, ADR-067).
pub type WorkspaceSearchHit = @workspace.WorkspaceSearchHit

///|
/// One member's search hit group (re-exported from core/workspace, ADR-067).
pub type WorkspaceMemberHits = @workspace.WorkspaceMemberHits

///|
/// One member's scalar coverage counts (re-exported, ADR-067).
pub type MemberCoverage = @workspace.MemberCoverage

///|
/// Aggregated workspace coverage summary (re-exported, ADR-067).
pub type WorkspaceCoverageSummary = @workspace.WorkspaceCoverageSummary

///|
/// Parse and validate `.moonwiki-workspace.toml` text (pure, ADR-067).
pub fn parse_workspace_manifest(
  text : String,
) -> Result[WorkspaceManifest, String] {
  @workspace.parse_workspace_manifest(text)
}

///|
/// Deterministically merge per-member hits and keep the first `limit` hits
/// (score desc; member id, path, start_line asc; pure, ADR-067).
pub fn merge_workspace_hits(
  inputs : Array[WorkspaceMemberHits],
  limit : Int32,
) -> Array[WorkspaceSearchHit] {
  @workspace.merge_workspace_hits(inputs, limit)
}

///|
/// Parse one member's `coverage.json` scalar counts (pure, ADR-067).
pub fn parse_workspace_member_coverage(
  member_id : String,
  text : String,
) -> Result[MemberCoverage, String] {
  @workspace.parse_member_coverage(member_id, text)
}

///|
/// Aggregate included member coverages with ADR-042 denominators (pure,
/// ADR-067).
pub fn aggregate_workspace_coverage(
  included : Array[MemberCoverage],
  missing_members : Array[String],
) -> Result[WorkspaceCoverageSummary, String] {
  @workspace.aggregate_workspace_coverage(included, missing_members)
}
