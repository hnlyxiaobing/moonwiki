---
kind: build_system
name: MoonBit 构建与发布管线：moon.mod + MoonBit 脚本驱动的 CI/Release
category: build_system
scope:
    - '**'
source_files:
    - moon.mod
    - .github/workflows/ci.yml
    - .github/workflows/release.yml
    - scripts/gate.mbtx
    - scripts/audit_deps.mbtx
    - scripts/release.mbtx
    - src/cli/commands.mbt
---

## 1. 使用的系统 / 工具

- **包管理与编译**：MoonBit 官方 CLI `moon`，模块清单为根目录 `moon.mod`（`name = "hnlyxiaobing/moonwiki"`，`version = "0.1.4"`，`preferred_target = "native"`）。所有源码、benchmarks、scripts 都通过同一个 `moon.mod` 编排。
- **质量门禁与发布脚本**：全部用 MoonBit 自身编写（`.mbtx`），通过 `moon run scripts/*.mbtx` 执行，而不是 Makefile / shell 脚本。核心三个脚本：
  - `scripts/gate.mbtx` — 统一质量门禁（fmt/check/test/依赖审计/覆盖率 ratchet）。
  - `scripts/audit_deps.mbtx` — 依赖方向审计（zone 规则引擎）。
  - `scripts/release.mbtx` — 跨平台 release 打包、归档、SHA256SUMS 生成与 clean-environment 验证。
- **CI**：GitHub Actions，位于 `.github/workflows/ci.yml` 和 `.github/workflows/release.yml`。
- **产物目录约定**：构建产物统一落在 `_build/`；release 产物在 `_build/release/dist/`。

## 2. 关键文件

| 文件 | 作用 |
|---|---|
| `moon.mod` | 模块名、版本、`preferred_target = native`、license/repository 元数据 |
| `.github/workflows/ci.yml` | PR/push main 的 baseline CI：安装固定版 MoonBit → `gate` → 依赖审计 self-test → `moon build --target native` |
| `.github/workflows/release.yml` | tag v* 或手动触发的 Release：三矩阵 (linux-x86_64, windows-x86_64, macos-arm64) 构建 → 上传 artifact → assemble job 汇总 SHA256SUMS |
| `scripts/gate.mbtx` | 单一质量门禁入口，被 G1/G3/CI 复用 |
| `scripts/audit_deps.mbtx` | 依赖方向审计，含 `--self-test` 用例集 |
| `scripts/release.mbtx` | 子命令 `build / verify / checksums / all / version / self-test` |
| `src/cli/commands.mbt` | 定义 `CLI_VERSION`，由 gate 校验其与 `moon.mod` 同步 |
| `docs/m2-release-build.md` | 记录 macOS x86_64 不可构建的已知偏差 |

## 3. 架构与约定

### 3.1 版本单点与双向校验
- `moon.mod` 中的 `version` 是唯一的版本来源。
- `scripts/gate.mbtx::check_version_sync` 读取 `moon.mod` 与 `src/cli/commands.mbt` 中的 `const CLI_VERSION : String = ...`，两者必须相等，否则门禁失败。
- `scripts/release.mbtx::release_version_from_mod` 从 `moon.mod` 解析版本号；`cmd_build` 调用二进制 `mw version` 并断言输出形如 `moonwiki <version>`，与 `moon.mod` 再次交叉校验。
- Release workflow 在打 tag 时额外执行 `moon run scripts/release.mbtx -- version`，要求 `v${version} == $GITHUB_REF_NAME`。

### 3.2 质量门禁流水线（gate）
`scripts/gate.mbtx` 按顺序执行：
1. `version sync`（moon.mod ↔ CLI_VERSION）
2. `moon fmt --check`
3. `moon check --deny-warn`（警告即错误）
4. `moon test`
5. `moon run scripts/audit_deps.mbtx --root .`
6. 可选 `moon coverage analyze` ratchet（`--coverage-max N`）

支持 `--json` 输出机器可读报告（`{"tool":"gate","gate":"PASS/FAIL","steps":[...]}`），便于 CI 消费。步骤以 `[PASS]/[FAIL]` 前缀打印，失败时只打印最后 30 行 stdout/stderr，不 panic。

### 3.3 依赖方向审计（zone 规则）
`scripts/audit_deps.mbtx` 定义 zone 枚举 `Core / App / Cli / ApiRoot / ApiSpi / Platform / Eval / Unknown`，并通过 `reason_for` 强制分层：
- `core` 只能依赖 `core`。
- `api/spi` 只能依赖 `core/model` + stdlib。
- `app` 可依赖 `core`、其他 `app`、`api/spi`。
- `cli` 只能通过 `api(root)` 或 `api/spi` 访问外部。
- `api(root)` 不得依赖 `cli` / `eval`。
- `platform` 实现 spi，不得依赖 `app` / `cli` / `api(root)`。
- `eval` 独立开发工具，不受产品闭包规则约束。

证据源优先级：首选 `moon tree --package --target native --json`；若不可用则回退到对每个 `moon.pkg` 的 import block 的确定性扫描（`parse_imports`，带注释/字符串状态机），绝不使用松散正则。

