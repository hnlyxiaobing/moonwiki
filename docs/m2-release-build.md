# MoonWiki 发布构建与干净环境安装验证（AC-8）

> 历史记录（2026-12-11）：release workflow 曾定义四平台；v0.1.1 最终只发布三平台，macOS Intel 因官方工具链不支持 `Darwin x86_64` 而未提供产物。

| 项目 | 内容 |
|---|---|
| 记录日期 | 2026-12-11 |
| 范围 | AC-8 跨平台发布：release native 单二进制构建脚本、三平台产物矩阵（macOS Intel 未提供）、SHA256SUMS、干净环境安装验证、CI release workflow |
| 构建入口 | `src/cli`（`pkgtype(kind: "executable")`）→ 产品二进制 `mw`（Windows `mw.exe`） |
| 本机实测平台 | Windows x86_64（完整构建 + 打包 + 校验 + 解压 + `mw version` + 离线 `--dry-run`） |
| CI 覆盖平台 | linux-x86_64、windows-x86_64、macos-arm64、macos-x86_64（workflow 定义；M4 最终裁决不提供 macOS Intel 产物：官方工具链不支持 `Darwin x86_64`） |
| 全仓门禁 | 干净快照 `moon run scripts/gate.mbtx` **PASS**；`moon test` **1338 passed / 0 failed**（与基线一致） |
| 契约 | 未改 `src/**` 业务逻辑；未改既有测试断言；`api:spi@v2`、`api:session@v2` 零改动；`docs/tasks/**` 只读 |
| 性质 | 本记录是实现状态与证据，不改变 `system-architecture.md` / `product-spec.md` 的规范地位 |

## 0. 结论摘要

- 发布产物是**单文件原生二进制**：MoonBit 包目录名为 `cli`，编译器产物为 `cli.exe` / `cli`；发布打包脚本把它重命名并归档为 `mw.exe` / `mw`，**不修改 `src/` 下任何代码**。解压后的目录里只有 `mw.exe` 一个文件，直接运行 `mw version` 输出 `moonwiki 0.1.0`。
- **版本单一来源**是 `moon.mod` 的 `version`。发布脚本从 `moon.mod` 读取版本，强制校验 `mw version` 打印 `moonwiki <version>`，并按该版本命名归档。CI tag 触发时还会校验 tag `v<version>` 与 `moon.mod` 一致。
- **SHA256SUMS 由脚本生成并被脚本复算校验**：摘要来自平台自带工具（Windows `certutil`，POSIX `sha256sum` / `shasum`），用户可用同一工具独立复核；文件格式是标准的 `<hash>  <name>`（两个空格），POSIX 上直接 `sha256sum -c SHA256SUMS` 即可校验。
- **干净环境安装验证自动化**：`release.mbtx -- verify` 校验摘要 → 用 `tar` 解压到系统临时目录 → 校验归档内只有 `mw`(`.exe`) → 运行 `mw version` → 在临时目录构造本地 git fixture → 运行离线 `mw generate --dry-run --json <fixture>` → 校验 `run_finished` 事件 `exit_status=0` 且 `plan_total>=1` → 校验 dry-run 没有写 fixture 工作树。
- 本机 Windows 实跑全链路 **PASS**（详见 §7）：归档 `57ada47e24d3db54b55fc0aa5c55dd77f237bacff5b61706ee831ea0e5fe8f64`，解压后 `mw version` 输出 `moonwiki 0.1.0`，dry-run `plan_total=2`、退出码 0、fixture 工作树 CLEAN。
- macOS（arm64/x86_64）与 Linux x86_64 的**本机未实跑**，由 `.github/workflows/release.yml` 覆盖，状态为 `unverified`（见 §8）。

## 1. 构建入口与二进制定位

两条等价路径都已确认可产出单二进制（第一次确认在共享工作区，一次在干净快照）：

~~~bash
# 项目级：同时构建 src/cli 与 src/eval 两个 native 可执行包
moon build --target native --release

# 发布脚本使用的 scoped 命令：只构建产品二进制（eval 不属于产品二进制）
moon build --target native --release --output-json src/cli
~~~

