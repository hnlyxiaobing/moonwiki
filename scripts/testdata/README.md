# scripts/testdata（勿删）

`scripts/` 离线夹具数据目录。不提交任何生成产物（如 `_build/`）。

- `audit_deps/`：`scripts/audit_deps.mbtx --self-test` 与 CI 使用的夹具模块：`legal_core` 零违规；`core_imports_app`、`app_imports_provider`、`cli_bypasses_api`、`product_imports_eval`、`unknown_zone` 必须报违规；`malformed_pkg` 必须失败。运行 `moon run scripts/audit_deps.mbtx --self-test`（期望 `self-test: ALL PASS`）。改审计规则须同步夹具/期望；改布局须同步 `testdata_base()` 与 CI。
- `citation_acceptance/`：ADR-010 固定引用验收夹具（check_assets 校验行号、校验和与字节数；`src/cli/citation_acceptance_test.mbt` 与 `src/app/usecases/citation_acceptance_test.mbt` 使用），细节见该目录 README。
- `l4_benchmark/`：`manifest.json` 被 `scripts/retest_021.mbtx` 与 `benchmarks/retest_021_*_prereg.json` 引用（固定仓/规模/offline-replay 模型配置）；`thresholds.json` 镜像 `src/eval/benchmark.mbt:default_benchmark_thresholds`（门禁实际读取编译值，防止 JSON 过时放松门禁）；`manual_sampling_template.json`、`acceptance_report_template.json`、`repowiki_compare.json` 是需用户显式授权的 L4/人工抽样/repowiki 对比记录模板，未授权前所有外部结果保持 `null/unverified`，不得填入编造数字或凭据。

运行相关自测：`moon run scripts/audit_deps.mbtx --self-test`、`moon run scripts/check_assets.mbtx --root .`、`moon run scripts/retest_021.mbtx --self-test`。
