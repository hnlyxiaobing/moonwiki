# MoonWiki L2 真实链路验收证据（2026-12-11）

> 历史证据：记录 2026-12-11 的实测结果；当前实现状态与偏差见 [m4-delivery.md](m4-delivery.md)。

| 项目 | 内容 |
|---|---|
| 执行日期 | 2026-12-11 21:00–23:00 (Asia/Shanghai) |
| 执行人 | Lead（用户授权：真实外网 + 真实 Ark 模型 + 直连；不设预算上限） |
| 被测版本 | 批次 1 收口 `29f071d`（gate PASS / 1456 tests）+ task-5 update 增量 `cdfbf2e`/`4172622` + L2 发现的三个热修 `e349b79`、`617b271`、`81e6248`（详见 §5） |
| 构建 | `moon build --target native --release src/cli` → 2,509,312 B 单二进制（`mw.exe`），`mw version` = `moonwiki 0.1.0` |
| 模型/协议 | `deepseek-v4.1-flash`，OpenAI-compatible（`https://ark.cn-beijing.volces.com/api/coding/v3/chat/completions`） |
| 凭据 | Ark key 与 GitHub token 均只在进程环境变量中注入（`--token-env` 传 **变量名**），未写入任何文件/argv/URL/日志/报告；产物中已检索确认无 `gho_`/Bearer 值 |
| 预算 | 用户裁决「不设上限、用完为止」；实际请求数与 token 逐项记录于 §4 |
| 机密脱敏 | 本文件与所有输出均不含 key/token；日志中的扫描告警只含类别+路径+offset |

## 1. 结论摘要

| 验收项 | 结果 | 说明 |
|---|---|---|
| 协议可用性 | **PASS** | Ark coding plan 的 `/chat/completions` 返回 200；一次最小调用 1.7s / 54 tokens |
| AC-1 公开仓库生成 | **PASS** | `hnlyxiaobing/toml`（public）真实 clone + 真实模型生成：exit 0，1/1 页接受，84 chunks，index+state 落盘，引用/链接/Mermaid 校验 0 错误 |
| AC-6 检索索引 | **PASS** | 生成后 `.moonwiki/index/{chunks.jsonl,manifest.json}` 存在；`mw search "toml parse table"` 命中 10 条（本地 source） |
| AC-7 质量校验拦截 | **PASS** | 干净产物 validate exit 0；注入 `<script>`/javascript 链接/受限 Mermaid 后 validate exit 6、error_pages=1；恢复后 exit 0 |
| AC-2 私有仓库 | **PASS（分解验证）** | 无 token → exit 3 auth failed；有 token → 私有 clone 成功（plan 6 页）；私有代码 + 真实模型生成 exit 0（scope 到 `crates/disktree-scan`），validate/search 均通过，产物无凭据。受「单一 `--token-env` 同时用于 git 与模型」限制，私有远程 clone + 远程模型**无法在一次调用同时鉴权**，列为已知限制 |
| AC-10 企业网络 | **部分 PASS / unverified** | 直连（用户确认）下 provider 与 GitHub 均通；企业代理 + 自定义 CA 端到端 **unverified**（本环境无代理/CA）；凭据不泄露已实测 |
| 敏感信息扫描（spec §10.3） | **PASS（启发式）** | 真实仓库触发 `high_entropy_string` 告警（只含类别+路径+offset，值已脱敏），请求中不含原值（离线单测+本次实测告警） |
| 发布事务 state | **PASS** | `.moonwiki/state.json` 作为 terminal marker 落盘，`complete=true`，`schema_version=1`；AC-2 私有仓 state 含真实 `pages[].deps`（task-5 增量语义） |

## 2. AC-1 公开仓库真实生成（`hnlyxiaobing/toml`）

命令（key 同进程注入，未进 argv）：

```
mw generate https://github.com/hnlyxiaobing/toml \
  --provider openai-compatible --model deepseek-v4.1-flash \
  --base-url <ark.base> --token-env MOONWIKI_ARK_KEY \
  --timeout-ms 180000 --max-tokens 200000 --json
```

结果：**exit 0**，wall 88.5 s（含 clone + 1 页生成 + index 导出），usage input=2121 / output=5409 tokens。

产物（`D:\MoonBit\l2\ac1`）：

