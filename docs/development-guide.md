# MoonWiki 开发指南

日常入口先读 [AGENTS.md](../AGENTS.md)；本文只列命令、测试与坑位。

## 命令与门禁

- MoonBit `0.1.20261207+`；`preferred_target = native`；产品入口仅 `src/mw`（`src/cli` 是库包）。
- Windows worker/同步 HTTP 桥本机回归（仅 127.0.0.1 mock，无外网）：先 `moon build --target native src/mw`，再 `moon run scripts/worker_windows_regression.mbtx -- <mw.exe 绝对路径> <全新 work-root>`；验证真实 `mw` 父进程 + 多 `mw __worker` 子进程并发、继承凭据、report/state/wiki 与串行一致。
- 快速迭代：`moon check --deny-warn`、`moon test -p <pkg>`。交付前唯一完整门禁：
  ```bash
  moon run scripts/gate.mbtx                  # 可加 --json；Windows 先设独立外部 TEMP
  moon run scripts/gate.mbtx --coverage-max N # 可选 uncovered 上限棘轮
  ```
  门禁顺序：版本同步（`moon.mod.version`==`src/cli/commands.mbt` 的 `CLI_VERSION`）→ `moon fmt --check`（必须项目级、不带路径）→ `moon check --deny-warn` → `moon test` → `scripts/audit_deps.mbtx --root .` 与 `--self-test` → `scripts/retest_021.mbtx --self-test` → `moon run src/eval --mode bench` → 可选覆盖率。CI 只额外做 native build 验证。
- Windows 全仓测试/门禁前设独立外部 TEMP（勿放仓库 `_build`）：`$env:TEMP = Join-Path $env:LOCALAPPDATA "Temp/mw-gate"; $env:TMP = $env:TEMP; New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null`。不要并发 `moon`（`_build` 锁）；`moon test --target native` 可复验 native。
- 其他离线工具：`moon run scripts/audit_deps.mbtx --self-test`、`moon run src/eval --mode generator-ab`、`--mode deterministic-shadow --fixture <path>`、`--mode perf --fixture <path>`、`moon bench -p benchmarks --release`。

## 测试规范

- 分层：L0 core 纯函数/契约；L1 离线集成（Fake/Recording/Replay）；L2 真实 provider/网络（需授权）；L3 质量评测；L4 故障/安全矩阵。开发期只写/跑 L0/L1；真实运行需授权+预算并用 `scripts/record_model_run.mbtx -- <run-dir> --label <label> [flags] --append benchmarks/real_model_runs.jsonl` 追加记录（schema 见 `benchmarks/real_model_runs.schema.json`；不记凭据、只追加）。
- 新行为必须有回归测试；修 bug 先补失败用例；不得删测试/放宽断言/改期望来变绿。
- PageJson 夹具满足页面契约：必需章节与顺序、字数与逐章下限、Architecture/Flow/Module 带证据图（Architecture `架构概览` 需系统图）、默认 5 不同来源（小作用域按可用源数缩放）、源码占比默认 60%；`scripts/testdata/citation_acceptance/` 与 `src/cli/generator_compat_test.mbt` 保持通过；L4 离线基准输出逐字节确定。
- 真实 CLI 省略 `--model/--provider` 会读取用户级配置并可能联网；离线 CLI 验证用 `--generator deterministic` 或 Fake 接缝。

## 工程坑位

- 同步 provider/HTTP/模型缓存桥不得在 `async` 上下文调用（Windows fail-fast `0xc0000409`）；相关测试只用普通 `test`/`fn`，adapter 用私有 transport seam 注入 fake。
- ADR-037 超时/熔断回归：本地 deadline 超时编码为 `retryable_timeout|0|0|request timed out after <ms> ms` 或 `connection timed out after <ms> ms`，app 层不会原样重试；连续 3 次同类基础设施失败且无成功模型页时熔断。相关测试在 `src/platform/local/network_config_test.mbt`、`http_wbtest.mbt`、`src/app/usecases/resilience_test.mbt`、`src/cli/timeout_test.mbt`；启动行应含 `timeout_ms`/`connect_timeout_ms`/`profile=`。
- MoonBit 含中文/非 BMP 字符串用切片拼接，不用 `String::at(...).to_string()`。
- Windows 测试 fail-fast 可能弹 WER：可临时设 `HKCU\Software\Microsoft\Windows\Windows Error Reporting\DontShowUI=1`，调试后删除。
- CI 用官方 `cli.moonbitlang.com` 安装脚本；Windows runner 已装 MoonBit 时跳过安装。POSIX release 归档需 `chmod +x`。`.qoder/**` 是外部工具产物（根 `.moonwiki.toml` 已 exclude），不读不改不提交。
- 提交（如要求）：`git add <具体文件> && git commit --only -- <具体文件>`，禁 `git add -A`/历史改写，不带无关脏文件。
- 精简方式：最小范围改动；读相关代码/测试/`.mbti`，不通读全套文档；文档默认只改相关的一个文件（`product-spec.md`/`system-architecture.md` 的规范级变更按受控基线 ADR-021 规则），其余重大不可逆决策在 `docs/decisions.md` 追加一行；局部改动自审，契约/安全/发布/跨包大改再独立评审。