- 构建目录是本仓库的 `_build/`（不是 `target/`；`.gitignore` 已忽略 `_build/`）。
- Windows release 产物实测路径：
  `_build/native/release/build/src/cli/cli.exe`
- 发布脚本**不猜路径**：它解析 `moon build --output-json` 在 stdout 打印的 artifact JSON，取
  `$message_type=artifact`、`package` 以 `/src/cli` 结尾、`target_backend=native` 的 `path` 字段；解析失败即报错退出，不做文件名推断。
- 单二进制性：该 native 可执行包链接运行时与 native stub（`src/cli/stub.c`），不依赖仓库内其它可执行文件；验证方式是把归档解压到系统临时目录后**只有`mw.exe`一个文件**仍能运行（§7.4）。

## 2. 发布脚本 scripts/release.mbtx

一个脚本承担构建、打包、校验和、干净环境验证与合并校验和；外层 shell 只负责启动它（符合仓库“自动化逻辑集中在 `.mbtx`”的约定）。

### 2.1 子命令

| 命令 | 作用 |
|---|---|
| `build [--os OS] [--arch ARCH] [--dist DIR]` | 构建 native release 二进制，暂存为 `mw/mw.exe`，生成归档与 `SHA256SUMS` |
| `verify --archive <path> [--sha256sums <path>] [--keep-temp]` | 校验摘要 → 解压临时目录 → `mw version` → 本地 git fixture 上离线 `generate --dry-run` |
| `checksums --dist DIR [--expect N]` | 对 dist 下所有归档重新生成 `SHA256SUMS` 并逐条复算；`--expect N` 用于 CI 合并阶段断言四平台产物齐全 |
| `all [--dist DIR]` | `build` + `verify` |
| `version` | 打印 `moon.mod` 中的版本（供 CI tag 校验） |
| `self-test` | 纯函数自检，不依赖任何外部命令 |

- 默认 dist 为 `_build/release/dist`（已被 `.gitignore` 忽略，不污染工作树）。
- `--os` 取值 `windows|macos|linux`，`--arch` 取值 `x86_64|arm64`。构建时**强制校验标注与宿主一致**：脚本不做交叉编译，也拒绝把 x86_64 机器产物标成 arm64（同时防止 CI matrix 把 runner 架构标错）。
- 依赖的平台工具（都是三平台自带）：`tar`（Windows 10 1803+ 自带 bsdtar，macOS/Linux 自带）、`git`（fixture）、摘要工具（`certutil` 或 `sha256sum`/`shasum`）。脚本**不访问网络、不调用任何模型/embedding/provider**。

### 2.2 产物布局

~~~text
_build/release/dist/
  mw.exe                                  # 暂存的可执行文件（Windows）
  mw-0.1.0-windows-x86_64.zip             # 发布归档，归档内仅一个 mw.exe
  SHA256SUMS                              # <sha256>  <archive-name>
~~~

macOS/Linux 对应 `mw-<version>-macos-arm64.tar.gz`、`mw-<version>-macos-x86_64.tar.gz`、`mw-<version>-linux-x86_64.tar.gz`，归档内仅一个 `mw`。

### 2.3 归档与校验和

- Windows 归档是 zip（`tar -a -cf ... .zip`，bsdtar 写 zip；用户可用资源管理器/`Expand-Archive`/`tar` 解压）；macOS/Linux 是 tar.gz（`tar -czf`）。
- `SHA256SUMS` 按归档文件名排序生成，保证同一批文件多次生成时行序确定；每行 `<小写 hex>  <文件名>`（两个空格），是 `sha256sum -c` 的标准输入格式。
- 校验和**不是脚本自实现的 SHA-256**：摘要由平台工具计算，用户用同一工具复核；脚本在写入后立即复算全部条目，不一致即失败（§7.5 用篡改归档验证了这一点）。

### 2.4 失败语义与自检