| 文件 | 说明 |
|---|---|
| `wiki/00-overview.md` (8,618 B) | 中文 overview 页，引用 `README.mbt.md#L1-L200` 等 evidence |
| `wiki/SUMMARY.md` | 导航 |
| `wiki/report.json` | pages planned/written/failed、usage、validation（全 0 error）、coverage（eligible 32/analyzed 32） |
| `.moonwiki/state.json` (478 B) | schema v1、complete=true、pages.overview.status=generated、last_generated_hash/observed_hash 一致 |
| `.moonwiki/index/chunks.jsonl` (463,079 B) / `manifest.json` | BM25 索引，84 chunks |

告警（预期行为）：`warnings: ["sensitive kind=high_entropy_string evidence=coverage_improvement_comprehensive_test.mbt#L1-L200 ... offset=2463"]` —— 只含类别/路径/offset，**不含命中值**。

## 3. AC-6 / AC-7 / AC-2 / AC-10 细分

### AC-6 检索索引
- `mw search "toml parse table" <本地 clone 路径> --json` → `hits=10, index_chunk_count=84, exit 0`。
- 偏差：`mw search` 不接受远程 URL（本地 adapter 拒绝 remote source，exit 3）；产品规格示例即仓库内本地用法，故以本地 clone 实测为证据。远程 source 支持列为已知限制。

### AC-7 校验拦截
- 干净产物：`mw validate <本地 clone> --out wiki --json` → exit 0，is_ok=true，pages=2。
- 注入 `<script>alert(1)</script>` + `javascript:` 链接 + `click A "javascript:..."` Mermaid 后：**exit 6**，is_ok=false，error_pages=1；恢复后 exit 0。与 product-spec AC-7 一致。

### AC-5 成本上限（观察，非本轮 L2 硬性项）
- 真实 provider 下以 `--max-tokens 500` 跑公开仓库：单页预算预留超出上限 → `model.failed class=budget_exhausted`，全部页失败后 CLI 以 **exit 8** 结束且不写 report（已知偏差：产品规格期望 exit 5 并保留已完成页；1 页仓库没有可保留页，故未触发“部分保留”路径）。**多页仓库 + 部分成功 + exit 5 的真实路径本轮未实测（unverified）**，离线 L0 已覆盖。

### AC-2 私有仓库（`hnlyxiaobing/disktree`，private）
- **无 token**：`mw generate <private url> --dry-run` → **exit 3**，`remote-authentication-failed: could not read Username`（正确失败，且无终端提示）。
- **有 token**（`gh auth token` → `$env:MOONWIKI_GH_TOKEN`，`--token-env MOONWIKI_GH_TOKEN`）：clone 成功，plan_total=6 页（dry-run 不调模型）。
- **生成成功**（`gh repo clone` 到本地私有 clone，`--subdir crates/disktree-scan`，真实模型）：exit 0，1/1 页接受，16 chunks，12,580 tokens，104 s；产物 `wiki/00-crates-disktree-scan.md` (6,325 B)、report、state、index 齐全；敏感扫描告警 3 条（`Cargo.toml`/`tests/agent.rs` 中的高熵串），仅类别+路径+offset，值已脱敏。
- 产物复核：`mw validate <本地私有 clone> --subdir ... --out wiki` → **exit 0**；`mw search ...` → **hits=10**；对 wiki/report/state/index 全量检索 `gho_`/`github_pat_`/`Bearer ...`/`MOONWIKI_ARK_KEY=` → **0 命中**（凭据不泄露）。
- **已知限制（产品级）**：`--token-env` 同时用于远程 git 与模型 provider，无法在一次调用里为两个不同 host 提供不同凭据；「私有远程 clone + 远程模型一次完成」当前 **unverified**，建议后续加独立 `--source-token-env`（类似 `--token-env` 的语义拆分）。

### AC-10 企业网络 / 凭据
- 直连实测：Ark provider 与 GitHub 均可达（用户确认无代理/无自定义 CA）。
- 凭据不泄露：日志/NDJSON/报告/state 中未出现 key/token 值（仅 env 变量名）；`mw doctor` 仅报告 env 存在性。
- **unverified**：企业代理、自定义 CA、内网 OpenAI 兼容网关的端到端（本环境不具备）；未做重定向/跨源凭据转发实测。

## 4. 真实请求与 token 账本（逐次记录）

