# MoonWiki 运行、部署与发布维护

## 1. 安装与运行环境

- 平台：Windows x86_64、Linux x86_64、macOS arm64（macOS Intel 暂不提供）；需要系统 `git` 与 `moon 0.1.20261207+`（本机验证：moon 0.1.20261218 / moonc 1.0.0-rc3+59b6157b9）。预编译二进制见 GitHub Releases（当前 `v0.3.2`，校验 SHA256SUMS）；Mooncakes `moon install hnlyxiaobing/moonwiki/src/mw@0.3.2`（或省略版本取最新）；库依赖 `moon add hnlyxiaobing/moonwiki`。
- `0.3.2` 安装即用（均零模型零网络、无额外依赖）：继承 0.3.1 的 `mw mcp [source]`（只读 stdio MCP Server，可加 `--workspace <path>`）、`mw init --ci github|gitlab|github-refresh|gitlab-refresh`、`mw workspace search|coverage [--workspace <path>] [--json]`、`mw search` 查询时 `field_code`/`symbol`、`mw generate --structure-coverage complete`、`--source-username` 与离线 VSIX 打包 `node packaging/package_vsix.js`；0.3.2 随版收口 ADR-078 离线审计修复批次与 CLI 修复（`--generator deterministic` 启动状态不依赖模型配置、用法输出 `§` 编码与参数说明补全），默认 `llm`/契约不变，`--embed` 仍拒绝；最小可运行示例见 [examples/quickstart/README.md](../examples/quickstart/README.md)。
## 2. 配置与信任域

- 用户级可信配置 `~/.moonwiki/config.toml`（Windows `%USERPROFILE%\.moonwiki\config.toml`）为六个 `model.*` 键：`model.{provider,model,base_url,token_env,max_output_tokens,response_timeout_ms}`；`max_output_tokens` 256..16384，`response_timeout_ms` 1..600000（默认 300000）；`token_env` 只存变量名，拒绝 `sk-`/空格值。优先级：显式 CLI `--timeout-ms` > 用户配置 `model.response_timeout_ms` > 默认 300000 ms；连接/TLS 超时默认 15000 ms（不超过响应超时）。
- 仓库 `.moonwiki.toml` 不可信，仅白名单且只能收窄/提高门槛：`project.{language,output,max_pages}`、`repository.{include,exclude,max_files,max_size_mib}`、`monorepo.{scope,allow_partial,max_deep_packages}`、`quality.{require_citations,require_mermaid_check,coverage_warn_below,min_source_citation_ratio}`（≥0.60）、`filters.{exclude_tests,exclude_fixtures,exclude_archives}`、`planner.{thin_max_files,thin_max_bytes}`；provider/model/base_url/api_key_env/proxy/CA/pricing 被忽略告警，`mw config set` 拒绝 exit 2；仓库 `scope=all`/关闭质量校验无效。
- 凭据：`--source-token-env` 仅远程 git，`--token-env` 仅模型；仅命令行显式 `--token-env` 可在省略 source 变量时回退 git 凭据；用户级/平台推断变量不回退；`--source-username <name>` 仅 CLI 传入远程 HTTPS git 凭据用户名（默认 `x-access-token`，不写入仓库/用户配置，不新增可信配置键）；远程源仅支持 HTTPS Git URL（GitHub/GitLab/Gitee 通用，无 host 白名单），SSH（`ssh://`、`git@`）、`git://` 与 `http://` 在 source 构造处明确拒绝（exit 2，SSH 需另行设计）；代理/CA 显式 `--proxy/--no-proxy/--ca-bundle` 或环境（`HTTP(S)_PROXY/ALL_PROXY/NO_PROXY` 小写优先、loopback 直连；`--allow-insecure-http` opt-in 非 loopback 明文 bearer；`MOONWIKI_CA_BUNDLE`；自定义 CA 与可导出系统 PEM 根合并追加，Windows 原生根导出未实现/真实链路 `unverified`）；token/secret 不写 URL/argv/日志/缓存/报告。仓库 `.moonwiki.toml` 仍从当前工作目录读取，当 `<source>/.moonwiki.toml` 存在并会被忽略时 stderr 告警并说明生效路径。
- 价格表：独立 `.moonwiki/pricing.toml`（`mw config pricing init/set/list`、`--pricing-path`），`[models."<model>"]` input/output USD per million；无表只记 token；`--max-cost` 缺模型价格行 exit 2。
- `mw mcp` 不新增可信配置键、不读取 `~/.moonwiki/config.toml`、不引入凭据概念；仓库 `.moonwiki.toml` 仍只经既有安全白名单收窄（告警只走 stderr）。
- 工作区清单 `.moonwiki-workspace.toml` 与仓库 `.moonwiki.toml` 同信任级别（ADR-067）：仅 `[[member]]` 的 `id`/`path` 与可选 `out`（默认 `wiki`）/`index`（默认 `.moonwiki/index`）；未知键与 provider/model/base_url/token/凭据/proxy/CA/pricing/url 等键忽略并按 key 名告警且不回显值；成员 `.moonwiki.toml` 仍按自身白名单收窄并生效；不新增可信配置键，可信配置仍仅六个 `model.*` 键。

