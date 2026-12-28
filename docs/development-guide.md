# MoonWiki 开发指南

日常入口先读 [AGENTS.md](../AGENTS.md)；本文只列命令、测试与坑位。

## 命令与门禁

- MoonBit `0.1.20261207+`（本机验证 moon 0.1.20261218 / moonc 1.0.0-rc3+59b6157b9）；`preferred_target = native`；产品入口仅 `src/mw`（`src/cli` 是库包）。
- 最小可运行示例（离线零模型）：[examples/quickstart/README.md](../examples/quickstart/README.md)（deterministic generate → validate --strict → search --json → index rebuild）。
- Windows worker/同步 HTTP 桥本机回归（仅 127.0.0.1 mock，无外网）：先 `moon build --target native src/mw`，再 `moon run scripts/worker_windows_regression.mbtx -- <mw.exe 绝对路径> <全新 work-root>`；验证真实 `mw` 父进程 + 多 `mw __worker` 子进程并发、继承凭据、report/state/wiki 与串行一致。
- 快速迭代：`moon check --deny-warn`、`moon test -p <pkg>`；需要一次跑完“版本/格式/警告/受影响测试/依赖审计/L4”时用 `moon run scripts/gate.mbtx --quick`（只跳过可选覆盖率；测试按变更的 `src/**` 包及其反向依赖闭包裁剪，闭包来自 `moon tree`；契约/工具/夹具变更自动回退全量测试；输出 `[QUICK]`，**不是发布门禁**）。交付前唯一完整门禁：
  ```bash
  moon run scripts/gate.mbtx                  # 可加 --json；Windows 先设独立外部 TEMP
  moon run scripts/gate.mbtx --coverage-max N # 可选 uncovered 上限棘轮
  ```
  门禁顺序：版本同步（`moon.mod.version`==`src/cli/commands.mbt` 的 `CLI_VERSION`）→ gate 自测（纯函数）→ `scripts/check_assets.mbtx --self-test` 与 `--root .`（docs 同步/fixture 行号校验和/qrels 排除/unicode 码元切片 lint）→ `moon fmt --check`（必须项目级、不带路径）→ `moon check --deny-warn` → `moon test` → `scripts/audit_deps.mbtx --root .` 与 `--self-test` → `scripts/retest_021.mbtx --self-test` → `scripts/watch_run.mbtx --self-test` → `moon run src/eval --mode bench` → 可选覆盖率。CI 只额外做 native build 验证。每次运行会打印 `[SUMMARY]` 分步耗时，`--json` 的每个 step 也带 `duration_ms`，便于定位慢步骤。完整门禁默认要求工作区干净（dirty 时直接 exit 1）；确有需要显式加 `--allow-dirty`，`--quick` 仍只告警。
- Windows 全仓测试/门禁前设独立外部 TEMP（勿放仓库 `_build`）：`$env:TEMP = Join-Path $env:LOCALAPPDATA "Temp/mw-gate"; $env:TMP = $env:TEMP; New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null`。不要并发 `moon`（`_build` 锁）；`moon test --target native` 可复验 native。
- 长等待要并行：真实模型复测/CI 轮询尽量放后台或改用一次长等待（如 `gh run watch` 或 `moon run scripts/watch_run.mbtx -- <run-id|tag|latest> --repo hnlyxiaobing/moonwiki`，后者只在 hosted runner 未分配导致取消时自动 `gh run rerun --failed`），前台同时做离线改造；不要用多段 `Start-Sleep` 反复阻塞会话。长命令前先预检参数、JSON 形状与夹具路径；独立的读/搜/查合并成批处理，减少工具往返。真实模型多臂是否并行仍受授权、预算与 G-MODEL 约束，不得为提速绕过 reserve/settle。
- 其他离线工具：`moon run scripts/audit_deps.mbtx --self-test`、`moon run scripts/gate.mbtx --self-test`、`moon run scripts/check_assets.mbtx --self-test`、`moon run scripts/check_assets.mbtx --root .`、`moon run scripts/watch_run.mbtx --self-test`、`moon run src/eval --mode generator-ab`、`--mode deterministic-shadow --fixture <path>`、`--mode perf --fixture <path>`、`--mode bm25-qrels --strict-qrels`（默认对 digest 不匹配告警，strict 时 exit 1）、`moon bench -p benchmarks --release`。
- VS Code 扩展打包（离线、零 npm 依赖，ADR-074）：`node packaging/package_vsix.js --self-test`；`node packaging/package_vsix.js`（或 `cd editors/vscode && npm run package`）输出 `packaging/dist/moonwiki-<ver>.vsix`；真实 VS Code/类 VS Code 编辑器安装可用 `code --install-extension <vsix>` 或扩展视图 Install from VSIX；验证建议使用隔离 `--extensions-dir`/`--user-data-dir`；`packaging/dist/` 与 `*.vsix` 已 gitignore，不提交产物。
- MCP 真实 stdio 符合性（离线、零模型，ADR-065/073）：`moon build --target native src/mw`；`moon run --target native scripts/mcp_stdio_check.mbtx -- <mw.exe 绝对路径> <全新临时工作根>`（普通终端也可 `moon run scripts/mcp_stdio_check.mbtx -- ...`）。脚本自建小型本地夹具并调用真实 `mw generate ... --generator deterministic --planning deterministic --lang en --source-links none --out wiki --no-cache` 生成 `wiki/` 与 `.moonwiki/index`，经真实 stdin/stdout 管道覆盖 initialize 协商、notifications/initialized 无回包、ping、tools/list 三工具 schema、search（命中/空查询/limit 边界/无命中）、read（索引源码、wiki `.md`/`.json`、越界/绝对/反斜杠/`.moonwiki`/`.git`/未索引拒绝、realpath symlink/junction/前缀兄弟拒绝、2 MiB 有界读）、coverage、多行 JSON-RPC、CRLF、空行、EOF 无换行、1 MiB 超长行与非法 UTF-8 固定错误；断言 stdout 每行合法协议 JSON、stderr 仅诊断（正常为空）、exit 0、运行前后 `wiki/`/`.moonwiki/`/源码/清单文件集合与 SHA-256 零变化，并含 `mw mcp --workspace` 的 search/coverage/read(member) 冒烟；回归见 `src/cli/mcp_wbtest.mbt`/`mcp_test.mbt`/`workspace_wbtest.mbt`/`mcp_security_wbtest.mbt`。
- M4 离线验收矩阵（离线、零模型）：`moon build --release --target native src/mw` 后运行 `moon run scripts/m4_offline_matrix.mbtx -- <mw.exe 绝对路径> <全新临时工作根>`；脚本自建 npm/Cargo/Go/pyproject/Gradle/MoonBit 多语言 monorepo 夹具，覆盖 deterministic generate → `validate --strict` → 模板/契约/frontmatter/链接/Mermaid/引用审计与 coverage/report/scope 产物、范围收缩与 `--single-file`、重复运行快照字节一致、`update --dry-run` 零写入与真实增量（含跨包依赖闭包 ui/web）一致、人工修改保留/`pending_regeneration`/`--force`、`--scope changed` state 门禁、无 state 全量重建提示、`index rebuild` 字节确定性、`search --json` `hit_details` 含 additive `symbol` 且索引不变、损坏预构建回退内存并告警；对应回归在 `src/cli/m4_offline_matrix_test.mbt` 与 `src/core/graph/dependency_test.mbt`（多语言依赖边）。

