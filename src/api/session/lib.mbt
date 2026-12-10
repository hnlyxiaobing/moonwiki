// api/session public surface (api:session@v1).
//
// Every public symbol lives in its dedicated module file:
//   * error.mbt       -> SessionError (+ message / kind)
//   * run_control.mbt -> RunControl[P, C] (per-run progress + cancellation)
//   * session.mbt     -> Session[G, M, E] lifecycle + SessionConfig
//   * facade.mbt      -> generate / update / validate / search sync facades
//   * assembly.mbt    -> Session::open_default (platform:git + spi fakes)
//
// MoonBit exposes every `pub` item cross-package automatically; this file
// exists so downstream code (cli, eval) can import
// "hnlyxiaobing/moonwiki/src/api/session" and find the whole surface in one place.

// Public symbols are already visible from their owning module files; no
// re-export needed here.
