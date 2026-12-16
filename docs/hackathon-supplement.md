# MoonWiki 黑客松补充材料（草稿）

> 状态：2026-12-16 草稿，随版本 `0.1.5` 本地发布候选整理。**0.1.5 尚未发布**（未 `moon publish`、未上传 GitHub Release）；mooncakes 最近已发布版本为 `0.1.4`。本文不宣称真实模型质量指标，相关结论见 [project-status.md](project-status.md) §6 的 `unverified` 清单。

## 补充说明正文（约 390 字）

针对初审提出的三点，本轮已按 ADR-010 完成引用可核对硬约束改造。一、源码出处核对与逐条行号：所有事实性声明与带证据的图表、表格、代码、列表块均由系统按证据坐标渲染为 `[path:Lstart-Lend](...#Lstart-Lend)` 并附可见来源行，页首与每节末尾亦有来源汇总，模型无法自行制造路径、行号或链接，正文不出现裸 evidence id；发布前由产物级审计 validate_rendered_citations 对实际写入的 Markdown 逐 token、逐块与全局核对标签、行号、锚点与证据一致性，citation_missing、citation_line_missing、citation_mismatch、citation_id_leaked 任一命中即扣留页面。二、默认 Markdown 未核验分支已退役：--output-format markdown 在 CLI 真实入口预检阶段以 exit 2 拒绝，不调用模型、不写产物；发布链路唯一为 PageJson 严格解析、模板、系统渲染、审计、发布，不存在绕过校验的发布分支；旧协议 state 也不会被静默沿用，无人工修改自动重生成，存在人工修改须显式 --force。三、JSON 分支不再丢弃行号：渲染契约保证每条引用保留行号与锚点（含代码来源、列表来源等），审计以实际渲染产物为对象验证，缺行号、错锚点、不一致或删改引用都会阻断发布；mw validate 默认与 --strict 均复跑该审计，离线夹具 expected/overview.md 固定展示 `[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)`，可直接核对。离线复现：app 11 项与 CLI 8 项验收测试全部通过，完整门禁 PASS、1786 项测试通过；真实模型在新契约下的通过率与行号准确率仍待 L4 实测，不作夸大。

## 逐条对应初审驳回三点

| 初审意见 | 本轮落地 | 证据位置 |
|---|---|---|
| (1) MVP 未实现申报承诺的源码出处核对与行号输出 | PageJson 是唯一发布协议；系统按证据坐标渲染 `[path:Lstart-Lend](...#Lstart-Lend)`；每个带证据 block 有可见来源（claim/callout 行内；mermaid/table/code/list 的 `**图表来源**`/`**表格来源**`/`**代码来源**`/`**列表来源**`；citation 的 `**来源**`；页首/节末来源）；正文不出现裸 evidence id | `src/core/document/{render,rendered_citations}.mbt`；ADR-010 §C/§D（[decisions.md](decisions.md)）；[生成设计](wiki-generation-design.md) §4.3/§5.4 |
| (2) 默认 Markdown 生成分支发布未经核验的证据编号 | Markdown 未核验分支已退役：CLI 真实入口预检 `--output-format markdown` 以 exit 2 拒绝（模型 0 调用、无产物）；API/app 入口 fail closed；发布链路唯一为 PageJson → 模板 → 系统渲染 → 审计 → 发布；旧协议 state 不静默沿用（自动重生成 / 人工修改 `--force` 门） | `src/cli/assembly.mbt`、`src/cli/{persist,commands}.mbt`、`src/app/usecases/{generate,update}.mbt`、`src/api/session/accessors.mbt`；ADR-010 §A/§B/§E/§G |
| (3) JSON 分支渲染时丢弃逐条引用行号、不可核对 | 渲染契约保留每条引用行号与锚点（含 code/list 来源行）；产物级审计 `validate_rendered_citations(page, markdown, evidence_pool, resolver)` 对**实际渲染产物**逐 token/逐 block/全局核对，期望 label/anchor 独立由证据坐标推导；4 个 Blocking code（`citation_missing`/`citation_line_missing`/`citation_mismatch`/`citation_id_leaked`）阻断发布；`mw validate` 默认与 `--strict` 均复跑审计并 exit 6 | `src/core/document/rendered_citations.mbt`、`src/api/session/accessors.mbt`、`src/cli/commands.mbt`；ADR-010 §D/§F；[生成设计](wiki-generation-design.md) §5.3/§5.4 |

## 版本、分支与关键提交