- 期望失败统一走 `suberror ReleaseError`：main 捕获后打印 `[FAIL] <原因>` 并退出码 1；无 panic、无 TODO、无占位实现。
- `self-test` 有 **33 条断言**，覆盖：moon.mod 版本解析、归档/二进制命名、四平台产物名、路径拼接（Windows/POSIX 分隔符）、`basename`/`dirname`、hex/摘要解析、`SHA256SUMS` 解析、artifact JSON 解析、`run_finished` NDJSON 解析、os/arch 归一化、整数解析。它不 spawn 进程，可在无 git/tar/certutil 的环境运行。
- 结论可复核：`moon run scripts/release.mbtx -- self-test` → `[PASS] self-test (33 assertions)`。

## 3. 四平台产物矩阵（product-spec §6.6）

| 平台 | 架构 | 归档名 | 归档内可执行文件 | 本机实测 |
|---|---|---|---|---|
| Windows | x86_64 | `mw-0.1.0-windows-x86_64.zip` | `mw.exe` | ✅ 2026-12-11 本机 |
| macOS | arm64 | `mw-0.1.0-macos-arm64.tar.gz` | `mw` | unverified（CI 覆盖） |
| macOS | x86_64 | `mw-0.1.0-macos-x86_64.tar.gz` | `mw` | unverified（CI 覆盖） |
| Linux | x86_64 | `mw-0.1.0-linux-x86_64.tar.gz` | `mw` | unverified（CI 覆盖） |

## 4. 版本一致性

- 唯一版本源：`moon.mod` 的 `version = "0.1.0"`（当前 `mw version` 打印 `moonwiki 0.1.0`）。
- `build` 阶段：脚本读取 `moon.mod` 版本，运行暂存后的 `mw version`，要求输出**精确等于** `moonwiki <version>`，否则失败；归档名也用该版本。
- CI tag 触发时额外校验：tag 名 `v<version>` 必须等于 `v$(moon run scripts/release.mbtx -- version)`，否则 workflow 失败，避免“tag 与二进制版本不一致”的发布事故。

## 5. 干净环境安装与验证步骤

### 5.1 自动化（推荐）

~~~bash
# 构建 + 打包 + 摘要 + 干净环境验证（当前平台）
moon run scripts/release.mbtx -- all

# 只验证一个已有归档（会先校验 SHA256SUMS，再解压到系统临时目录验证）
moon run scripts/release.mbtx -- verify --archive _build/release/dist/mw-0.1.0-windows-x86_64.zip
~~~

`verify` 的步骤（全部离线）：

1. 解析 `SHA256SUMS`，对每个归档复算 SHA-256 并逐条比较（缺失/不匹配即失败）。
2. 用系统临时目录（`@fs.tmpdir`）解压归档，断言解压目录**恰好一个文件**且名为 `mw` / `mw.exe`。
3. 运行 `mw version`，断言等于 `moonwiki <moon.mod version>`。
4. 在临时目录用 `git init + commit` 构造本地 fixture（两个包根），在独立工作目录运行 `mw generate --dry-run --json <fixture>`。
5. 解析 stdout 的 `run_finished` NDJSON 事件，断言 `exit_status=0` 且 `plan_total>=1`（证明 fixture 确实被分析，而不是早退成功）。
6. 断言 `git status --porcelain` 为空：dry-run 没有写 fixture 工作树。
7. 成功后才删除临时目录；`--keep-temp` 用于保留证据现场。

### 5.2 手工复现（Windows）

~~~powershell
# 1) 校验归档（与 SHA256SUMS 中该行逐字符比较；大小写不敏感）
Get-FileHash -Algorithm SHA256 .\mw-0.1.0-windows-x86_64.zip
# 或
certutil -hashfile .\mw-0.1.0-windows-x86_64.zip SHA256

# 2) 解压到临时/安装目录（资源管理器、Expand-Archive 或 tar 均可）
Expand-Archive -Path .\mw-0.1.0-windows-x86_64.zip -DestinationPath $env:TEMP\mw
# 或
tar -xf .\mw-0.1.0-windows-x86_64.zip -C $env:TEMP\mw

# 3) 运行
& "$env:TEMP\mw\mw.exe" version     # 期望: moonwiki 0.1.0
& "$env:TEMP\mw\mw.exe" generate --dry-run <本地 git 仓库路径>
~~~

