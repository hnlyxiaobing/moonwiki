// Blackbox L0 tests for manifest classification (contract: core:graph@v1).

///|
test "package.json is an npm manifest" {
  let kind = @graph.ManifestKind::from_file_name("package.json")
  assert_true(kind == Some(@graph.ManifestKind::Npm), msg="npm")
}

///|
test "Cargo.toml is a cargo manifest" {
  assert_true(
    @graph.ManifestKind::from_file_name("Cargo.toml") ==
    Some(@graph.ManifestKind::Cargo),
    msg="cargo",
  )
}

///|
test "go.mod is a go manifest" {
  assert_true(
    @graph.ManifestKind::from_file_name("go.mod") ==
    Some(@graph.ManifestKind::GoMod),
    msg="go",
  )
}

///|
test "pyproject.toml is a python manifest" {
  assert_true(
    @graph.ManifestKind::from_file_name("pyproject.toml") ==
    Some(@graph.ManifestKind::Pyproject),
    msg="python",
  )
}

///|
test "pom.xml is a maven manifest" {
  assert_true(
    @graph.ManifestKind::from_file_name("pom.xml") ==
    Some(@graph.ManifestKind::Maven),
    msg="maven",
  )
}

///|
test "gradle build files are gradle manifests" {
  assert_true(
    @graph.ManifestKind::from_file_name("build.gradle") ==
    Some(@graph.ManifestKind::Gradle),
    msg="groovy dsl",
  )
  assert_true(
    @graph.ManifestKind::from_file_name("build.gradle.kts") ==
    Some(@graph.ManifestKind::Gradle),
    msg="kotlin dsl",
  )
}

///|
test "csproj files are recognised but a bare extension is not" {
  assert_true(
    @graph.ManifestKind::from_file_name("App.csproj") ==
    Some(@graph.ManifestKind::Csproj),
    msg="named project",
  )
  assert_true(
    @graph.ManifestKind::from_file_name(".csproj") == None,
    msg="empty stem rejected",
  )
}

///|
test "moon manifests are recognised" {
  assert_true(
    @graph.ManifestKind::from_file_name("moon.mod") ==
    Some(@graph.ManifestKind::MoonMod),
    msg="moon.mod",
  )
  assert_true(
    @graph.ManifestKind::from_file_name("moon.mod.json") ==
    Some(@graph.ManifestKind::MoonMod),
    msg="moon.mod.json",
  )
  assert_true(
    @graph.ManifestKind::from_file_name("moon.pkg") ==
    Some(@graph.ManifestKind::MoonPkg),
    msg="moon.pkg",
  )
}

///|
test "manifest classification uses the final path segment" {
  assert_true(
    @graph.ManifestKind::from_path("src/core/graph/moon.pkg") ==
    Some(@graph.ManifestKind::MoonPkg),
    msg="nested moon.pkg recognized",
  )
  assert_true(
    @graph.ManifestKind::from_path("moon.mod") ==
    Some(@graph.ManifestKind::MoonMod),
    msg="root moon.mod recognized",
  )
  assert_true(
    @graph.ManifestKind::from_path("src/core/graph/README.md") == None,
    msg="non-manifest nest rejected",
  )
}

///|
test "composer, bundler and elixir manifests are recognised" {
  assert_true(
    @graph.ManifestKind::from_file_name("composer.json") ==
    Some(@graph.ManifestKind::Composer),
    msg="composer",
  )
  assert_true(
    @graph.ManifestKind::from_file_name("Gemfile") ==
    Some(@graph.ManifestKind::Gemfile),
    msg="bundler",
  )
  assert_true(
    @graph.ManifestKind::from_file_name("mix.exs") ==
    Some(@graph.ManifestKind::Mix),
    msg="mix",
  )
}

///|
test "unknown files are not manifests" {
  assert_true(
    @graph.ManifestKind::from_file_name("setup.cfg") == None,
    msg="setup.cfg",
  )
  assert_true(
    @graph.ManifestKind::from_file_name("README.md") == None,
    msg="readme",
  )
  assert_true(
    @graph.ManifestKind::from_file_name("package.json.bak") == None,
    msg="backup",
  )
}

///|
test "manifest file names round-trip" {
  assert_true(
    @graph.ManifestKind::Npm.file_name() == "package.json",
    msg="npm file name",
  )
  assert_true(
    @graph.ManifestKind::Csproj.file_name() == "*.csproj",
    msg="csproj",
  )
  assert_true(
    @graph.ManifestKind::MoonPkg.file_name() == "moon.pkg",
    msg="moon.pkg",
  )
}
