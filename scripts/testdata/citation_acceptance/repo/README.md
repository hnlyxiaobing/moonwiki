# Ledger Demo

A tiny fixture repository used by MoonWiki's citation acceptance tests (ADR-010)
and by the 30-second README demo. Every file is fixed: there are no timestamps,
no network calls and no random values.

## Files

- `src/ledger.mbt` — integer arithmetic entry points; lines 12–18 are the
  citation target for the byte-limited second chunk.
- `src/money.mbt` — integer-cent money helpers.
- `src/formatter.mbt` — deterministic text formatting.
- `src/storage.mbt` — in-memory entry store.
- `src/report.mbt` — ledger summary rendering.
- `src/entry.mbt` — small demo entry point.

## Expected output

The default PageJson protocol renders `wiki/overview/overview.md` with citations
such as `[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)`.