工作区配置示例（工作区根 `.moonwiki-workspace.toml`，只读、不可信；成员须先各自生成 `wiki/` 与 `.moonwiki/index`）：

```toml
[[member]]
id = "api"
path = "repos/api"
out = "wiki"
index = ".moonwiki/index"

[[member]]
id = "web"
path = "repos/web"   # out/index 省略时默认 wiki / .moonwiki/index
```

```powershell
mw workspace search "parse toml" --workspace . --limit 5 --json
mw workspace coverage --workspace . --json
mw mcp --workspace .
```

## 3. 命令与退出码

- `generate <source>`：`--out` 默认 `wiki`（绝对/仓库外需 `--source-links none`）；`--lang zh|en`；`--output-format json`（`markdown` exit 2）；`--source-links relative|none|remote`+`--source-base`（remote 需 commit）；`--scope auto|all|changed|packages:<glob>|exclude:<glob>`（all 需 `--allow-large-repo`；changed 需旧 state/固定 wiki）；`--max-pages`/`--max-tokens`/`--max-cost`/`--max-output-tokens`；`--strict-quality`；`--planning deterministic|llm`、`--replan`；`--generator llm|hybrid|deterministic`；`--structure-coverage legacy|complete`（默认 legacy，opt-in 页面结构覆盖补偿，仅 CLI，ADR-072）；`--min-source-citation-ratio`；`--thin-max-files/--thin-max-bytes`；`--include/--exclude`；`--subdir/--branch/--tag/--commit`；`--source-token-env <ENV>`/`--source-username <name>`（远程 HTTPS 凭据，用户名仅 CLI、默认 `x-access-token`）；`--concurrency`（默认 1，上限 4，>4 夹 4）；`--reasoning-effort none|minimal|low|medium|high`（仅 `generate`/`update`，OpenAI 兼容，`glm-5.3-flash` 默认 `low`）；`--timeout-ms`（默认 300000）；`--allow-insecure-http`（非 loopback 明文 HTTP bearer opt-in）；`--force/--no-cache/--single-file/--index/--dry-run/--json/--no-progress/--verbose`。固定温度模型（`kimi-k3.1-pro`）请求省略 temperature 字段；`generate --single-file` 在 state additive 写 `single_file` 并让后续 update 刷新 `wiki.md`。
- `update <source>`：固定 `wiki/`；无变化 0 次调用；旧协议无人工修改自动重生成、人工修改需 `--force`；支持 `--scope changed`、`--planning/--generator`、`--structure-coverage`、`--source-links/--source-base` 等；不支持 `--out`/`--max-pages`/`--single-file`/`--include/--exclude`；仓库配置仍生效。`--dry-run` 走同一旧 state 驱动的增量预览（读取 `.moonwiki/state.json` 与已发布页面哈希，输出 `no_change`、`affected`/`affected_pages` 与 `needs_review`，零写入、零模型调用；人工修改页默认保留并提示复核；无旧 state 时告警将全量重建并给出计划预览；`--scope changed --dry-run` 缺可信旧 state 仍 exit 2）。
- `validate [source]`：仅本地源（远程 URL 不支持，exit 3）；默认链接/Mermaid/frontmatter+引用与渲染审计；`--strict` 加严格 frontmatter/页面契约/源码占比；`--out wiki`、`--min-source-citation-ratio`；失败 exit 6（`error: citation:`/`error: contract:`/`error: strict-*`）；存在 state 时对人工编辑/pending 页输出 `error: manual-edit:` 并提示 `mw update --force`。
- `search <query> [source]`：优先 `.moonwiki/index/bm25/`，缺失/损坏/不兼容 warning 回退内存重建；查询时使用确定性 `field_code` 排序（路径 BM25/标题/精确路径/符号声明/精确短语，索引字节与 `content_digest` 不变，ADR-076）；`--limit` 默认 10；`--json` 保留 `hits` 并 additive `hit_details`（含查询时从 `heading_path`/文本推导的 `symbol`，不改磁盘索引/chunks/bm25 字节或 `content_digest`）/`index_source`/`warnings`；`--index` 默认 `.moonwiki/index`；仓库配置收窄时绕过预构建按当前 policy 从源重建，外层 manifest `complete=false` 标 partial+告警。`index rebuild [source]` 重建 chunks/manifest/bm25；`--embed` v0.1 exit 2。`workspace search <query> [--workspace <path>] [--limit <n>] [--json]`：只读跨成员聚合检索（`--workspace` 默认 `.`，可指目录或清单文件；limit 默认 10、范围 1..50；`--json` 输出 `run_finished` NDJSON，`run_id="moonwiki-workspace"`，`hit_details` 带 `member` 且其余字段与 `search --json` 一致；按 score 降序、member id/path/start_line 升序合并；缺成员目录列 `missing_members`，缺索引/wiki 列 `degraded_members` 并标 `partial` 告警，不整体失败）。`workspace coverage [--workspace <path>] [--json]`：聚合各成员 `<out>/coverage.json` 计数并按聚合和重算比例，显式列 `included_members`/`missing_members` 与口径；目标比例分母固定 `eligible_code`（ADR-042，`eligible_supported_code` 仅信息字段绝不作分母），任一纳入成员缺 `eligible_code` 省略该比例并告警；无可聚合成员 exit 2（ADR-067）。`config list/get/set [--user]`、`config pricing init/set/list`；`doctor` 离线检查 git/配置信任域/价格表/凭据变量存在/可写性/平台；`version`。
- `init [--ci <template>]`：写 `.moonwiki.toml`/`.moonwiki/pricing.toml`/`.moonwiki/.gitignore`（已存在跳过）；`--ci github|gitlab|github-refresh|gitlab-refresh` 追加写入对应 CI 模板（幂等不覆盖，未知值 exit 2，ADR-066）。
- `mcp [source]`：只读 stdio MCP Server（ADR-065）；`--subdir`、`--out`（默认 `wiki`）、`--index`（默认 `.moonwiki/index`）；`--workspace <path>`（ADR-067，与位置 source 及 `--subdir/--out/--index` 互斥，冲突 exit 2）开启 workspace 模式：`search` 跨成员聚合（hit 带 `member`）、`coverage` 返回聚合 JSON（无可聚合成员 `isError`）、`read` 必带 `member` 且按成员索引 chunks+`<out>/` 白名单（仍拒绝绝对路径/`..`/`.moonwiki/**`/`.git/**`/未知成员/未索引路径）；单仓模式行为不变；仅本地源，未知/model/token/proxy 标志 exit 2；stdout 仅协议响应逐行 flush、诊断 stderr、EOF exit 0；`initialize` 协商 `2024-11-05`/`2025-03-26`/`2025-06-18`、通知不回包、`ping`/`tools/list`/`tools/call`、无批量；工具 `search`（与 `mw search --json` `hit_details` 一致，收窄走源重建、外层 manifest `complete=false` 标 partial）、`read`（仅索引源码或 `<out>/` 下 `.md`/`.json`，默认 120/上限 400 行，拒绝逃逸/内部 state；realpath 规范化包含性拒绝 symlink/junction/前缀兄弟逃逸，2 MiB 上限在解码前有界读）、`coverage`（`<out>/coverage.json` 摘要）；失败 `result.isError=true`；只读、零模型/网络/写文件/缓存。客户端示例：`{"mcpServers":{"moonwiki":{"command":"mw","args":["mcp"]}}}`（先运行 `mw generate` 或 `mw index rebuild`）；workspace 模式示例：`mw mcp --workspace ./workspace`。
- 退出码：0 成功；2 参数/配置（scope all 缺 allow、changed 缺 state、绝对 out 与 relative 冲突、embed、markdown 退役、旧协议人工修改未 --force、计划期页面路径 slug 归一化冲突、remote 缺 base/无 commit、非法阈值、max-cost 缺价格表、doctor blocking、mcp 未知标志/远程源/非法目录、mcp --workspace 与 source/--subdir/--out/--index 冲突、init --ci 未知模板、非法 `--structure-coverage`、workspace 清单重复 id/path/越界/绝对/远程/坏 TOML/缺必需键/空清单、workspace search --limit 非法、workspace coverage 无可聚合成员、不支持的非 HTTPS 远程源协议/非法 `--source-username`）；3 仓库访问（含本地 git 失败/未提交 HEAD）；4 仓库限制或显式范围/页数收缩未 `--allow-partial`（auto 收缩与 dry-run 不返回 4）；5 预算耗尽保留部分；6 严格校验失败（含 validate 人工编辑/pending）；7 模型失败/全扣留（非 Git 本地与 git 源错误不再 7）；8 内部错误（锁/取消/状态损坏/恢复 `FullRebuildRequired` fail-closed）。产物发布失败时 `--json` 的 `run_finished.exit_status` 报实际非零退出码。

