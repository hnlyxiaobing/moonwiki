# citation_acceptance 期望输出与 30 秒 demo

> 本文件中的所有引用与页面片段均来自固定夹具 `repo/` 与固定 replay 响应
> `replay/overview.json`；没有时间戳、网络请求或随机值。

## 1. 离线验收（30 秒，零模型、零网络）

在仓库根目录运行（Windows 请先隔离 TEMP）：

```powershell
$env:TEMP = "$env:LOCALAPPDATA\Temp\mw-wp4"; $env:TMP = $env:TEMP
moon test -p src/app/usecases -f "*citation acceptance*" --no-parallelize
moon test -p src/cli -f "*citation acceptance*" --no-parallelize
```

期望结果：

```text
app/usecases: 11 passed, 0 failed
cli:          9 passed, 0 failed
```

覆盖的端到端断言：

- `src/ledger.mbt` 恰好分块为 `#L1-L11` 与 `#L12-L18`，其余源文件各为单块；
- 默认 `generate`（PageJson）输出 1 个 `overview` 页面，页面出现
  `[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)`，且所有证据块都有可见来源：
  claim/callout 行内引用，mermaid/table/code/list 的 `**图表来源**`/`**表格来源**`/
  `**代码来源**`/`**列表来源**`，citation 的 `**来源**`，以及页首/节末来源；
- 渲染正文中没有裸 evidence id 或 `#L` 锚点形状文本（frontmatter、代码围栏、合法链接目标除外）；
- 成功页 `links/references/mermaid/frontmatter/contract` 全部执行，`report.json` 的
  `not_run` 为 `[]`；
- 同一输入用 replay 模型再次运行，页面、IR 侧车与报告逐字节一致；
- 旧 Markdown 模型输出在默认 PageJson 协议下被 `malformed-json` 扣留，不会发布未校验正文；
- 直接调用 `@document.validate_rendered_citations`（app 层 4 个审计测试）：干净页通过、零错误且确定性；
  只改 claim 引用的 label 行号（href 仍为合法 `#L12-L18`）→ `citation_mismatch`；
  label 去掉行号 → `citation_line_missing`；改 anchor → `citation_mismatch`；
  删除 claim 引用（保留页首/节末来源）→ `citation_missing`；
  池内但未被 IR 引用的 `src/ledger.mbt:L1-L11` 或伪造路径 `src/fake.mbt` → `citation_mismatch`；
  正文注入裸 `src/ledger.mbt#L12-L18` 或 `#L12-L18` → `citation_id_leaked`；
- CLI 审计专属负例（6 类篡改，links/references/contract/mermaid/frontmatter 全部仍通过，
  只有渲染审计拒绝）：label 行号错配 → `citation_mismatch`；label 去行号 → `citation_line_missing`；
  删 claim 行内引用、删全部引用 → `citation_missing`；正文裸 evidence id → `citation_id_leaked`；
  伪造池内未 IR 引用（`src/ledger.mbt:L1-L11`，href 在 allowlist 内）→ `citation_mismatch`。
  `mw validate --strict` 与普通 `mw validate` 均 exit 6，stderr 含
  `error: citation: overview/overview.md: <code> at <location>: <detail>`，
  汇总为 `is_ok: false`、`error_pages: 1`；恢复干净页后 strict 重新 exit 0；
- 篡改 anchor（`#L12-L18` → `#L12-L19`）后 strict 与普通 validate 均 exit 6，
  并同时报告 `error: citation: overview/overview.md:` 与 `citation_mismatch`；
- `--output-format markdown`：参数仍词法通过，但 `generate` 与 `update` 持久化路径均 exit 2，
  stderr 含「Markdown 仅作为 PageJson 的渲染产物存在」与「--output-format json」提示，
  模型 0 调用、FakeFileSystem 无任何产物；
- 旧协议 state（`state.prompt_version = "page-json@1"`）：
  * 无人工修改：update 与 generate 均 exit 0、每个计划页重生成（本夹具 1 页 → 1 次模型调用）、
    stderr 告警含旧 token 与新 token（`page-json@1+citation-render@1+structure@2`），state 改写为新 token；
  * 人工修改旧协议页且未传 `--force`：update 与 generate 均 exit 2、模型 0 调用、
    stderr 要求 `--force` 并说明旧协议已退役、人工页面内容与旧 state 原样保留；
  * 传 `--force`：exit 0、重生成覆盖人工页、页面 == `expected/overview.md`、state 写新 token；
