///|
/// The manifest dialects recognised by package discovery.
///
/// The set mirrors product spec §5.6. Detection is purely name based; the
/// contents are parsed later only for dependency and entry hints.
#derive(Eq, Debug)
pub(all) enum ManifestKind {
  /// `package.json` (npm / pnpm / yarn).
  Npm
  /// `Cargo.toml`.
  Cargo
  /// `go.mod`.
  GoMod
  /// `pyproject.toml`.
  Pyproject
  /// `pom.xml`.
  Maven
  /// `build.gradle` or `build.gradle.kts`.
  Gradle
  /// Any `*.csproj`.
  Csproj
  /// `moon.mod` or `moon.mod.json`.
  MoonMod
  /// `moon.pkg`.
  MoonPkg
  /// `composer.json`.
  Composer
  /// `Gemfile`.
  Gemfile
  /// `mix.exs`.
  Mix
}

///|
/// Classify a file name as a recognized manifest, or `None` when it is not a
/// manifest. `*.csproj` requires a non-empty stem (a bare `.csproj` is not a
/// project file).
pub fn ManifestKind::from_file_name(name : String) -> ManifestKind? {
  match name {
    "package.json" => Some(Npm)
    "Cargo.toml" => Some(Cargo)
    "go.mod" => Some(GoMod)
    "pyproject.toml" => Some(Pyproject)
    "pom.xml" => Some(Maven)
    "build.gradle" => Some(Gradle)
    "build.gradle.kts" => Some(Gradle)
    "moon.mod" => Some(MoonMod)
    "moon.mod.json" => Some(MoonMod)
    "moon.pkg" => Some(MoonPkg)
    "composer.json" => Some(Composer)
    "Gemfile" => Some(Gemfile)
    "mix.exs" => Some(Mix)
    _ =>
      if name.has_suffix(".csproj") && name.length() > ".csproj".length() {
        Some(Csproj)
      } else {
        None
      }
  }
}

///|
/// The canonical file name of a manifest kind (`*.csproj` for C# projects).
pub fn ManifestKind::file_name(self : ManifestKind) -> String {
  match self {
    Npm => "package.json"
    Cargo => "Cargo.toml"
    GoMod => "go.mod"
    Pyproject => "pyproject.toml"
    Maven => "pom.xml"
    Gradle => "build.gradle"
    Csproj => "*.csproj"
    MoonMod => "moon.mod"
    MoonPkg => "moon.pkg"
    Composer => "composer.json"
    Gemfile => "Gemfile"
    Mix => "mix.exs"
  }
}

///|
/// Classify the final path segment of a repository-relative path as a
/// recognised manifest, or `None` when it is not a manifest.
pub fn ManifestKind::from_path(path : String) -> ManifestKind? {
  let n = path.length()
  let mut start = 0
  let mut i = 0
  while i < n {
    if path.at(i).to_int() == 47 {
      start = i + 1
    }
    i = i + 1
  }
  ManifestKind::from_file_name(path[start:n].to_owned())
}

///|
/// Whether a file name marks a JavaScript/Go workspace root.
fn is_workspace_marker_file(name : String) -> Bool {
  name == "pnpm-workspace.yaml" ||
  name == "lerna.json" ||
  name == "nx.json" ||
  name == "turbo.json" ||
  name == "go.work"
}

///|
/// Whether a Cargo manifest declares a `[workspace]` table.
fn cargo_declares_workspace(text : String) -> Bool {
  for line in text.split("\n") {
    let trimmed = line.trim().to_owned()
    if trimmed.has_prefix("[workspace]") || trimmed.has_prefix("[workspace.") {
      return true
    }
  }
  false
}