## 4. 产物与状态布局

- 布局：`wiki/`（SUMMARY、overview/architecture/layers/flows/api/modules、厚包子页、index/other-modules/、coverage.md/json、report.json、`--single-file` wiki.md）；`.moonwiki/`（state.json schema v1：prompt_version=`page-json@1+citation-render@1+structure@2`、citation_policy、commit_reason、逐页 fingerprint、generator/slot_schema_version、可选 `single_file`（仅 true 时写出）；plan.json 仅 `--planning llm`；scope.json；ir/；index/chunks+manifest+bm25；txn/ 运行期）。建议提交 wiki/、state.json、ir/（可选 plan/index）；pricing.toml/临时文件不提交。公开/内部产物与 schema v1 契约见 [artifact-contracts.md](artifact-contracts.md)（ADR-070）；`--structure-coverage complete` 可补 `architecture/repository`/`flows/repository` 等合成页（默认 legacy，ADR-072）。
- 旧协议 state：token 不同且无人工修改→告警+全量重生成；有人工修改未 `--force`→exit 2（0 调用、内容/旧 state 保留）；`--force` 后按新协议重写。旧扁平 `wiki/*.md` 只 warning+`legacy_layout_detected`，不删除/迁移；`--structure-coverage complete` 新增/缺失合成页走 explicit 重生成，切回 legacy 时旧合成页列 orphan 且保留文件，人工编辑保护与 `--force` 沿用（ADR-072）。
## 5. 反馈与排障