- 版本：`moon.mod` / `CLI_VERSION` = **0.1.5**（本地发布候选，**尚未发布**）；最近已发布到 mooncakes 的版本为 `0.1.4`（提交 `8913687`）。
- 分支：`fix/citation-provenance`（基线 `12f60c2`；WP1–WP4、WP2b/WP3b/WP3c 与 D follow-up 已合并，最新合并提交 `96c5aee`；WP5 为文档/版本/发布候选提交）。
- 关键提交范围：
  - WP0 ADR：`00e51f1`（`docs/decisions.md` 新增 ADR-010）；
  - WP1 渲染契约与审计：`7b4224d`；
  - WP2 发布门禁/协议/旧 state 门：`6607911` + follow-up `6a847c9`；
  - WP3 validate 审计与 CLI：`8344e43`；WP3 follow-up（真实入口 markdown 预检）：`4a8b95f`（merge `96c5aee`）；
  - WP4 离线验收夹具：`98f3c7c`、`656d1b9`、`28144df`、`e73a0a0`；
  - 测试迁移：WP2b `09ec651`、WP3b `8aab093`、WP3c `9a3dd35`；注释清理 `d637b29`；
  - WP5：本文件所在提交（文档、版本 0.1.5、发布候选记录、本补充材料）。
- 验收夹具：[`scripts/testdata/citation_acceptance/`](../scripts/testdata/citation_acceptance/README.md)（`repo/` 固定输入、`replay/overview.json` 固定响应、`expected/overview.md` 96 行 / 6,238 字节期望页面、[`EXPECTED.md`](../scripts/testdata/citation_acceptance/EXPECTED.md) 复现与断言说明）。

## 离线复现命令

Windows 请先把 `TEMP`/`TMP` 指到独立外部目录（避免 `_build` 锁与 TGitCache 干扰真实 git 测试）：

```powershell
$env:TEMP = Join-Path $env:LOCALAPPDATA "Temp\mw-supplement"; $env:TMP = $env:TEMP
New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
moon test -p src/app/usecases -f "*citation acceptance*" --no-parallelize   # 期望 11 passed
moon test -p src/cli -f "*citation acceptance*" --no-parallelize            # 期望 8 passed
moon run scripts/gate.mbtx                                                # 期望 PASS（1786 tests）
moon run scripts/release.mbtx -- all                                      # 本地候选构建 + 自检（不发布）
```

## 样例引用片段（来自 `expected/overview.md`）

```markdown
> **本文引用的文件**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、…

Ledger 的公开算术入口位于第 12 至 18 行：add 返回两个整数之和，double 返回一个整数与自身之和。[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)

**本节来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)

**图表来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)

**表格来源**：[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)

**代码来源**：[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)

**列表来源**：[README.md:L1-L20](../../README.md#L1-L20)

**来源**：[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)、[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)
```

`src/ledger.mbt` 被默认 8,000 字节证据预算切成 `#L1-L11` 与 `#L12-L18` 两块，因此标签恒为 `src/ledger.mbt:L12-L18`、锚点恒为 `#L12-L18`；`expected/overview.md` 与默认 `generate` 输出逐字节一致。

## 发布候选与边界

- 本地候选校验：`moon run scripts/release.mbtx -- all` PASS；归档 `_build/release/dist/mw-0.1.5-windows-x86_64.zip`（1,126,923 字节），`SHA256SUMS` 为 `c4ad45bf81d7e0c89ca6b231ae9ff0617f88c0d6929a406dcd5572d5edc7b14f  mw-0.1.5-windows-x86_64.zip`（WP5 首次构建；整合后主工作区重跑摘要 `ebc2e41268c059092ee10232a21b073f3e13898e54939a799c915bef8f8e84a6`；zip 含构建时间戳，摘要随重建变化，以实际 `SHA256SUMS` 为准）；解压自检 `mw version` 输出 `moonwiki 0.1.5`，并在本地 git fixture 上离线 `generate --dry-run --json` 通过（`plan_total=2`）且未写 fixture。
- 尚未执行：`moon publish`、打 tag `v0.1.5`、三平台 release CI、GitHub Release 附件上传（均需用户授权）。本文不宣称 0.1.5 已发布。
- 不夸大：离线证据（门禁、验收夹具、审计负例、旧 state 升级、markdown exit 2）证明契约与门禁逻辑；真实模型在 PageJson + 审计契约下的契约通过率、审计通过率与行号准确率尚未实测，已在 [project-status.md](project-status.md) §6 标为 `unverified`。
- 完整实现结论与提交范围见 [decisions.md](decisions.md) 文末“实现结论（2026-12-16）”；能力、限制与下一步见 [project-status.md](project-status.md)。
