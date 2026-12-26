# MoonWiki 运行、部署与发布维护

## 1. 安装与运行环境

- 平台：Windows x86_64、Linux x86_64、macOS arm64（macOS Intel 暂不提供）；需要系统 `git` 与 `moon 0.1.20261207+`。预编译二进制见 GitHub Releases（校验 SHA256SUMS）；Mooncakes `moon install hnlyxiaobing/moonwiki/src/mw`；库依赖 `moon add hnlyxiaobing/moonwiki`。
## 2. 配置与信任域

- 用户级可信配置 `~/.moonwiki/config.toml`（Windows `%USERPROFILE%\.moonwiki\config.toml`）为六个 `model.*` 键：`model.{provider,model,base_url,token_env,max_output_tokens,response_timeout_ms}`；`max_output_tokens` 256..16384，`response_timeout_ms` 1..600000（默认 300000）；`token_env` 只存变量名，拒绝 `sk-`/空格值。优先级：显式 CLI `--timeout-ms` > 用户配置 `model.response_timeout_ms` > 默认 300000 ms；连接/TLS 超时默认 15000 ms（不超过响应超时）。
- 仓库 `.moonwiki.toml` 不可信，仅白名单且只能收窄/提高门槛：`project.{language,output,max_pages}`、`repository.{include,exclude,max_files,max_size_mib}`、`monorepo.{scope,allow_partial,max_deep_packages}`、`quality.{require_citations,require_mermaid_check,coverage_warn_below,min_source_citation_ratio}`（≥0.60）、`filters.{exclude_tests,exclude_fixtures,exclude_archives}`、`planner.{thin_max_files,thin_max_bytes}`；provider/model/base_url/api_key_env/proxy/CA/pricing 被忽略告警，`mw config set` 拒绝 exit 2；仓库 `scope=all`/关闭质量校验无效。
- 凭据：`--source-token-env` 仅远程 git，`--token-env` 仅模型；仅命令行显式 `--token-env` 可在省略 source 变量时回退 git 凭据；用户级/平台推断变量不回退；代理/CA 仅显式 `--proxy/--no-proxy/--ca-bundle` 或环境；凭据不写 URL/argv/日志/缓存/报告。
- 价格表：独立 `.moonwiki/pricing.toml`（`mw config pricing init/set/list`、`--pricing-path`），`[models."<model>"]` input/output USD per million；无表只记 token；`--max-cost` 缺模型价格行 exit 2。
- `mw mcp` 不新增可信配置键、不读取 `~/.moonwiki/config.toml`、不引入凭据概念；仓库 `.moonwiki.toml` 仍只经既有安全白名单收窄（告警只走 stderr）。

## 3. 命令与退出码

