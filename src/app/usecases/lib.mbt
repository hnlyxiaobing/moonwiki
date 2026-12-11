// app/usecases public surface (app:usecases@v1).
//
// Every public symbol lives in its dedicated module file:
//   * error.mbt     -> UseCaseError (+ from_* conversions)
//   * dto.mbt       -> Services, GenerateOptions / GenerateReport, shared DTOs
//   * pipeline.mbt  -> shared internal pipeline primitives (snapshot/graph/
//                      retrieval/model-attempt budget discipline)
//   * retry.mbt     -> provider retry classification + per-attempt retry loop
//   * generate.mbt  -> generate use case (cold-start / full pipeline)
//   * update.mbt    -> update use case (manifest / fingerprint incremental)
//   * validate.mbt  -> validate use case (zero network / zero model)
//   * search.mbt    -> search use case (zero network / zero model)
//   * index.mbt     -> index rebuild use case (zero model)
//   * config.mbt    -> config trust-domain validation
//   * doctor.mbt    -> workspace consistency diagnostics
//
// MoonBit exposes every `pub` item cross-package automatically; this file
// exists so downstream code (api/session, cli, eval) can import
// "hnlyxiaobing/moonwiki/src/app/usecases" and find the whole surface in one
// place.

// Public symbols are already visible from their owning module files; no
// re-export needed here.
