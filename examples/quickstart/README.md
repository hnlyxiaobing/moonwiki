# MoonWiki 快速开始示例（零模型、离线、可复现）

本目录提供一个最小可运行样例，演示 MoonWiki 的确定性生成、严格校验、检索与索引重建，全程 **不调用模型、不访问网络**。

`sample-repo/` 是一个刻意保持精简的 Python 小仓库（一个包 `greeter`，5 个模块与 1 个测试文件）。文件内容按确定性的函数模式生成，体量足以满足页面契约而无需模型生成正文。

## 运行步骤

需要已安装 `mw`（见仓库根 `README.md` 的安装说明）。把示例仓库复制到任何 **不在 Git 仓库内** 的临时目录后执行：

### PowerShell

```powershell
$demo = Join-Path $env:TEMP "moonwiki-quickstart"
Remove-Item -Recurse -Force $demo -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $demo | Out-Null
Copy-Item -Recurse examples/quickstart/sample-repo "$demo/sample-repo"
Set-Location $demo

# 1. 确定性生成（零模型、无缓存、补全 Overview 结构页）
mw generate sample-repo --generator deterministic --planning deterministic `
  --lang en --out wiki --source-links none --structure-coverage complete --no-cache

# 2. 严格校验（含引用审计与页面契约）
mw validate sample-repo --strict --out wiki

# 3. 检索（优先使用预构建 BM25 索引，查询时确定性字段加权）
mw search "greeter_fn_0_1" --json --limit 3

# 4. 从源码重建索引（确定性）
mw index rebuild sample-repo --json
```

### bash

```bash
demo="$(mktemp -d)"
cp -r examples/quickstart/sample-repo "$demo/sample-repo"
cd "$demo"

mw generate sample-repo --generator deterministic --planning deterministic \
  --lang en --out wiki --source-links none --structure-coverage complete --no-cache
mw validate sample-repo --strict --out wiki
mw search "greeter_fn_0_1" --json --limit 3
mw index rebuild sample-repo --json
```

## 预期结果

- `mw generate` 退出码 0：生成 `wiki/`（`SUMMARY.md`、`overview/overview.md`、`architecture/greeter/greeter.md`、目录索引 `architecture/architecture.md`、`coverage.md|json`、`report.json`）与 `.moonwiki/`（`state.json`、`scope.json`、`ir/`、`index/`）。
- `mw validate --strict` 退出码 0，输出 `error_pages: 0`、`is_ok: true`。
- `mw search ... --json` 退出码 0：最后一行 `run_finished` 的 `hits` 为 3、`index_source` 为 `prebuilt`；`hit_details` 命中 `sample-repo` 的 `greeter/src/*.py` 片段（`symbol` 为片段内首个函数声明符号，例如 `greeter_fn_0_0`）。
- `mw index rebuild sample-repo --json` 退出码 0，重复运行产物字节一致。
- 同一输入重复运行 `mw generate` 产物（`report.json`、`state.json`、`scope.json`、`wiki/`、`.moonwiki/index/`）字节一致。

> 说明：确定性生成要求页面满足最低内容契约，因此示例夹具刻意包含 5 个模块（每个 12 个函数）。`--structure-coverage complete` 是 v0.3 的 opt-in 结构覆盖补偿（ADR-072），默认仍为 `legacy`。生成过程可能出现页数少于建议值（<6 页）的告警，属预期且不影响退出码。