- `generate <source>`：`--out <dir>` 默认 `wiki`（绝对/仓库外需 `--source-links none`）；`--lang zh|en`；`--output-format json`（`markdown` exit 2）；`--source-links relative|none|remote`+`--source-base`（remote 需 commit）；`--scope auto|all|changed|packages:<glob>`（all 需 `--allow-large-repo`；changed 需可信旧 state/固定 wiki）；`--package/--exclude-package`；`--max-pages <n|auto>`；`--max-tokens/--max-cost/--max-output-tokens`；`--strict-quality`；`--planning deterministic|llm`、`--replan`；`--generator llm|hybrid|deterministic`；`--min-source-citation-ratio`；`--thin-max-files/--thin-max-bytes`；`--include/--exclude`；`--subdir/--branch/--tag/--commit`；`--concurrency <n>`（默认 1 串行；2..4 opt-in 仅 `llm`，>4 夹 4）；`--reasoning-effort none|minimal|low|medium|high`（仅 `generate`/`update`，OpenAI 兼容，省略时 `glm-5.3-flash` 默认 `low`，不占六 `model.*` 键）；`--timeout-ms`（默认 300000，覆盖用户配置）；`--force/--no-cache/--single-file/--index/--dry-run/--json/--no-progress/--verbose`。
- `update <source>`：固定 `wiki/`；无变化 0 次调用；旧协议无人工修改自动重生成、人工修改需 `--force`；支持 `--scope changed`、`--planning/--generator`、`--source-links/--source-base` 等；不支持 `--out`/`--max-pages`/`--single-file`/`--include/--exclude`；仓库配置仍生效。
- `validate [source]`：默认链接/Mermaid/frontmatter+引用与渲染审计；`--strict` 加严格 frontmatter/页面契约/源码占比；`--out wiki`、`--min-source-citation-ratio`；失败 exit 6（`error: citation:`/`error: contract:`/`error: strict-*`）。
- `search <query> [source]`：优先 `.moonwiki/index/bm25/`，缺失/损坏/不兼容 warning 回退内存重建；`--limit` 默认 10；`--json` 保留 `hits` 并 additive `hit_details`/`index_source`/`warnings`；`--index` 默认 `.moonwiki/index`。`index rebuild [source]` 重建 chunks/manifest/bm25；`--embed` v0.1 exit 2。`config list/get/set [--user]`、`config pricing init/set/list`；`doctor` 离线检查 git/配置信任域/价格表/凭据变量存在/可写性/平台；`version`。
- `mcp [source]`：只读 stdio MCP Server（ADR-065）；`--subdir <path>`、`--out <dir>`（默认 `wiki`）、`--index <dir>`（默认 `.moonwiki/index`）；仅本地源（远程 URL exit 2），未知标志（含 model/provider/token/proxy）exit 2；`--out`/`--index` 须为安全相对路径。换行分隔 JSON-RPC 2.0，stdout 仅协议响应（逐行 flush）、诊断走 stderr、stdin EOF exit 0；`initialize` 协商 `2024-11-05`/`2025-03-26`/`2025-06-18`（未知回最新），通知不回包，`ping`/`tools/list`/`tools/call`；不支持批量数组（-32600）。工具：`search {query,limit?}`（1..50 默认 10，结果与 `mw search --json` `hit_details` 一致）、`read {path,start_line?,end_line?}`（仅索引源码路径或 `<out>/` 下 `.md`/`.json`；默认 120 行/上限 400 行/文件 ≤2 MiB/输出 ≤512 KiB；拒绝绝对路径、`..`、反斜杠、`.moonwiki/**`、`.git/**`、未索引路径）、`coverage {}`（`<out>/coverage.json` 标量摘要）；工具执行失败为 `result.isError=true` 安全文本。只读、零模型、零网络、零写文件、零缓存；不支持 HTTP/SSE/Streamable HTTP/resources/prompts/写工具。
  - MCP 客户端配置示例（stdio）：`{"mcpServers":{"moonwiki":{"command":"mw","args":["mcp"]}}}`；仓库不在当前目录时用 `["mcp","/path/to/repo","--out","wiki","--index",".moonwiki/index"]`。先运行 `mw generate` 或 `mw index rebuild` 生成索引/wiki 产物。
- 退出码：0 成功；2 参数/配置（scope all 缺 allow、changed 缺 state、绝对 out 与 relative 冲突、embed、markdown 退役、旧协议人工修改未 --force、remote 缺 base/无 commit、非法阈值、max-cost 缺价格表、doctor blocking、mcp 未知标志/远程源/非法目录）；3 仓库访问；4 仓库限制（文件数/总字节/eligible 单文件超限）或显式范围/页数收缩未 `--allow-partial`（auto 收缩与 dry-run 不返回 4）；5 预算耗尽保留部分；6 严格校验失败；7 模型失败/全扣留（非 Git 本地不再 7）；8 内部错误（锁/取消/状态损坏）。

## 4. 产物与状态布局