- 反馈：stderr 状态行（`--no-progress` 关），启动行含 `timeout_ms`/`connect_timeout_ms`/`profile=<id>[slow|unverified]`；慢模型或 timeout <300000ms 启动前告警；连续 3 次同类本地失败且无成功页触发运行级熔断并聚合告警一次；`--concurrency >1` 失败原因记 `worker-*` 计入 `unknown_*`；`--json` stdout NDJSON（ts/seq，`model.attempt.start/attempt`）；完成摘要与告警 stderr 一次；敏感扫描仅聚合数。
- 恢复/排障：`update` 保留人工修改并标 needs_review/pending_regeneration，validate exit 6 提示 `mw update --force`；异常用 `validate --strict`/`doctor`/`index rebuild`；发布事务 staging+journal+backup+temp/fsync/rename，崩溃按 journal 前滚/恢复（`done` 写失败按 `CleanupDeferred` 提交成功；`FullRebuildRequired` 时 fail-closed exit 8 并保留 state/journal 现场）；锁占用先确认无并发 `mw`；损坏/未来 major state 停止并提示重建路径。

## 6. 发布流程（维护者）

- 单一版本：`moon.mod version` == `src/cli/commands.mbt` 的 `CLI_VERSION`（gate 检查）；最新已发布 `v0.3.2`（2026-12-30，Release run 52766324709 attempt 1 三平台归档+SHA256SUMS：macOS `0f9db08a...26dd`、Windows `c58809f4...ad4e`、Linux `f6685023...f75b`；mooncakes `@0.3.2` 安装验证 `moonwiki 0.3.2`；Homebrew tap/Scoop bucket 未随本次更新（待显式授权）；Winget 不提交见 ADR-063）；上一版 `v0.3.1`（2026-12-27，Release run 52122297547 attempt 4；macOS `f3277ba1...87888`、Windows `5d5995d1...6837`、Linux `4f9dcac9...02f7`）；更早 `v0.3.0`（2026-12-26，run 51899668664）与发布记录见 Git 历史与 ADR。版本系列口径按 ADR-041。
- 步骤：门禁全绿+工作树干净 → 更新版本 → `moon run scripts/release.mbtx -- all`（本地构建/归档/校验，产物 `_build/release/dist/mw-<ver>-<os>-<arch>.zip|tar.gz`+`SHA256SUMS`）→ 推 tag `v<version>`（release.yml 三平台 build+verify、合并 SHA256SUMS `--expect 3` 并自动 `gh release create/upload --clobber`；手动 workflow_dispatch 只上传 artifact）→ mooncakes：`moon publish --dry-run` 后 `moon publish`（需用户授权）。
- 约束：POSIX 归档 `chmod +x`；Windows runner 已装 MoonBit 时跳过安装；不做签名/notarization、不声明 bit-for-bit 可复现；macOS Intel 不提供；release.mbtx 子命令 build/verify/checksums/all/version/self-test。未验证边界见 project-status.md。
- macOS runner 容量：GitHub hosted macOS arm64 队列容量紧张，`macos-latest`/`macos-26`/`macos-15` 可能在排队约 15 分钟后以 `The job was not acquired by Runner` 取消 job（拿到 runner 后 gate 约 1m44s，与 Linux/Windows 相当）。缓解：同 ref 取消旧 run；`ci-retry.yml` 仅在全部失败 job 均为未分配 runner（0 steps + annotation）时自动 `gh run rerun --failed`（最多 5 次），普通失败不重试；本地可 `moon run scripts/watch_run.mbtx -- <run-id|tag|latest> --repo hnlyxiaobing/moonwiki`。彻底解决需 self-hosted/第三方 Apple Silicon runner。

