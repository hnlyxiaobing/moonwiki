# scripts/testdata —— 依赖审计自测夹具（请勿删除）

该目录**不是**遗弃数据，而是 `scripts/audit_deps.mbtx --self-test` 的固定夹具仓库集合。
CI（`.github/workflows/ci.yml` 的 "Audit self-test" 步骤）与本地门禁都会读取它：

```bash
moon run scripts/audit_deps.mbtx --self-test   # 期望输出 "self-test: ALL PASS"
```

`scripts/audit_deps.mbtx` 通过 `testdata_base()` 以 `<cwd>/scripts/testdata/audit_deps` 定位夹具。
每个子目录是一个最小 `moon.mod` 模块，用于锁定依赖方向审计的一条规则：

| 夹具 | 期望 |
|---|---|
| `legal_core` | 合法依赖方向，零违规 |
| `core_imports_app` | core 反向依赖 app，必须报违规 |
| `app_imports_provider` | app 直接依赖具体 provider，必须报违规 |
| `cli_bypasses_api` | cli 绕过 api，必须报违规 |
| `product_imports_eval` | 产品二进制依赖 eval，必须报违规 |
| `malformed_pkg` | manifest 畸形，审计失败（非零退出） |
| `unknown_zone` | 包不属于任何依赖区，必须报违规 |

说明：

- 夹具内的 `_build/` 是工具链缓存，已被仓库根 `.gitignore` 忽略；删除后自测会自动重建。
- 若修改 `audit_deps.mbtx` 的规则，请同步更新对应夹具与 `--self-test` 的期望，保持 CI 的机械校验有效。
- 若确需整体替换夹具布局，必须同步修改 `testdata_base()` 与 CI 步骤，不能单方面删除本目录。