- 布局：`wiki/`（SUMMARY、overview/overview.md、architecture|layers|flows|api|modules/<pkg>/...、厚包子页 modules/<pkg>/<seg>/、index/other-modules/、coverage.md/json、report.json、--single-file 的 wiki.md）；`.moonwiki/`（state.json schema v1：prompt_version=`page-json@1+citation-render@1+structure@2`、citation_policy、commit_reason、complete、逐页 fingerprint、非 llm generator/slot_schema_version；plan.json 仅 `--planning llm`；scope.json；ir/；index/chunks.jsonl+manifest.json+bm25/{manifest,docs,postings}.jsonl；txn/ 运行期）。建议提交 wiki/、state.json、ir/（可选 plan/index）；pricing.toml/临时文件不提交。
- 旧协议 state：token 不同且无人工修改→告警+全量重生成；有人工修改未 `--force`→exit 2（0 调用、内容/旧 state 保留）；`--force` 后按新协议重写。旧扁平 `wiki/*.md` 只 warning+`legacy_layout_detected`，不删除/迁移。
## 5. 反馈与排障

- 反馈：stderr 状态行（`--no-progress` 关），启动行含 `timeout_ms`/`connect_timeout_ms`/`profile=<id>[slow|unverified]`；慢模型或 timeout <300000ms 启动前告警；连续 3 次同类本地失败且无成功页触发运行级熔断并聚合告警一次；`--concurrency >1` 失败原因记 `worker-*` 计入 `unknown_*`；`--json` stdout NDJSON（ts/seq，`model.attempt.start/attempt`）；完成摘要与告警 stderr 一次；敏感扫描仅聚合数。
- 恢复/排障：`update` 保留人工修改并标 needs_review/pending_regeneration，validate exit 6 提示 `mw update --force`；异常用 `validate --strict`/`doctor`/`index rebuild`；发布事务 staging+journal+backup+temp/fsync/rename，崩溃按 journal 前滚/恢复；锁占用先确认无并发 `mw`；损坏/未来 major state 停止并提示重建路径。

## 6. 发布流程（维护者）

- 单一版本：`moon.mod version` == `src/cli/commands.mbt` 的 `CLI_VERSION`（gate 检查）；最新已发布 `v0.2.2`（2026-12-25，含 ADR-041～063；Release run 51765277889 三平台归档+SHA256SUMS，mooncakes `@0.2.2` 已验证；包管理分发见 project-status/ADR-062/063），上一版 `v0.2.1`（run 51756953852）、`v0.2.0`（run 51482126419）、`v0.1.9`（run 50858414020）。版本系列口径按 ADR-041。
- 步骤：门禁全绿+工作树干净 → 更新版本 → `moon run scripts/release.mbtx -- all`（本地构建/归档/校验，产物 `_build/release/dist/mw-<ver>-<os>-<arch>.zip|tar.gz`+`SHA256SUMS`）→ 推 tag `v<version>`（release.yml 三平台 build+verify、合并 SHA256SUMS `--expect 3` 并自动 `gh release create/upload --clobber`；手动 workflow_dispatch 只上传 artifact）→ mooncakes：`moon publish --dry-run` 后 `moon publish`（需用户授权）。
- 约束：POSIX 归档 `chmod +x`；Windows runner 已装 MoonBit 时跳过安装；不做签名/notarization、不声明 bit-for-bit 可复现；macOS Intel 不提供；release.mbtx 子命令 build/verify/checksums/all/version/self-test。未验证边界见 project-status.md。
- macOS runner 容量：GitHub hosted macOS arm64 队列容量紧张，`macos-latest`/`macos-26`/`macos-15` 可能在排队约 15 分钟后以 `The job was not acquired by Runner` 取消 job（拿到 runner 后 gate 约 1m44s，与 Linux/Windows 相当）。缓解：同 ref 取消旧 run；`ci-retry.yml` 仅在全部失败 job 均为未分配 runner（0 steps + annotation）时自动 `gh run rerun --failed`（最多 5 次），普通失败不重试；本地可 `moon run scripts/watch_run.mbtx -- <run-id|tag|latest> --repo hnlyxiaobing/moonwiki`。彻底解决需 self-hosted/第三方 Apple Silicon runner。