## 7. CI 集成（GitHub Actions / GitLab CI）

- 生成：`mw init --ci github`（`.github/workflows/moonwiki-validate.yml`）、`gitlab`（`.gitlab-ci.yml`）写离线校验模板；`github-refresh`（`.github/workflows/moonwiki-update.yml`）、`gitlab-refresh`（`.gitlab/ci/moonwiki-update.yml`，需根 `.gitlab-ci.yml` 以 `include: - local:` 引入）写 opt-in 刷新模板；幂等不覆盖已有文件并报告 skipped；模板内嵌并按 `CLI_VERSION` 渲染 `v<version>`、`mw-<version>-linux-x86_64.tar.gz`、`SHA256SUMS`（升级版本后重跑跟随）。
- 校验模板（零 secrets/零模型/仅下载 Release 资产）：PR/push 或 MR/push 触发，`contents: read`（GitHub）或 `buildpack-deps:bookworm`（GitLab，需 git/curl/sha256sum/tar 或等价镜像），`sha256sum -c SHA256SUMS --ignore-missing` 校验并解压 `mw` 入 PATH，运行 `mw --version` 与 `mw validate --strict --out wiki`。
- 刷新模板（opt-in，耗模型 token）：schedule 触发，以显式 `--provider/--model/--base-url` 占位值（需替换；仓库 `.moonwiki.toml` 禁止存这些键）与 `--token-env MOONWIKI_TOKEN` 调用 `mw update .`；GitHub 设 secret `MOONWIKI_TOKEN` 并授 `contents: write`，GitLab 设 protected/masked variable `MOONWIKI_TOKEN` 并启用 “Allow Git push requests to the repository using CI/CD job token”（或用 `write_repository` masked access token 替换 `CI_JOB_TOKEN`）；提交者 `moonwiki-bot`，提交 `wiki/`、`.moonwiki/state.json` 与 `.moonwiki/ir/`，带 `[skip ci]` 防循环；GitLab job token 只写入临时 700 `GIT_ASKPASS`（trap 清理）并以 `GIT_TERMINAL_PROMPT=0`、`credential.helper=` 推送，不进入 URL/argv/`.git/config`（ADR-078）。
- 边界：模板无字面凭据（`sk-`）且 token 只以变量名传递、不进 URL/argv；模板经 release CLI 本地四模式生成/幂等/无凭据校验已验证，但未实际运行远程 CI 或下载 Release 资产（实际 GitHub/GitLab 运行与镜像/权限配置 `unverified`）；仅 SHA256SUMS 校验，无签名/供应链机制。