## 测试规范

- 分层：L0 core 纯函数/契约；L1 离线集成（Fake/Recording/Replay）；L2 真实 provider/网络（需授权）；L3 质量评测；L4 故障/安全矩阵。开发期只写/跑 L0/L1；真实运行需授权+预算并用 `scripts/record_model_run.mbtx -- <run-dir> --label <label> [flags] --append benchmarks/real_model_runs.jsonl` 追加记录（schema 见 `benchmarks/real_model_runs.schema.json`；不记凭据、只追加）。
- 新行为必须有回归测试；修 bug 先补失败用例；不得删测试/放宽断言/改期望来变绿。
- PageJson 夹具满足页面契约：必需章节与顺序、字数与逐章下限、Architecture/Flow/Module 带证据图（Architecture `架构概览` 需系统图）、默认 5 不同来源（小作用域按可用源数缩放）、源码占比默认 60%；`scripts/testdata/citation_acceptance/` 与 `src/cli/generator_compat_test.mbt` 保持通过；`scripts/testdata/` 各类夹具职责见该目录 README（audit_deps/citation_acceptance/l4_benchmark），不提交生成的 `_build/` 残留；L4 离线基准输出逐字节确定。
- 真实 CLI 省略 `--model/--provider` 会读取用户级配置并可能联网；离线 CLI 验证用 `--generator deterministic` 或 Fake 接缝。

## 工程坑位

- 同步 provider/HTTP/模型缓存桥不得在 `async` 上下文调用（Windows fail-fast `0xc0000409`）；相关测试只用普通 `test`/`fn`，adapter 用私有 transport seam 注入 fake。
- ADR-037 超时/熔断回归：本地 deadline 超时编码为 `retryable_timeout|0|0|request timed out after <ms> ms` 或 `connection timed out after <ms> ms`，app 层不会原样重试；连续 3 次同类基础设施失败且无成功模型页时熔断。相关测试在 `src/platform/local/network_config_test.mbt`、`http_wbtest.mbt`、`src/app/usecases/resilience_test.mbt`、`src/cli/timeout_test.mbt`；启动行应含 `timeout_ms`/`connect_timeout_ms`/`profile=`。
- MoonBit 含中文/非 BMP 字符串用切片拼接，不用 `String::at(...).to_string()`。
- Windows 测试 fail-fast 可能弹 WER：可临时设 `HKCU\Software\Microsoft\Windows\Windows Error Reporting\DontShowUI=1`，调试后删除。
- CI 用官方 `cli.moonbitlang.com` 安装脚本；Windows runner 已装 MoonBit 时跳过安装。POSIX release 归档需 `chmod +x`。`.qoder/**` 是外部工具产物（根 `.moonwiki.toml` 已 exclude），不读不改不提交。
- 提交（如要求）：`git add <具体文件> && git commit --only -- <具体文件>`，禁 `git add -A`/历史改写，不带无关脏文件。
- 精简方式：最小范围改动；读相关代码/测试/`.mbti`，不通读全套文档；文档默认只改相关的一个文件（`product-spec.md`/`system-architecture.md` 的规范级变更按受控基线 ADR-021 规则），其余重大不可逆决策在 `docs/decisions.md` 追加一行；局部改动自审，契约/安全/发布/跨包大改再独立评审。
- 记忆纪律：会话记忆只放临时事实/环境备注；任何“待修复/待决策/已知缺陷”必须在当次落到 `docs/project-status.md`、ADR 或回归测试，不得只留在 `MEMORY.md` 里（例：Ark 探测的 `temperature: 0` 兼容性备注必须转成跟踪项）。