### 3.4 发布流水线（release）
`scripts/release.mbtx` 子命令：
- `-- build [--os OS] [--arch ARCH] [--dist DIR]`：`moon build --target native --release --output-json src/cli`，从 JSON 输出中解析出 native artifact 路径（匹配 `package` 后缀 `/src/cli` 且 `target_backend == "native"`），重命名为 `mw.exe`（Windows）/ `mw`（POSIX），`chmod +x`，再 `tar` 归档为 `mw-<version>-<os>-<arch>.zip`（Windows）或 `.tar.gz`（POSIX）。
- `-- verify --archive <path> [--sha256sums <path>] [--keep-temp]`：校验 SHA256SUMS → 解压 → 运行 `generate --dry-run --json` 并检查 `run_finished` 事件中的 `exit_status` 与 `plan_total >= 1`，同时断言 fixture 工作树未被写入。
- `-- checksums --dist DIR [--expect N]`：对 dist 下归档生成标准 `SHA256SUMS`（`hash  filename` 格式），并用 `certutil`（Windows）/ `sha256sum` 或 `shasum -a 256`（POSIX）计算摘要。
- `-- all`：遍历支持的 os/arch 矩阵构建 + 归档 + 校验。
- `-- version`：输出 `moon.mod` 版本。
- `-- self-test`：内置 fixture 自测。

OS/arch 归一化：`windows/win/win32/win64 → windows`，`macos/mac/darwin/osx → macos`，`linux/gnu → linux`；`x86_64/x64/amd64/x86-64 → x86_64`，`arm64/aarch64/arm64e → arm64`。脚本显式拒绝 cross-compile：`resolve_build_target` 比较 `--os/--arch` 与 host 探测结果（`uname -s` / `uname -m` 或 Windows `PROCESSOR_ARCHITECTURE`），不一致即报错。

### 3.5 CI 行为
- `ci.yml` 固定 `MOON_VERSION = "0.1.20261207"`，Linux/macOS 先尝试安装该版本，CDN 不可用时降级到 `latest` 并 `::warning`；Windows 直接装 `latest`（因为 pinned 历史构建常返回 403，且 Windows 上已预装 toolchain 会导致覆盖失败）。
- 安装后执行 `moon version --all` 打印实际版本，版本漂移仅告警不阻断。
- 三矩阵 `ubuntu-latest / macos-latest / windows-latest` 均执行 `moon run scripts/gate.mbtx`、`moon run scripts/audit_deps.mbtx --self-test`、`moon build --target native`。
- `release.yml` 矩阵限定为 `linux-x86_64 / windows-x86_64 / macos-arm64`；macOS x86_64 因官方 toolchain 报 `Unsupported platform: Darwin x86_64` 而排除，偏差记录于 `docs/m4-delivery.md`。
- Release 触发条件为 `push: tags: ["v*"]` 或 `workflow_dispatch`；不自动创建 GitHub Release，仅上传 artifact（`mw-<os>-<arch>` 与 `mw-release`），人工附加到 release。
- 两个 workflow 均声明 `permissions: contents: read`，无 secret 需求。

## 4. 约定与约束（描述性 + 经代码/文档证实的规则）

- **版本同步规则**：`moon.mod` 的 `version` 必须等于 `src/cli/commands.mbt` 中的 `CLI_VERSION`，由 `scripts/gate.mbtx::check_version_sync` 在每次门禁中强制执行，违反即 `[FAIL] version sync` 并退出非零。
- **警告即错误**：门禁调用 `moon check --deny-warn`，任何 warning 都会导致门禁失败。
- **依赖分层规则**：`scripts/audit_deps.mbtx::reason_for` 定义的 zone 依赖图是硬性约束；任一 `VIOLATION:` 输出即让门禁失败。`api/spi` 仅允许依赖 `core/model`（由 `is_core_model` 判定），`cli` 必须经过 `api`，`platform` 不得反向依赖 `app/cli/api(root)`。
- **Coverage ratchet 规则**：当传入 `--coverage-max N` 时，`moon coverage analyze` 输出的 `Total:` 未覆盖行数超过 N 即失败；默认不启用（跳过）。
- **Release 标签与版本一致性**：`release.yml` 在 `refs/tags/*` 触发时执行 `moon run scripts/release.mbtx -- version`，要求 `v${version} == $GITHUB_REF_NAME`，否则 `::error` 并 exit 1。
- **Release 产物命名约定**：Windows 用 `.zip`，POSIX 用 `.tar.gz`；归档内二进制名为 `mw.exe` / `mw`；SHA256SUMS 使用 `hash  filename` 双空格格式，可用 `sha256sum -c` 验证。
- **禁止 cross-compile**：`scripts/release.mbtx::resolve_build_target` 显式拒绝 `--os/--arch` 与 host 不一致，因为脚本只做 native 构建。
- **离线 / 无 secret 保证**：`ci.yml` 与 `release.yml` 的注释明确说明 L0/L1 baseline 不接触模型/嵌入 API 与凭证，唯一网络访问是 MoonBit toolchain 安装与 GitHub artifact 服务；release 脚本也不调用任何外部 API。
- **测试夹具位置**：`scripts/testdata/audit_deps/<fixture>/moon.mod` 用于审计脚本的 `--self-test`，包含 `legal_core`、`core_imports_app`、`app_imports_provider`、`cli_bypasses_api`、`product_imports_eval`、`malformed_pkg`、`unknown_zone` 等用例。
- **构建目标**：`moon.mod` 中 `preferred_target = "native"`，CI 与 release 均使用 `moon build --target native`（release 额外加 `--release --output-json`）。
- **产物目录**：release 脚本将归档与 SHA256SUMS 写入 `_build/release/dist`，CI 也据此上传 artifact。
