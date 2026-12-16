# citation_acceptance 期望输出与 30 秒 demo

> 本文件中的所有引用与页面片段均来自固定夹具 `repo/` 与固定 replay 响应
> `replay/overview.json`；没有时间戳、网络请求或随机值。

## 1. 离线验收（30 秒，零模型、零网络）

在仓库根目录运行（Windows 请先隔离 TEMP）：

```powershell
$env:TEMP = "$env:LOCALAPPDATA\Temp\mw-wp4"; $env:TMP = $env:TEMP
moon test -p src/app/usecases -f "*citation*" --no-parallelize
moon test -p src/cli -f "*citation acceptance*" --no-parallelize
```

期望结果：

```text
app/usecases: 8 passed, 0 failed
cli:         3 passed, 0 failed
```

覆盖的端到端断言：

- `src/ledger.mbt` 恰好分块为 `#L1-L11` 与 `#L12-L18`，其余源文件各为单块；
- 默认 `generate`（PageJson）输出 1 个 `overview` 页面，页面出现
  `[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)`，且所有证据块（claim、
  callout、mermaid、table、citation 等）都有可见来源；
- 渲染正文中没有裸 evidence id 或 `#L` 锚点形状文本（frontmatter、代码围栏、合法链接目标除外）；
- 成功页 `links/references/mermaid/frontmatter/contract` 全部执行，`report.json` 的
  `not_run` 为 `[]`；
- 同一输入用 replay 模型再次运行，页面、IR 侧车与报告逐字节一致；
- 旧协议指纹不会在 `update_incremental` 中被静默沿用：页面重新生成并记录当前指纹；
- 旧协议下的人工修改默认保留并告警，`--force` 才按当前协议重生成；
- 篡改锚点（`#L12-L18` → `#L12-L19`）后 `mw validate --strict` 退出码 6；
- CLI 默认生成页面与 `expected/overview.md` 逐字节一致，严格校验退出码 0。

## 2. 固定输出片段（`expected/overview.md`）

默认 `--out wiki` 时页面落在 `wiki/overview/overview.md`，相对引用前缀为 `../../`。
以下为期望页面中的关键行（完整 92 行见 `expected/overview.md`）：

```markdown
> **本文引用的文件**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)、[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)、[src/storage.mbt:L1-L30](../../src/storage.mbt#L1-L30)、[README.md:L1-L20](../../README.md#L1-L20)、[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)、[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)

Ledger 的公开算术入口位于第 12 至 18 行：add 返回两个整数之和，double 返回一个整数与自身之和。[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)

**本节来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)

**图表来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)

**表格来源**：[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)

> 警告：本仓库只用于离线验收：不要写入真实凭据或私有源码，也不要把夹具输出当作真实项目文档。[src/storage.mbt:L1-L30](../../src/storage.mbt#L1-L30)

**来源**：[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)、[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)
```

页面 frontmatter 由系统注入：`title` / `slug: "overview"` / `order` / `generated_at`
（确定性占位）/ `commit: "local"` / `model` / `language` / `confidence: "high"` /
`sources`（按路径排序的 7 个已引用文件）。

## 3. README 30 秒 demo：把夹具作为输入仓库

夹具 `repo/` 本身是固定源码目录；CLI 要求输入为 Git 仓库，因此演示时复制到临时目录并
做一次初始提交：

```powershell
$demo = Join-Path $env:TEMP "moonwiki-citation-demo"
Remove-Item -Recurse -Force $demo -ErrorAction SilentlyContinue
Copy-Item -Recurse scripts/testdata/citation_acceptance/repo $demo
git -C $demo init -q
git -C $demo add .
git -C $demo -c user.name=demo -c user.email=demo@example.invalid commit -qm "ledger demo fixture"
Set-Location $demo
# 需要已按 README「快速开始」配置好模型；离线演示见第 1 节
moon run <moonwiki-repo>\src\cli -- generate . --out wiki --model <model> --provider openai-compatible
moon run <moonwiki-repo>\src\cli -- validate . --out wiki --strict
Get-Content wiki/overview/overview.md
```

期望输出：`validate --strict` 退出码 0（`error_pages: 0`、`is_ok: true`），
`wiki/overview/overview.md` 中的引用形如第 2 节片段：标签恒为 `path:Lstart-Lend`，
相对链接恒以 `#Lstart-Lend` 结尾。CLI 默认 `--lang zh`、`generated_at` 固定为
`1970-01-01T00:00:00Z`、`run_id` 由 CLI 固定，因此除模型名与提供方外输出稳定。
若模型返回等价的 PageJson，引用行与 `expected/overview.md` 相同；离线测试用
`replay/overview.json` 逐字节复现该页面。

## 4. 验收断言速查（ADR-010）

| 验收点 | 断言 | 位置 |
|---|---|---|
| AC1 | 页面出现 `[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)`，无裸 evidence id | app + CLI 测试 |
| AC2 | 成功页 `not_run: []`；旧 Markdown 模型输出被 `malformed-json` 扣留 | app 测试；`--output-format markdown` 拒绝见 Wave 2 |
| AC4 | 篡改 anchor 被校验拒绝 | CLI 测试；label/删引用/渲染审计见 Wave 2 |
| AC5 | 干净页 `--strict` exit 0；篡改 anchor exit 6 | CLI 测试 |
| AC6 | 旧协议指纹不被静默沿用；人工修改需 `--force` | app 测试；CLI 旧 state 门禁见 Wave 2 |
| AC9 | 离线可复现 demo + 固定片段 | 本文件 + `expected/overview.md` |

> Wave 1 状态：`--output-format markdown` 的 exit 2 拒绝、label 行号/删除引用后的
> `error: citation:` 诊断、以及 CLI 级旧协议 state 的 `--force` 门禁在 WP1/WP2/WP3
> 合并后由 Wave 2 补齐并更新本节。