### 5.3 手工复现（macOS / Linux）

~~~bash
# 1) 校验（在包含归档与 SHA256SUMS 的目录内执行）
sha256sum -c SHA256SUMS
# macOS 若没有 sha256sum：shasum -a 256 -c SHA256SUMS

# 2) 解压并安装
tar -xzf mw-0.1.0-linux-x86_64.tar.gz
install -m 0755 mw /usr/local/bin/mw

# 3) 运行
mw version                          # 期望: moonwiki 0.1.0
mw generate --dry-run <本地 git 仓库路径>
~~~

> 注意：`SHA256SUMS` 只列**归档**（不列解压后的裸二进制），归档完整性由摘要覆盖；解压后二进制再由 `mw version` + dry-run 验证。这样合并四平台产物时不会出现重名的裸二进制条目。

## 6. CI release workflow（.github/workflows/release.yml）

- 触发：push tag `v*` 或 `workflow_dispatch`；`permissions: contents: read`。
- 与既有 `ci.yml` 不冲突：release workflow 不在 push main / PR 上运行，不改动既有 gate job。
- build job matrix（每平台独立 runner，交叉校验标注与宿主一致，见 §2.1）：

| runner | artifact_os | arch |
|---|---|---|
| `ubuntu-latest` | `linux` | `x86_64` |
| `windows-latest` | `windows` | `x86_64` |
| `macos-latest` | `macos` | `arm64` |
| `macos-15-intel` | `macos` | `x86_64` |

每个 build job 的步骤：

1. 官方 `cli.moonbitlang.com` 安装脚本安装 MoonBit 工具链（与 `ci.yml` 相同的安装方式与版本回退策略）。
2. tag 触发时校验 `v<version>` 与 `moon.mod` 一致。
3. `moon run scripts/release.mbtx -- self-test`。
4. `moon run scripts/release.mbtx -- all --os <os> --arch <arch>`：构建 + 打包 + 摘要 + 干净环境验证。
5. 上传该平台归档（`actions/upload-artifact`，不传裸二进制，避免四平台同名冲突）。

assemble job（`needs: build`，ubuntu）：

1. `actions/download-artifact` 汇总四平台归档到 `_build/release/dist`。
2. `moon run scripts/release.mbtx -- checksums --dist _build/release/dist --expect 4`：重新计算四份归档的 SHA-256、写合并 `SHA256SUMS`、逐条复算校验；`--expect 4` 确保少平台/漏产物直接失败。
3. 上传 `mw-release` artifact（四个归档 + `SHA256SUMS`）。

**离线与无密钥**：workflow 中构建与验证步骤不访问模型 provider / embedding / 任何外部 API，不读取任何仓库 secret；唯一的网络访问是 MoonBit 工具链安装（与既有 CI 一致）和 GitHub artifact 服务（`actions/*` 使用 GitHub 运行时令牌，无需配置 secret）。发布到 GitHub Releases 是**人工步骤**，例如用已登录的 `gh` 在本地执行：

~~~bash
gh release create v0.1.0 \
  --title "MoonWiki 0.1.0" \
  _build/release/dist/mw-0.1.0-*.zip \
  _build/release/dist/mw-0.1.0-*.tar.gz \
  _build/release/dist/SHA256SUMS
~~~

## 7. 本机 Windows 实测证据（2026-12-11）

### 7.1 环境与证据树

~~~text
OS        : Microsoft Windows NT 10.0.26300.0 (Windows x86_64)
toolchain : moon 0.1.20261207 (454d7df 2026-12-07)
            moonc v1.0.0-rc2+ca74ebe6d (2026-12-04)
            moonrun 0.1.20261207 (454d7df 2026-12-07)
shell     : PowerShell 5.1；tar.exe (bsdtar, C:\Windows\system32\tar.exe)；certutil.exe
证据树    : git archive HEAD -> 临时目录（HEAD = a73a63a）
            仅额外加入本任务新增的 scripts/release.mbtx 与 .github/workflows/release.yml（两者都不修改 src/）
