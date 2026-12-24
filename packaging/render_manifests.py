#!/usr/bin/env python3
"""Render Homebrew, Scoop and Winget manifests from GitHub Release SHA256SUMS.

Pure offline standard-library renderer. Never fetches URLs or modifies source.
"""

import argparse
import json
import pathlib
import re
import sys
import tempfile

VERSION_RE = re.compile(r"^\d+\.\d+\.\d+$")
CHECKSUM_LINE_RE = re.compile(r"^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$")
PLACEHOLDER_RE = re.compile(r"\{\{([A-Z0-9_]+)\}\}")

ASSET_KEYS = {
    "macos-arm64": ("mw-{v}-macos-arm64.tar.gz", "SHA256_MACOS_ARM64"),
    "linux-x86_64": ("mw-{v}-linux-x86_64.tar.gz", "SHA256_LINUX_X86_64"),
    "windows-x86_64": ("mw-{v}-windows-x86_64.zip", "SHA256_WINDOWS_X86_64"),
}

TEMPLATES = {
    "homebrew/moonwiki.rb.tmpl": "homebrew/moonwiki.rb",
    "scoop/moonwiki.json.tmpl": "scoop/moonwiki.json",
    "winget/MoonWiki.MoonWiki.yaml.tmpl": "winget/MoonWiki.MoonWiki.yaml",
    "winget/MoonWiki.MoonWiki.installer.yaml.tmpl": "winget/MoonWiki.MoonWiki.installer.yaml",
    "winget/MoonWiki.MoonWiki.locale.en-US.yaml.tmpl": "winget/MoonWiki.MoonWiki.locale.en-US.yaml",
}


def parse_sha256sums(text):
    result = {}
    for lineno, raw in enumerate(text.splitlines(), start=1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        m = CHECKSUM_LINE_RE.match(line)
        if not m:
            raise ValueError(f"invalid SHA256SUMS line {lineno}: {raw!r}")
        digest, name = m.group(1).lower(), m.group(2)
        base = name.replace("\\", "/").split("/")[-1]
        if base in result:
            raise ValueError(f"duplicate asset in SHA256SUMS: {base}")
        result[base] = digest
    return result


def build_context(version, sums):
    if not VERSION_RE.match(version):
        raise ValueError(f"version must be X.Y.Z numeric semver, got {version!r}")
    ctx = {"VERSION": version}
    for _, (pattern, key) in ASSET_KEYS.items():
        asset_name = pattern.format(v=version)
        if asset_name not in sums:
            raise ValueError(f"missing required asset in SHA256SUMS: {asset_name}")
        ctx[key] = sums[asset_name]
        ctx[key + "_UPPER"] = sums[asset_name].upper()
    return ctx


def render_text(text, ctx):
    def repl(match):
        key = match.group(1)
        if key not in ctx:
            raise ValueError(f"unknown template placeholder {{{{{key}}}}}")
        return ctx[key]

    rendered = PLACEHOLDER_RE.sub(repl, text)
    if "{{" in rendered:
        raise ValueError("unresolved placeholder remained after rendering")
    return rendered


def render_all(templates_root, version, sha256sums_text, out_dir):
    sums = parse_sha256sums(sha256sums_text)
    ctx = build_context(version, sums)
    written = []
    for rel_src, rel_dst in TEMPLATES.items():
        src = templates_root / rel_src
        text = render_text(src.read_text(encoding="utf-8"), ctx)
        dst = out_dir / rel_dst
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_text(text, encoding="utf-8")
        written.append(dst)
    # Structural sanity check of rendered Scoop JSON.
    json.loads((out_dir / "scoop" / "moonwiki.json").read_text(encoding="utf-8"))
    return written


def self_test():
    templates_root = pathlib.Path(__file__).resolve().parent / "templates"
    v = "9.9.9"
    lines = [
        "a" * 64 + f"  mw-{v}-linux-x86_64.tar.gz",
        "b" * 64 + f"  mw-{v}-macos-arm64.tar.gz",
        "c" * 64 + f"  mw-{v}-windows-x86_64.zip",
        "d" * 64 + f"  mw-{v}-source-extra.tar.gz",
    ]
    sums_text = "\n".join(lines) + "\n"
    with tempfile.TemporaryDirectory() as td:
        out = pathlib.Path(td)
        files = render_all(templates_root, v, sums_text, out)
        assert len(files) == 5
        rb = (out / "homebrew" / "moonwiki.rb").read_text(encoding="utf-8")
        assert f'sha256 "{"b" * 64}"' in rb and f'sha256 "{"a" * 64}"' in rb
        assert "macos-x86_64" not in rb
        scoop = json.loads((out / "scoop" / "moonwiki.json").read_text(encoding="utf-8"))
        assert scoop["version"] == v
        assert scoop["architecture"]["64bit"]["hash"] == "sha256:" + "c" * 64
        inst = (out / "winget" / "MoonWiki.MoonWiki.installer.yaml").read_text(encoding="utf-8")
        assert "InstallerSha256: " + "C" * 64 in inst
        assert f"mw-{v}-windows-x86_64.zip" in inst
    for bad_v in ("0.2", "v0.2.2", "0.2.2; rm -rf"):
        try:
            build_context(bad_v, parse_sha256sums(sums_text))
        except ValueError:
            pass
        else:
            raise AssertionError(f"accepted bad version {bad_v}")
    try:
        build_context("9.9.9", parse_sha256sums("d" * 64 + "  unrelated.zip\n"))
    except ValueError:
        pass
    else:
        raise AssertionError("accepted missing assets")
    print("render_manifests self-test OK (5 templates, placeholders, hashes, negative cases)")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", help="Release version without leading v, e.g. 0.2.2")
    parser.add_argument("--sha256sums", help="Path to GitHub Release SHA256SUMS file")
    parser.add_argument("--out-dir", help="Output directory for rendered manifests")
    parser.add_argument("--self-test", action="store_true", help="Run offline self-test and exit")
    args = parser.parse_args(argv)
    if args.self_test:
        return self_test()
    if not (args.version and args.sha256sums and args.out_dir):
        parser.error("--version, --sha256sums and --out-dir are all required (or use --self-test)")
    root = pathlib.Path(__file__).resolve().parent
    sums_text = pathlib.Path(args.sha256sums).read_text(encoding="utf-8")
    written = render_all(root / "templates", args.version, sums_text, pathlib.Path(args.out_dir))
    for p in written:
        print(p)
    return 0


if __name__ == "__main__":
    sys.exit(main())
