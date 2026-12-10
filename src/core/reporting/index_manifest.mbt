// `.moonwiki/index/manifest.json` contract (core:reporting@v1).
//
// The field set matches product spec §8.4 and the architecture output table:
// schema version, credential-free repository URL, commit, generated_at, file
// and chunk statistics, languages, index mode, optional embedding model and a
// completion flag. Serialization uses a fixed field order and canonical
// sorting, so the same input yields byte-equal JSON.

///|
/// The `index/manifest.json` schema version emitted by this package.
pub const INDEX_SCHEMA_VERSION : Int32 = 1

///|
/// The retrieval mode recorded in the index manifest.
#derive(Eq, Debug)
pub(all) enum IndexMode {
  /// Lexical BM25 index only.
  Bm25
  /// BM25 plus embedding vectors.
  Hybrid
}

///|
/// The canonical lowercase spelling of an index mode (`bm25` / `hybrid`).
pub fn IndexMode::to_string(self : IndexMode) -> String {
  match self {
    Bm25 => "bm25"
    Hybrid => "hybrid"
  }
}

///|
/// The index manifest written as the final commit marker for `.moonwiki/index`.
///
/// Invariants enforced by `make`:
/// - `schema_version` is `INDEX_SCHEMA_VERSION`;
/// - `repo_url` is non-blank, control-free and carries no user-info
///   credentials;
/// - `commit`, when present, is non-blank and control-free; a local-directory
///   index may omit it rather than fabricate one;
/// - `generated_at` is non-blank and control-free;
/// - `file_count` and `chunk_count` are non-negative;
/// - `languages` are non-blank, control-free, sorted and duplicate-free;
/// - `embedding_model` is present exactly when `index_mode` is `Hybrid`.
#derive(Eq, Debug)
pub struct IndexManifest {
  schema_version : Int32
  repo_url : String
  commit : String?
  generated_at : String
  file_count : Int32
  chunk_count : Int32
  languages : Array[String]
  index_mode : IndexMode
  embedding_model : String?
  complete : Bool
}

///|
/// Construct a validated index manifest.
pub fn IndexManifest::make(
  schema_version : Int32,
  repo_url : String,
  commit : String?,
  generated_at : String,
  file_count : Int32,
  chunk_count : Int32,
  languages : Array[String],
  index_mode : IndexMode,
  embedding_model : String?,
  complete : Bool,
) -> Result[IndexManifest, ReportingError] {
  if schema_version != INDEX_SCHEMA_VERSION {
    return Err(UnsupportedSchemaVersion(schema_version))
  }
  match require_text(repo_url, "index.repo_url") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if url_has_credentials(repo_url) {
    return Err(CredentialInUrl)
  }
  match require_optional_text(commit, "index.commit") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match require_text(generated_at, "index.generated_at") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if file_count < 0 {
    return Err(NegativeValue("index.file_count"))
  }
  if chunk_count < 0 {
    return Err(NegativeValue("index.chunk_count"))
  }
  let languages = match normalize_names(languages, "index.languages") {
    Ok(values) => values
    Err(e) => return Err(e)
  }
  match require_optional_text(embedding_model, "index.embedding_model") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match index_mode {
    Hybrid =>
      match embedding_model {
        Some(_) => ()
        None => return Err(InconsistentIndexMode("hybrid"))
      }
    Bm25 =>
      match embedding_model {
        Some(_) => return Err(InconsistentIndexMode("bm25"))
        None => ()
      }
  }
  Ok(IndexManifest::{
    schema_version,
    repo_url,
    commit,
    generated_at,
    file_count,
    chunk_count,
    languages,
    index_mode,
    embedding_model,
    complete,
  })
}

///|
/// The manifest schema version.
pub fn IndexManifest::schema_version(self : IndexManifest) -> Int32 {
  self.schema_version
}

///|
/// The credential-free repository URL.
pub fn IndexManifest::repo_url(self : IndexManifest) -> String {
  self.repo_url
}

///|
/// The indexed commit, or `None` for a local-directory index.
pub fn IndexManifest::commit(self : IndexManifest) -> String? {
  self.commit
}

///|
/// The caller-supplied generation timestamp.
pub fn IndexManifest::generated_at(self : IndexManifest) -> String {
  self.generated_at
}

///|
/// The number of files in the snapshot.
pub fn IndexManifest::file_count(self : IndexManifest) -> Int32 {
  self.file_count
}

///|
/// The number of indexed chunks.
pub fn IndexManifest::chunk_count(self : IndexManifest) -> Int32 {
  self.chunk_count
}