说明      : 证据生成时共享工作区正被其它并行任务修改（不可编译），因此用 git archive 的干净
            HEAD 快照做构建证据；发布工具本身与共享工作区的未提交改动无关。
~~~

### 7.2 完整流水线输出（moon run scripts/release.mbtx -- all）

~~~text
[release] building MoonWiki 0.1.0 for windows-x86_64
  running: moon build --target native --release --output-json src/cli
  native executable: <snapshot>\_build\native\release\build\src\cli\cli.exe
  staged executable: _build/release/dist\mw.exe
  version check: moonwiki 0.1.0
  archive: _build/release/dist\mw-0.1.0-windows-x86_64.zip
  57ada47e24d3db54b55fc0aa5c55dd77f237bacff5b61706ee831ea0e5fe8f64  mw-0.1.0-windows-x86_64.zip
  checksum file: _build/release/dist\SHA256SUMS
[PASS] build mw-0.1.0-windows-x86_64.zip
[release] verifying mw-0.1.0-windows-x86_64.zip (MoonWiki 0.1.0)
  checksum: 1 entr(y/ies) verified against _build/release/dist\SHA256SUMS
  extracted: C:\Users\...\AppData\Local\Temp\mw-release-verify-.13548.67851887\extract\mw.exe
  extracted version: moonwiki 0.1.0
  running: mw.exe generate --dry-run --json <fixture>
  dry-run: exit_status=0 plan_total=2
[PASS] verify mw-0.1.0-windows-x86_64.zip
~~~

- 退出码 0；单次完整流水线（含全新 native release 构建）在本机耗时 **89.2s**（单次观测，不作为性能承诺）。
- 备注：`release.mbtx -- all` 的 build 阶段会用 scoped `moon build --target native --release --output-json src/cli`；项目级 `moon build --target native --release` 也已单独确认会构建 `src/cli`（`cli.exe`）与 `src/eval`（`eval.exe`）。

### 7.3 产物与独立校验

~~~text
_build/release/dist/
  763,870  mw-0.1.0-windows-x86_64.zip
2,198,528  mw.exe
       94  SHA256SUMS

SHA256SUMS:
57ada47e24d3db54b55fc0aa5c55dd77f237bacff5b61706ee831ea0e5fe8f64  mw-0.1.0-windows-x86_64.zip

独立复核（与脚本生成值逐字符一致）:
  Get-FileHash -Algorithm SHA256 .\mw-0.1.0-windows-x86_64.zip
    -> 57ada47e24d3db54b55fc0aa5c55dd77f237bacff5b61706ee831ea0e5fe8f64
  certutil -hashfile .\mw-0.1.0-windows-x86_64.zip SHA256
    -> 57ada47e24d3db54b55fc0aa5c55dd77f237bacff5b61706ee831ea0e5fe8f64

归档内容（tar -tf）:
  mw.exe                     # 恰好一个文件

暂存二进制 SHA-256（供溯源）:
  61468327fe8287ca57f51e7c4e640ef4558c402abc7ab64df47a56ccace6bf35  mw.exe

二进制版本:
  & .\mw.exe version
    -> moonwiki 0.1.0
~~~

### 7.4 解压到临时目录后的手工验证（不使用发布脚本的 verify）

~~~text
tar -xf mw-0.1.0-windows-x86_64.zip -C <temp>\mw
<temp>\mw 内容: mw.exe (2,198,528 bytes)

& <temp>\mw\mw.exe version
  -> moonwiki 0.1.0        (exit 0)

# 本地离线 git fixture（packages/a、packages/b，git init + commit）
& <temp>\mw\mw.exe generate --dry-run --json <fixture>     (工作目录为独立临时目录)
  {"kind":"generate.start","run_id":"moonwiki-cli","seq":0,"ts":null,"payload":{"type":"text","text":"snapshot"}}
  {"kind":"run_finished","run_id":"moonwiki-cli","command":"generate","exit_status":0,"pages_accepted":0,"pages_failed":0,"chunks_built":0,"partial":false,"committed_tokens":0,"committed_cost_cents":0,"plan_total":2,"plan_included":2,"warnings":[]}
  (exit 0)

