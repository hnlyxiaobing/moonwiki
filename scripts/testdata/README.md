# scripts/testdata（勿删）

`scripts/audit_deps.mbtx --self-test` 与 CI 使用的夹具模块（`scripts/testdata/audit_deps/`）：`legal_core` 零违规；`core_imports_app`、`app_imports_provider`、`cli_bypasses_api`、`product_imports_eval`、`unknown_zone` 必须报违规；`malformed_pkg` 必须失败。运行 `moon run scripts/audit_deps.mbtx --self-test`（期望 `self-test: ALL PASS`）。改审计规则须同步夹具/期望；改布局须同步 `testdata_base()` 与 CI。
