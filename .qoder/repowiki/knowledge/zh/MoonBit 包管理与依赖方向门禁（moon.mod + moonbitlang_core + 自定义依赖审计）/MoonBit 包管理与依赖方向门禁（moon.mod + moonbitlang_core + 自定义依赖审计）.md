---
kind: dependency_management
name: MoonBit 包管理与依赖方向门禁（moon.mod + moonbitlang/core + 自定义依赖审计）
category: dependency_management
scope:
    - '**'
source_files:
    - moon.mod
    - .github/workflows/ci.yml
    - scripts/gate.mbtx
    - scripts/audit_deps.mbtx
    - src/cli/commands.mbt
---

## 1. 使用的系统/方法

仓库使用 **MoonBit** 作为唯一的语言与包管理工具，通过根目录的 `moon.mod` 声明包元数据，并通过 `preferred_target = "native"` 指定默认构建目标。第三方依赖全部来自 MoonBit 官方标准库 `moonbitlang/core/*`，没有 `go.mod`、`package.json`、`vendor/`、私有 registry 或 lockfile。

依赖解析由 `moon build` / `moon tree` 驱动；仓库没有手写 vendoring，也没有 `MOONBIT_INSTALL_VERSION` 之外的任何私有源配置。CI 中通过环境变量 `MOON_VERSION: "0.1.20261207"` 固定工具链版本，安装脚本失败时回退到 `latest` 并输出 warning。

## 2. 关键文件

- `moon.mod`：包名 `hnlyxiaobing/moonwiki`、版本 `0.1.4`、`preferred_target = "native"`、repository/license/readme 等元数据。
- `.github/workflows/ci.yml`：在 ubuntu/macOS/windows 三平台安装固定版本的 MoonBit CLI，执行 `scripts/gate.mbtx`、`scripts/audit_deps.mbtx --self-test` 以及 `moon build --target native`。
- `scripts/gate.mbtx`：统一的门禁入口，依次执行 version sync → `moon fmt --check` → `moon check --deny-warn` → `moon test` → dependency audit → 可选 coverage ratchet。
- `scripts/audit_deps.mbtx`：依赖方向审计脚本，定义 Core/App/Cli/ApiRoot/ApiSpi/Platform/Eval/Unknown 八个 Zone，并通过 `moon tree --package --target native --json` 或 fallback 的 `moon.pkg import` 扫描构建依赖图。
- `src/cli/commands.mbt`：包含 `const CLI_VERSION : String = ...`，与 `moon.mod` 中的 `version` 必须保持一致。

## 3. 架构与约定

### 3.1 依赖来源
所有外部依赖都是 `moonbitlang/core/*` 下的标准库模块，以 `import { "moonbitlang/core/..." @alias }` 形式引入（见 `gate.mbtx`、`audit_deps.mbtx`）。`moon.mod` 中没有显式 `dependencies` 段，因此不存在可升级的第三方包清单——依赖即工具链自带的 `core`。

### 3.2 内部包的 Zone 分层约束
`audit_deps.mbtx` 把源码树按路径分类为 Zone，并强制执行以下单向依赖规则（`reason_for`）：
- `Core` 只能依赖 `Core`。
- `ApiSpi` 只能依赖 `Core/model` 和标准库。
- `App` 只能依赖 `Core`、其他 `App` 包和 `ApiSpi`。
- `Cli` 只能通过 `ApiRoot` 或 `ApiSpi` 访问 API，不能直接依赖 Platform/eval。
- `ApiRoot` 是装配根，不能依赖 `Cli` 或 `Eval`。
- `Platform` 实现 SPI，不能依赖 `App`/`Cli`/`ApiRoot`。
- `Eval` 是独立开发工具，不受产品闭包规则约束。
- 无法分类的 `Unknown` 一律视为违规。

### 3.3 证据源优先级
`audit_deps.mbtx` 优先调用 `moon tree --package --target native --json` 获取工具链级依赖图；若 `moon` 不可用或返回非零，则回退到对每个 `moon.pkg` 文件中 `import { ... }` 块的确定性解析（`parse_imports`），跳过 `_build/.git/.moon/target/node_modules/.mooncakes` 目录。

### 3.4 版本同步门禁
`gate.mbtx::check_version_sync` 从 `moon.mod` 解析 `version = "..."`，从 `src/cli/commands.mbt` 解析 `const CLI_VERSION : String = "..."`，两者不一致即报 `[FAIL] version sync` 并使门禁失败。这是唯一被代码强制的跨文件版本一致性约束。

### 3.5 CI 中的依赖相关步骤
`.github/workflows/ci.yml` 的 Gate 步骤顺序为：fmt → check → test → `moon run scripts/audit_deps.mbtx --root .` → （可选）coverage ratchet → `moon build --target native`。此外单独运行 `moon run scripts/audit_deps.mbtx --self-test` 校验审计脚本自身的 fixture 用例（`scripts/testdata/audit_deps/*`）。

## 4. 约定与约束

- **依赖来源单一**：仓库不声明任何第三方包，仅使用 `moonbitlang/core/*` 标准库；`moon.mod` 无 `dependencies` 段。
- **工具链版本固定**：CI 通过 `env.MOON_VERSION = "0.1.20261207"` 固定 MoonBit CLI 版本；Windows runner 上若已预装则直接使用，否则走 `latest` 回退。
- **Zone 依赖方向是硬性门禁**：`audit_deps.mbtx` 中 `reason_for` 对每个 Zone 的允许依赖集合做穷举匹配，违反即打印 `VIOLATION:` 并以 exit code 1 退出，CI 的 dependency audit 步骤会因此失败。
- **`moon.mod` 版本必须等于 `CLI_VERSION`**：`gate.mbtx::check_version_sync` 在门禁第一步强制比较两个字符串，不等即失败。
- **`preferred_target = "native"`**：`moon.mod` 中声明，`ci.yml` 末尾也显式执行 `moon build --target native`。
- **依赖审计脚本自带 self-test**：`--self-test` 模式遍历 `scripts/testdata/audit_deps/{legal_core,core_imports_app,app_imports_provider,cli_bypasses_api,product_imports_eval,malformed_pkg,unknown_zone}`，期望结果硬编码在 `Fixture` 数组中，CI 每次都会运行。
- **无 lockfile / 无 vendor / 无私有 registry**：仓库未检出 `go.sum`、`package-lock.json`、`Cargo.lock`、`vendor/`、`.mooncakes` 等锁定或缓存目录（仅 `skip_dir` 中提及 `.mooncakes` 用于跳过扫描）。
- **网络访问受控**：`audit_deps.mbtx` 注释明确说明脚本“从不发起网络访问”，只读取本地文件和可能 spawn 本地 `moon` 工具链；CI 的 baseline job 同样不接触模型 provider 网络。