| # | 用途 | 请求数 | 结果 | token（输入+输出） |
|---|---|---|---|---|
| 1 | 协议最小冒烟（`deepseek-v4.1-flash`） | 1 | 200，1.7 s | 38 + 16（全部 reasoning，content 为空） |
| 2 | 模型候选延迟探针（`doubao-seed-2.1-lite`） | 1 | 200，35.8 s | 85 + 2877 |
| 3 | 模型候选延迟探针（`doubao-seed-2.0-mini`） | 1 | 200，21.6 s | 72 + 2941 |
| 4 | 模型候选延迟探针（`deepseek-v4-flash`） | 1 | 200，22.4 s | 119 + 2110 |
| 5 | AC-1 首次生成（默认 30s 超时） | 3 次尝试 | 全部 `retryable_timeout`，exit 8 | 未取得 usage（超时不返回） |
| 6 | AC-1 真实生成（`--timeout-ms 180000`） | 1 | **200**，exit 0 | 2121 + 5409 |
| 7 | AC-2 私有 clone（dry-run，无模型调用） | 0 | clone 成功，plan 6 页 | 0 |
| 8 | AC-2 本地私有仓生成（`crates/disktree-scan`） | 1 | **200**，exit 0 | 3315 + 9265（合计 12,580） |

合计（截至 #8）：真实请求 **9** 次、已知 token **26,368**（#5 的 3 次超时尝试 usage 未取得，不计入；超时请求在 gateway 侧可能已计费，未验证）。另有 2 次失败的本地调试运行因全部页面被门禁/预算拦下，未产生额外完成用量（可能产生未计入的 gateway 侧消耗）。

## 5. L2 发现并已修复的真实路径缺陷（M2 遗留）

1. **空文本 chunk 导致真实仓库生成直接 exit 8**（离线夹具未覆盖）：真实仓库包含纯空行 chunk（`text=""`），而 `EvidenceItem` 契约要求 text 非空，`build_context_pack` 直接把整轮生成判失败，错误信息误报为 `missing evidence_id`。**修复**：`e349b79` 在构建证据时跳过 empty-text chunk（不进入模型证据）。这是 M2「真实仓库 + 真实模型未串起」遗留缺陷，L2 首次暴露。
2. **默认 30 s 请求超时对真实生成过短**：一次页面生成实测 20–90 s，默认超时导致 3 次重试全部 `retryable_timeout`。**修复**：`617b271` 新增 `--timeout-ms`（generate/update），透传 `NetworkSettings::with_timeout_ms`，平台侧做范围校验。
3. **链接/HTML 校验误伤代码块**：`validate_markdown_links` 在整个正文上扫描 raw HTML/图片/链接，把 fenced code 里的 Rust 泛型 `<T>`、`![..]`、`](..)` 当成非法标记 → 真实 Rust 页面被发布前门禁 withheld，全部页失败后表现为 exit 8（“emit_artifacts requires at least one artifact”，无诊断）。**修复**：`81e6248` 在渲染校验前把 fenced code block 置空（代码是字面量不是标记），并加回归测试；修复后 AC-2 私有仓生成立即通过。

## 6. 未验证 / 已知限制（unverified）

- 企业代理 + 自定义 CA + 内网网关端到端（AC-10 网络分支）：未实测。
- 「私有远程 clone + 远程模型」单次调用：受单 `--token-env` 限制，未实测（已分解验证）。
- `report.json` 的 `generated_at` 为 `1970-01-01T00:00:00Z`、远程 source 的 `commit/snapshot_id` provenance 为 null/空（确定性注入的占位）；不宣称真实时间戳/commit 溯源。
- `state.json` 在 generate 路径 `deps=[]`（M2 冻结 GenerateReport 不暴露每页依赖；由 task-5 update 增量补充）。
- `page.done` 事件 payload 的 page id 为空字符串（cosmetic，不影响产物）。
- 真实 kill/断电/磁盘满/跨进程锁仍为确定性注入（见 m2-batch1-delivery §4）。
- macOS/Linux 的真实网络 L2 未做（仅 Windows 本机 + CI 离线三平台）。
- 质量分数（L3 rubric/断言支持度）不在本文件范围，见 L3 证据文档。
- 模型成本：`estimated_cost_micros=0`（未配置 pricing table；价格由用户维护，本次未配置）。
- 敏感扫描为确定性启发式（高熵代理、非 Shannon），false-negative rate 未验证。