& <temp>\mw\mw.exe generate --dry-run <fixture>
  run_id: moonwiki-cli
  pages: 0 accepted, 0 failed
  chunks_built: 0
  partial: false
  (exit 0)

git -C <fixture> status --porcelain
  -> (空, CLEAN)      # dry-run 未写工作树
~~~

说明：dry-run 的 `pages_accepted=0` 是设计行为（dry-run 只做计划与覆盖度，不产生页面、不调用模型）；`plan_total=2` 证明本地 fixture 被真实分析。整条链路没有任何模型/网络调用。

### 7.5 负向验证（校验和与产物数量确实被强制执行）

~~~text
# 把归档首字节改掉 1 位后重新 verify（SHA256SUMS 不变）
[FAIL] SHA-256 mismatch for mw-0.1.0-windows-x86_64.zip:
       SHA256SUMS has 57ada47e24d3db54b55fc0aa5c55dd77f237bacff5b61706ee831ea0e5fe8f64,
       recomputed 59ccee1c44f332e9645bec3a6d7df4707dfa7255fd9c70d26fdc7bc72160813a
exit 1

# CI 合并阶段：期望 4 个归档，目录里只有 1 个
moon run scripts/release.mbtx -- checksums --dist <dir> --expect 4
[FAIL] expected 4 release archives, found 1
exit 1

# 指定不存在的 SHA256SUMS
moon run scripts/release.mbtx -- verify --archive <zip> --sha256sums <missing>
[FAIL] missing file <missing>
exit 1
~~~

### 7.6 干净快照全仓门禁

在证据快照上运行全仓门禁（同一份 HEAD 源码 + 本任务新增工具）：

~~~text
moon run scripts/gate.mbtx
[PASS] fmt --check
[PASS] check --deny-warn
[PASS] test
[PASS] dependency audit
[SKIP] coverage ratchet (no --coverage-max given)
[GATE] PASS

moon test
Total tests: 1338, passed: 1338, failed: 0.
~~~

### 7.7 过程说明：快照需要是 git 仓库

`git archive` 导出的快照没有 `.git`。首次在快照上跑全仓门禁时，`src/api/session` 的一个既有测试（`session_test.mbt` 的 “default assembly runs offline through platform:git”）因为当前工作目录不是 git 仓库而失败；在快照内 `git init` + 一次提交后重跑，门禁 PASS（§7.6）。这不是产品缺陷，也不是发布验证步骤的一部分（发布验证用的 fixture 是独立创建的 git 仓库，不依赖模块目录本身是不是仓库）。

### 7.8 主工作区复跑（共享工作区，2026-12-11）

在同一共享工作区（此时包含其它并行任务的未提交改动）复跑同一命令（多次复跑均 PASS，下列为其中一次；归档摘要随源码状态变化）：

~~~text
moon run scripts/release.mbtx -- all
[release] building MoonWiki 0.1.0 for windows-x86_64
  native executable: D:\MoonBit\moonwiki\_build\native\release\build\src\cli\cli.exe
  staged executable: _build/release/dist\mw.exe
  version check: moonwiki 0.1.0
  archive: _build/release/dist\mw-0.1.0-windows-x86_64.zip
  ea8b1a6819a4c650f99d582b47eef7c64dff3964d6ff3454e8b904be48fa6ca1  mw-0.1.0-windows-x86_64.zip
[PASS] build mw-0.1.0-windows-x86_64.zip
[release] verifying mw-0.1.0-windows-x86_64.zip (MoonWiki 0.1.0)
  checksum: 1 entr(y/ies) verified against _build/release/dist\SHA256SUMS
  extracted version: moonwiki 0.1.0
  dry-run: exit_status=0 plan_total=2
[PASS] verify mw-0.1.0-windows-x86_64.zip

产物: mw.exe 2,400,768 bytes；mw-0.1.0-windows-x86_64.zip 836,942 bytes
耗时: 61.1s（构建缓存已热；同样只是单次观测）
~~~

说明：归档摘要随源码状态变化（归档里是当次构建的二进制），因此与 §7.3 的摘要不同是**预期**行为；发布校验不依赖固定摘要，而是对当次归档重新计算并逐条复核。共享工作区当时正被其它并行任务修改，全仓门禁以 §7.6 的干净快照为准；发布工具本身与这些在途改动无关。