- app 层 `update_incremental` 保留旧协议下人工修改（warning + pending）的语义不变；
  CLI 持久化层在其上增加了上述 `--force` 门禁（ADR-010 §G）；
- CLI 默认生成页面与 `expected/overview.md` 逐字节一致（96 行 / 6,252 字节，全文校验和
  `539023231`、正文 `716832083`；ADR-015 本地目录 commit 缺失标记为
  `local-directory-no-commit`），干净页 strict 与普通 validate 均 exit 0。

## 2. 固定输出片段（`expected/overview.md`）

默认 `--out wiki` 时页面落在 `wiki/overview/overview.md`，相对引用前缀为 `../../`。
以下为期望页面中的关键行（完整 96 行、6,252 字节见 `expected/overview.md`）：

```markdown
> **本文引用的文件**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)、[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)、[src/storage.mbt:L1-L30](../../src/storage.mbt#L1-L30)、[README.md:L1-L6](../../README.md#L1-L6)、[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)、[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)

Ledger 的公开算术入口位于第 12 至 18 行：add 返回两个整数之和，double 返回一个整数与自身之和。[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)

**本节来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)

**图表来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)

**表格来源**：[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)

**代码来源**：[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)

> 警告：本仓库只用于离线验收：不要写入真实凭据或私有源码，也不要把夹具输出当作真实项目文档。[src/storage.mbt:L1-L30](../../src/storage.mbt#L1-L30)

**列表来源**：[README.md:L1-L6](../../README.md#L1-L6)

**来源**：[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)、[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)
```

页面 frontmatter 由系统注入：`title` / `slug: "overview"` / `order` / `generated_at`
（确定性占位）/ `commit: "local-directory-no-commit"`（ADR-015 本地目录无 commit）/ `model` / `language` / `confidence: "high"` /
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

演示相关约定：

- PageJson 是唯一发布协议；`--output-format markdown` 会以 exit 2 被拒绝，不会发起模型调用或写产物。
- 修改 `wiki/overview/overview.md` 后运行 `mw validate --strict` 会因渲染引用审计失败而 exit 6
  （`error: citation: overview/overview.md: ...`），普通 `mw validate` 同样 exit 6；
- 旧协议 state（例如 `prompt_version = "page-json@1"`）不会被静默沿用：无人工修改时自动重生成；
  若有人工修改，则必须显式传 `--force` 才会覆盖并升级到新协议。

## 4. 验收断言速查（ADR-010）

| 验收点 | 断言 | 位置 |
|---|---|---|
| AC1 | 页面出现 `[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)`，无裸 evidence id；code/list 有来源行 | app 11 测试 + CLI 9 测试 |
| AC2 | 成功页 `not_run: []`；旧 Markdown 模型输出被 `malformed-json` 扣留；`--output-format markdown` 在 generate/update 均 exit 2、模型 0 调用、无产物 | app + CLI 测试 |
| AC4 | 渲染审计拒绝 label 行号错配/缺行号/anchor 错配/删引用/裸 id/伪造引用 | app 直接调用审计 + CLI 审计专属负例 |
| AC5 | 干净页 strict/普通 validate exit 0；6 类仅审计拒绝的篡改与 anchor 篡改在 strict/普通 validate 均 exit 6 + `error: citation:` | CLI 测试 |
| AC6 | 旧协议指纹不被静默沿用；无人工修改自动重生成；人工修改旧协议页需 `--force`（update 与 generate 同规则） | app（update_incremental 语义）+ CLI（持久化门禁） |
| AC9 | 离线可复现 demo + 固定片段 | 本文件 + `expected/overview.md` |

> 最终状态：ADR-010 引用可核对硬约束已全部落地（WP1–WP4、WP2b/WP3b/WP3c 测试迁移、WP3 follow-up 真实入口预检与 WP5 文档/版本 0.1.5 均已合并；实现结论见 `docs/decisions.md`）。唯一发布协议为
> PageJson + 渲染后引用审计；`--output-format markdown` 退役（CLI 真实入口预检 exit 2），Markdown 仅作为 PageJson 渲染产物；旧协议 state 由
> `prompt_version` 门禁与 `--force` 升级；0.1.5 已于 2026-12-16 发布到 mooncakes（registry 200 OK，checksum c094c534…），0.1.6（提示词页内契约声明与扣留诊断）随后发布（registry 200 OK，checksum 1bc215d0…）；GitHub Release 附件/标签与三平台 CI 待授权。完整门禁以 `moon run scripts/gate.mbtx` 为准。
