# MoonWiki

[![CI](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml/badge.svg)](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml)

MoonWiki turns a Git repository into a set of structured, reviewable, and incrementally updatable Markdown wiki pages — with file-and-line citations that can be checked, not guessed.

It is written in [MoonBit](https://www.moonbitlang.com/) and is designed as an offline-friendly command-line tool. The output lives in your filesystem, so it can be committed, reviewed, diffed in CI, and reused by editors and agents.

> **Project status (v0.1.0): early development.** The deterministic core packages and application use cases are implemented and covered by tests. The CLI entry point, public session API, and model provider adapters are still under construction, so the end-to-end `moonwiki generate` workflow is not available yet. This package is published early to make the contracts and architecture available for review.

## Why another wiki generator?

Most AI documentation tools center on an online chat experience. MoonWiki targets a different problem: producing wiki pages that a team can **commit, review, and keep in sync with the code**.

- **Trustworthy citations** — the model returns `evidence_id` values only; MoonWiki maps them to real paths and line numbers and validates every reference before writing.
- **Deterministic control plane** — page structure, navigation, scope, and budget are computed by deterministic code; only the page body is model-generated.
- **Cost control** — every model or embedding attempt reserves a worst-case budget first and settles afterwards. A single repository has a hard cost ceiling.
- **Incremental updates** — correctness is decided by manifest and content fingerprints, not by `git diff` alone. Human-edited pages are protected and reported.
- **Safe by default** — repository configuration is treated as untrusted. Credentials are never written to URLs, logs, caches, or reports.

See [docs/product-spec.md](docs/product-spec.md) and [docs/system-architecture.md](docs/system-architecture.md) for the full product and architecture rationale.

## Architecture at a glance

MoonWiki is split into four dependency zones with one-way dependencies:

```
src/
├── core/          pure domain logic (no filesystem, network, clock, or randomness)
│   ├── model      immutable repository snapshot and evidence value objects
│   ├── inventory  deterministic file discovery and filtering
│   ├── graph      package graph, dependency edges, entry points
│   ├── retrieval  chunking, tokenization, BM25
│   ├── document   page IR, Markdown rendering, link and Mermaid validation
│   ├── change     snapshot comparison and impact propagation
│   ├── context    evidence table and context packing
│   ├── plan       deterministic page planning and scope shrinkage
│   └── reporting  run reports, coverage summaries, deterministic JSON
├── app/           orchestration only; uses core contracts and injected APIs
│   ├── runner     DAG scheduling, budget ledger, cancellation, publish transaction
│   └── usecases   generate / update / validate / search / index / config / doctor
├── api/           public SPI boundary (GitAccess, ModelProvider, ...)
└── platform/      adapters for local filesystem and Git
```

The dependency direction is enforced by `scripts/audit_deps.mbtx` and checked in CI:

```
core  ←  app  ←  api  ←  platform
```

No package in `core/` may access files, the network, the environment, or the clock. Time and randomness are injected by the caller.

## Getting started

Requirements: `moon` 0.1.20261207 or newer.

```bash
git clone https://github.com/hnlyxiaobing/moonwiki
cd moonwiki
moon check
moon test
```

To use the package as a dependency (library packages only, API still unstable):

```bash
moon add hnlyxiaobing/moonwiki
```

## Development

The repository uses a single quality gate for local development and CI:

```bash
moon run scripts/gate.mbtx
```

The gate runs, in order:

1. `moon fmt --check`
2. `moon check --deny-warn` (warnings are errors)
3. `moon test`
4. dependency-zone audit (`scripts/audit_deps.mbtx`)
5. optional coverage ratchet

Individual checks can also be run directly:

```bash
moon fmt
moon check --deny-warn
moon test
moon test --target native
moon bench
```

Benchmarks live in [`benchmarks/`](benchmarks) and run with `moon bench`.

### Documentation

- [Product specification](docs/product-spec.md)
- [System architecture](docs/system-architecture.md)
- [Development plan](docs/parallel-development-plan.md)
- [Task index and delivery records](docs/tasks/INDEX.md)

## Roadmap

| Milestone | Scope | Status |
|-----------|-------|--------|
| M1 | Deterministic core contracts, app runner, use cases | Implemented and tested |
| M2 | Public session API and CLI entry point | In progress |
| M3 | Model provider adapters and end-to-end generation | Planned |
| M4 | Evaluation harness and release hardening | Planned |

## License

Apache License 2.0. See [LICENSE](LICENSE).

## Contributing

Issues and pull requests are welcome. Before submitting a change, run `moon run scripts/gate.mbtx` and make sure the working tree is clean. Architectural red lines are listed in [.trae/rules/00-moonwiki-redlines.md](.trae/rules/00-moonwiki-redlines.md).