## 8. unverified（未实测，不得据此宣称）

- **macOS arm64 / macOS x86_64 / Linux x86_64 本机未实跑**：本机只有 Windows。这四个产物的构建/验证由 `.github/workflows/release.yml` 定义覆盖，但**本会话没有触发 GitHub Actions run**，因此仍是 `unverified`。
- **release workflow 未在 CI 实跑**：未推送 `v*` tag，也未手动 dispatch。`macos-15-intel` runner 标签的可用性、runner 实际架构是否与 matrix 标注一致（脚本会校验并失败）、macOS/Linux 上 `tar`/`sha256sum`/`shasum` 行为，均需首次 CI run 证实。
- **没有代码签名 / notarization / 安装器**：未做 Apple notarization、Windows Authenticode、Homebrew/Scoop/Winget 打包（product-spec §6.6 将包管理器列为 v0.2 评估项）。
- **可复现构建未声明**：归档包含文件 mtime，重新构建得到的归档 SHA-256 可能不同；本记录只声明“同一归档可被独立校验”，不声明 bit-for-bit 可复现。未做签名/供应链 attestation。
- **性能/体积未做基准对比**：仅记录单次本机观测（构建+验证 89.2s、`mw.exe` 2,198,528 bytes、zip 763,870 bytes），不构成延迟/体积/内存的质量承诺。
- **二进制兼容性范围未实测**：只在 Windows 10.0.26300 上运行过；未验证更旧 Windows、不同 glibc/macOS 版本。

## 9. 已知偏差 / 技术债 / 后续

1. **产物名重命名发生在打包期**：MoonBit 可执行包名来自包目录（`src/cli` → `cli[.exe]`），本任务不改 `src/`，因此由 `scripts/release.mbtx` 在暂存阶段复制为 `mw` / `mw.exe`。若未来想直接产出 `mw`，需要改包目录/入口结构，属于独立任务。
2. **`SHA256SUMS` 只列归档**：不列解压后的裸二进制（避免四平台合并时重名）。裸二进制完整性由“归档摘要 + 解压后运行 `mw version` 与 dry-run”覆盖。
3. **平台工具依赖**：Windows 需要 `tar.exe`（Win10 1803+）与 `certutil.exe`；POSIX 需要 `sha256sum` 或 `shasum`。缺失时脚本确定性失败并给出原因，不做静默降级。
4. **发布 GitHub Release 是人工步骤**：workflow 只产出 artifact（无仓库 secret）；是否自动创建 Release（需要 `contents: write` 与运行时令牌语义）留待后续评估。
5. **未做 `moon install` 分发路径验证**：product-spec §6.6 还列出 Mooncakes 全局安装（`moon install <owner>/<module>/<pkg>`）；本任务只做预编译二进制 + SHA256SUMS，`moon install` 路径未实测。
6. **共享工作区协作**：本记录的主要证据来自 `git archive HEAD` 的干净快照（原因见 §7.1），并在主工作区复跑同一命令通过（§7.8）；共享工作区中其它并行任务的在途改动与本发布工具无关。

## 10. 变更与测试清单

| 文件 | 类型 | 说明 |
|---|---|---|
| `scripts/release.mbtx` | 新增 | 发布构建/打包/SHA256SUMS/干净环境验证/合并校验和；含 `self-test`（33 条纯函数断言） |
| `.github/workflows/release.yml` | 新增 | tag/手动触发的四平台 release workflow + assemble（无 secret、离线构建） |
| `docs/m2-release-build.md` | 新增 | 本记录 |

- 未修改 `src/**`、未修改既有测试断言/夹具、未改 `moon.mod`、未改 `api:spi@v2` / `api:session@v2` 公共契约、未改 `docs/tasks/**`。
- `moon test` 基线不变：**1338 passed / 0 failed**（干净快照实测，§7.6）。发布脚本的自动化断言在 `release.mbtx -- self-test` 内（33 条），不计入 `moon test` 计数。