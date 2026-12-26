///|
pub const INDEX_SCHEMA_VERSION : Int32 = 1

///|
#derive(Eq, Debug)
pub(all) enum IndexMode {
  Bm25
  Hybrid
}

///|
pub fn IndexMode::to_string(self : IndexMode) -> String {
  match self {
    Bm25 => "bm25"
    Hybrid => "hybrid"
  }
}

///|
#derive(Eq, Debug)
pub struct Bm25IndexInfo {
  format_version : Int32
  chunk_count : Int32
  files : Array[String]
  complete : Bool
}

///|
pub fn Bm25IndexInfo::make(
  format_version : Int32,
  chunk_count : Int32,
  files : Array[String],
  complete : Bool,
) -> Result[Bm25IndexInfo, ReportingError] {
  if format_version <= 0 {
    return Err(NegativeValue("index.bm25_index.format_version"))
  }
  if chunk_count < 0 {
    return Err(NegativeValue("index.bm25_index.chunk_count"))
  }
  let normalized : Array[String] = []
  for file in files {
    match require_text(file, "index.bm25_index.files") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    if !normalized.contains(file) {
      normalized.push(file)
    }
  }
  Ok(Bm25IndexInfo::{
    format_version,
    chunk_count,
    files: normalized,
    complete,
  })
}

///|
pub fn Bm25IndexInfo::format_version(self : Bm25IndexInfo) -> Int32 {
  self.format_version
}

///|
pub fn Bm25IndexInfo::chunk_count(self : Bm25IndexInfo) -> Int32 {
  self.chunk_count
}

///|
pub fn Bm25IndexInfo::files(self : Bm25IndexInfo) -> Array[String] {
  self.files.copy()
}

///|
pub fn Bm25IndexInfo::complete(self : Bm25IndexInfo) -> Bool {
  self.complete
}

///|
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
  bm25_index : Bm25IndexInfo?
  commit_reason : String?
  skipped_files : Int32
  skipped_reasons : Array[(String, Int32)]
}

///|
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
    bm25_index: None,
    commit_reason: None,
    skipped_files: 0,
    skipped_reasons: [],
  })
}

///|
pub fn IndexManifest::with_bm25_index(
  self : IndexManifest,
  info : Bm25IndexInfo,
) -> IndexManifest {
  IndexManifest::{
    schema_version: self.schema_version,
    repo_url: self.repo_url,
    commit: self.commit,
    generated_at: self.generated_at,
    file_count: self.file_count,
    chunk_count: self.chunk_count,
    languages: self.languages,
    index_mode: self.index_mode,
    embedding_model: self.embedding_model,
    complete: self.complete,
    bm25_index: Some(info),
    commit_reason: self.commit_reason,
    skipped_files: self.skipped_files,
    skipped_reasons: self.skipped_reasons.copy(),
  }
}

///|
pub fn IndexManifest::with_skipped_summary(
  self : IndexManifest,
  skipped_files : Int32,
  skipped_reasons : Array[(String, Int32)],
) -> Result[IndexManifest, ReportingError] {
  if skipped_files < 0 {
    return Err(NegativeValue("index.skipped_files"))
  }
  let normalized : Array[(String, Int32)] = []
  let mut sum : Int32 = 0
  for pair in skipped_reasons {
    let (reason, count) = pair
    match require_text(reason, "index.skipped_reasons.reason") {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    if count < 0 {
      return Err(NegativeValue("index.skipped_reasons.count"))
    }
    for existing in normalized {
      if existing.0 == reason {
        return Err(InvalidText("index.skipped_reasons duplicate reason"))
      }
    }
    normalized.push((reason, count))
    sum = sum + count
  }
  if sum != skipped_files {
    return Err(
      InvalidText("index.skipped_reasons counts do not sum to skipped_files"),
    )
  }
  normalized.sort_by(fn(a, b) { a.0.lexical_compare(b.0) })
  Ok({ ..self, skipped_files, skipped_reasons: normalized, })
}

///|
pub fn IndexManifest::with_commit_reason(
  self : IndexManifest,
  reason : String,
) -> IndexManifest {
  { ..self, commit_reason: Some(reason), }
}

///|
pub fn IndexManifest::schema_version(self : IndexManifest) -> Int32 {
  self.schema_version
}

///|
pub fn IndexManifest::repo_url(self : IndexManifest) -> String {
  self.repo_url
}

///|
pub fn IndexManifest::commit(self : IndexManifest) -> String? {
  self.commit
}

///|
pub fn IndexManifest::generated_at(self : IndexManifest) -> String {
  self.generated_at
}

///|
pub fn IndexManifest::file_count(self : IndexManifest) -> Int32 {
  self.file_count
}

///|
pub fn IndexManifest::chunk_count(self : IndexManifest) -> Int32 {
  self.chunk_count
}

///|
pub fn IndexManifest::languages(self : IndexManifest) -> ArrayView[String] {
  self.languages.clamped_view()
}

///|
pub fn IndexManifest::index_mode(self : IndexManifest) -> IndexMode {
  self.index_mode
}

///|
pub fn IndexManifest::embedding_model(self : IndexManifest) -> String? {
  self.embedding_model
}

///|
pub fn IndexManifest::complete(self : IndexManifest) -> Bool {
  self.complete
}

///|
pub fn IndexManifest::bm25_index(self : IndexManifest) -> Bm25IndexInfo? {
  self.bm25_index
}

///|
pub fn IndexManifest::commit_reason(self : IndexManifest) -> String? {
  self.commit_reason
}

///|
pub fn IndexManifest::skipped_files(self : IndexManifest) -> Int32 {
  self.skipped_files
}

///|
pub fn IndexManifest::skipped_reasons(
  self : IndexManifest,
) -> Array[(String, Int32)] {
  self.skipped_reasons.copy()
}

///|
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
  out = out + ",\"bm25_index\":" + bm25_index_json(self.bm25_index)
  out = out + ",\"commit_reason\":" + json_optional_string(self.commit_reason)
  out = out + ",\"skipped_files\":" + self.skipped_files.to_string()
  out = out + ",\"skipped_reasons\":["
  let mut first = true
  for pair in self.skipped_reasons {
    if !first {
      out = out + ","
    }
    first = false
    out = out +
      "{\"reason\":" +
      json_string(pair.0) +
      ",\"count\":" +
      pair.1.to_string() +
      "}"
  }
  out + "]}"
}

///|
fn bm25_index_json(info : Bm25IndexInfo?) -> String {
  match info {
    None => "null"
    Some(value) => {
      let mut out = "{\"format_version\":" + value.format_version.to_string()
      out = out + ",\"chunk_count\":" + value.chunk_count.to_string()
      out = out + ",\"files\":" + json_string_array(value.files)
      out = out +
        ",\"complete\":" +
        (if value.complete { "true" } else { "false" })
      out + "}"
    }
  }
}

///|
fn url_has_credentials(url : String) -> Bool {
  authority_has_userinfo(url_authority(url)) ||
  has_credential_param(query_part(url)) ||
  has_credential_param(fragment_part(url))
}

///|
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
fn authority_has_userinfo(authority : String) -> Bool {
  match authority.find("@") {
    None => false
    Some(index) => authority[:index].to_owned().contains(":")
  }
}

///|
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
fn fragment_part(url : String) -> String {
  match url.find("#") {
    None => ""
    Some(start) => url[start + 1:].to_owned()
  }
}

///|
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