///|
/// The detected languages in stable order.
pub fn IndexManifest::languages(self : IndexManifest) -> ArrayView[String] {
  self.languages.clamped_view()
}

///|
/// The retrieval mode.
pub fn IndexManifest::index_mode(self : IndexManifest) -> IndexMode {
  self.index_mode
}

///|
/// The embedding model, present exactly for `Hybrid`.
pub fn IndexManifest::embedding_model(self : IndexManifest) -> String? {
  self.embedding_model
}

///|
/// Whether the index is complete (the manifest is the final commit marker).
pub fn IndexManifest::complete(self : IndexManifest) -> Bool {
  self.complete
}

///|
/// Serialize the manifest to deterministic JSON with a fixed field order.
pub fn IndexManifest::to_json(self : IndexManifest) -> String {
  let mut out = "{"
  out = out + "\"schema_version\":" + self.schema_version.to_string()
  out = out + ",\"repo_url\":" + json_string(self.repo_url)
  out = out + ",\"commit\":" + json_optional_string(self.commit)
  out = out + ",\"generated_at\":" + json_string(self.generated_at)
  out = out + ",\"file_count\":" + self.file_count.to_string()
  out = out + ",\"chunk_count\":" + self.chunk_count.to_string()
  out = out + ",\"languages\":" + json_string_array(self.languages)
  out = out + ",\"index_mode\":" + json_string(self.index_mode.to_string())
  out = out +
    ",\"embedding_model\":" +
    json_optional_string(self.embedding_model)
  out = out + ",\"complete\":" + self.complete.to_string()
  out + "}"
}

///|
/// Whether a repository location carries credentials in user-info or in a
/// query/fragment parameter.
///
/// Rejected forms include `https://user:token@host/repo`,
/// `user:token@host/repo` (no scheme) and `https://host/repo?access_token=...`.
/// A scp-style `git@host:path` location is accepted: the colon appears after
/// the `@`, so it is a host/path separator rather than a password separator.
fn url_has_credentials(url : String) -> Bool {
  authority_has_userinfo(url_authority(url)) ||
  has_credential_param(query_part(url)) ||
  has_credential_param(fragment_part(url))
}

///|
/// The authority component of a URL, with or without a `://` scheme marker.
/// The authority stops at the first `/`, `?` or `#`.
fn url_authority(url : String) -> String {
  let rest = match url.find("://") {
    Some(index) => url[index + 3:].to_owned()
    None => url
  }
  let mut out = ""
  for c in rest {
    if c == '/' || c == '?' || c == '#' {
      break
    }
    out = out + c.to_string()
  }
  out
}

///|
/// Whether the authority carries `user:password@` user-info. A bare `user@`
/// (for example `git@`) is a transport username, not a credential.
fn authority_has_userinfo(authority : String) -> Bool {
  match authority.find("@") {
    None => false
    Some(index) => authority[:index].to_owned().contains(":")
  }
}

///|
/// The query string of a URL, excluding `?` and any fragment.
fn query_part(url : String) -> String {
  match url.find("?") {
    None => ""
    Some(start) => {
      let rest = url[start + 1:].to_owned()
      match rest.find("#") {
        Some(end) => rest[:end].to_owned()
        None => rest
      }
    }
  }
}

///|
/// The fragment of a URL, excluding `#`.
fn fragment_part(url : String) -> String {
  match url.find("#") {
    None => ""
    Some(start) => url[start + 1:].to_owned()
  }
}

///|
/// Whether a query/fragment payload contains a credential-bearing parameter
/// name (case-insensitive exact key match, before `=`).
fn has_credential_param(payload : String) -> Bool {
  for pair in payload.split("&") {
    let pair = pair.to_owned()
    let key = match pair.find("=") {
      Some(index) => pair[:index].to_owned()
      None => pair
    }
    if is_credential_key(key.to_lower()) {
      return true
    }
  }
  false
}

///|
/// The fixed set of query/fragment keys treated as credentials.
fn is_credential_key(key : String) -> Bool {
  key == "token" ||
  key == "auth_token" ||
  key == "authtoken" ||
  key == "access_token" ||
  key == "accesstoken" ||
  key == "access-token" ||
  key == "api_key" ||
  key == "apikey" ||
  key == "api-key" ||
  key == "x-api-key" ||
  key == "xapikey" ||
  key == "password" ||
  key == "passwd" ||
  key == "secret" ||
  key == "client_secret" ||
  key == "clientsecret" ||
  key == "credential" ||
  key == "credentials" ||
  key == "authorization"
}
