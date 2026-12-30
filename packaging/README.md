# 包管理与分发准备（Homebrew / Scoop / Winget / Marketplace / macOS 签名）

本目录做**仓库内准备与离线渲染**；外部提交均需用户显式授权。2026-12-25/26 已完成 0.2.2 与 0.3.0 清单渲染并提交自有 Homebrew tap / Scoop bucket；Winget 外部 PR 已按用户要求关闭撤回（ADR-063），后续不再向外部仓库提交；本机无 brew/scoop/winget 工具，实际安装验证未执行（结果见 §4/§5）。

## 1. 包管理器清单生成

Release 资产命名与 `scripts/release.mbtx` / `.github/workflows/release.yml` 完全一致：

- `mw-<ver>-macos-arm64.tar.gz`（仅 Apple Silicon；macOS Intel 暂不提供）
- `mw-<ver>-linux-x86_64.tar.gz`
- `mw-<ver>-windows-x86_64.zip`
- 合并校验文件 `SHA256SUMS`（标准 `<64-hex>  <filename>` 格式）

归档内部为扁平结构，可执行文件直接位于根目录（POSIX 为 `mw`，Windows 为 `mw.exe`），因此 Homebrew `bin.install "mw"` 与 Winget `RelativeFilePath: mw.exe` 可直接命中。

从 GitHub Release 下载 `SHA256SUMS`（核对版本与来源可信）后离线渲染：

```sh
python -I packaging/render_manifests.py --self-test
python -I packaging/render_manifests.py \
  --version 0.2.2 \
  --sha256sums ./SHA256SUMS \
  --out-dir ./packaging/dist
```

输出 5 个文件（`packaging/dist/` 已 gitignore）：

| 目标渠道 | 生成文件 | 目标仓库落位 |
|---|---|---|
| Homebrew 自建 tap | `homebrew/moonwiki.rb` | `hnlyxiaobing/homebrew-tap` 的 `Formula/moonwiki.rb` |
| Scoop 自建 bucket | `scoop/moonwiki.json` | Scoop bucket 的 `bucket/moonwiki.json`（或根目录，按 bucket 约定） |
| Windows Package Manager | `winget/*.yaml`（3 件） | `microsoft/winget-pkgs` 的 `manifests/m/MoonWiki/MoonWiki/<ver>/` |

外部校验命令（需对应平台工具链与外网，本轮未执行，标记 `unverified`）：

- Homebrew：`brew style Formula/moonwiki.rb`、`brew audit --strict Formula/moonwiki.rb`、`brew install --build-from-source ./Formula/moonwiki.rb`（需要真实 macOS/Linux 环境；arm64 与 Intel Mac 的差异：Intel Mac 无预编译资产，模板刻意不提供 `on_intel` macOS 块，避免误指向不存在的 Intel 归档）。
- Scoop：在 bucket 目录执行 `scoop checkver moonwiki -p`、`scoop install -a .\bucket\moonwiki.json`（安装后 `mw --version`）。
- Winget：先安装 `winget-create` 或使用 `winget validate --manifest manifests/m/MoonWiki/MoonWiki/<ver>`，再用 `wingetcreate submit` 提交 PR；首次提交 `MoonWiki.MoonWiki` 需要发布者 GitHub 账号签 CLA。Winget 的 `InstallerSha256` 规范为大写十六进制（渲染器已输出大写 `_UPPER`）。本项目 0.2.2 的 Winget 外部 PR 已按用户要求关闭撤回（ADR-063），后续不再向外部仓库提交。

## 2. macOS 签名与 Notarization 方案（未实施，仅方案）

现状：`release.yml` 当前直接打包原生二进制、不做 codesign/notarization（`docs/operations-and-release.md` 明确声明）。通过浏览器下载的未签名二进制带 `com.apple.quarantine`，首次运行会被 Gatekeeper 拦截；curl 下载虽不自动附加 quarantine，但分发质量不足。

推荐方案（Developer ID + Hardened Runtime + Notarytool，调整 CI 时按以下顺序）：

1. **凭据保管**：Apple Developer Program 账号创建 `Developer ID Application` 证书，导出 `.p12` 存为 GitHub Actions Secret（`MACOS_CERT_P12_BASE64`、`MACOS_CERT_PASSWORD`），另配 App Store Connect API Key（`ASC_KEY_ID`、`ASC_ISSUER_ID`、`ASC_API_KEY_P8_BASE64`，优先于 Apple ID app-specific password，避免会话过期）与 `APPLE_TEAM_ID`。证书/私钥只进临时 Keychain，绝不写入仓库或日志。
2. **CI 临时 Keychain**：job 内 `security create-keychain -p "$RUNNER_PASSWORD" build.keychain` → `security default-keychain -s build.keychain` → `security import cert.p12 -k build.keychain -P "$MACOS_CERT_PASSWORD" -T /usr/bin/codesign` → `security set-key-partition-list -S apple-tool:,apple: -s -k "$RUNNER_PASSWORD" build.keychain`，结束后 `security delete-keychain build.keychain`（`always()` 清理）。
3. **签名（在打包 tar.gz 之前）**：`codesign --force --options runtime --timestamp --sign "Developer ID Application: <Name> (<TeamID>)" mw`；MoonWiki 不内嵌 JIT、不加载第三方动态库，默认无需额外 entitlement（如后续崩溃/拒绝再按需添加最小 entitlement 并回归测试）。`codesign --verify --strict --verbose=2 mw` 验证。
4. **公证与 staple（顺序很重要）**：Apple `stapler staple` 作用于 **Mach-O 可执行文件本身**（不直接 staple `.tar.gz`）。流程：先用 `ditto -c -k --keepParent mw mw-notarize.zip` 压缩签名后的二进制 → `xcrun notarytool submit mw-notarize.zip --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --key "$ASC_KEY_PATH" --wait` → 公证 `Accepted` 后 `xcrun stapler staple ./mw` → 再重新生成发布 `tar.gz` 并更新 `SHA256SUMS`（确保 SHA256 对应的是 stapled 后归档）。只公证不 staple 也可在联网校验通过，但 staple 后离线/首跑更稳。
5. **验证与回归**：`codesign -dv --verbose=4 mw` 确认 `Authority=Developer ID Application` 与 `flags=0x10000(runtime)`；`spctl -a -vv -t install mw`（或 `spctl -a -t exec -vv mw`）确认 `accepted source=Notarized Developer ID`。验证纳入 CI macOS job，本地方案当前 `unverified`（本机无 Apple 证书与 macOS runner）。

## 3. VS Code 扩展打包分发与 Marketplace 上架评估（不上架）

结论：**本地离线 VSIX 打包与真实 VS Code/类 VS Code 编辑器安装已验证；Marketplace/Open VSX 上架当前不做**。扩展源码零第三方依赖、纯 CommonJS、`engines.vscode ^1.85.0`，`package.json` 许可与仓库一致为 Apache-2.0，`.vscodeignore` 已排除测试文件。

打包与分发/上架前必须完成的清单：

1. **Publisher 与身份**：注册 VS Code Marketplace publisher（`package.json` 当前 `publisher: "moonwiki"` 为占位，若发布到个人或组织 publisher 需改为真实 publisher ID 并设置 `repository` 字段）；publisher 域名验证可消除扩展列表“未验证”警告；商标/名称 `MoonWiki` 需与既有扩展检索确认无冲突。
2. **真实 Extension Host 与安装验收**：官方 VS Code 1.151.1 真实 Extension Host 已通过 2026-12-25 五命令/SecretStorage 跨重启/`mw` 缺失报错/真实生成更新/取消/NDJSON 逐行刷新验收（离线 mock 22/22；见 `editors/vscode/README.md` 与 project-status §4）及 2026-12-27 从已安装离线 VSIX 加载的六命令（含 `moonwiki.search`）激活与检索验收；2026-12-27 在隔离 profile 下官方 VS Code 1.151.1、Qoder CN IDE 1.46.0、Trae CN 1.107.1 均安装并列出 `moonwiki.moonwiki@0.3.0`。上架前仍需完成 Marketplace 侧身份/打包审计。
3. **离线 VSIX 打包（已实现，ADR-074）与上架工具审计**：`node packaging/package_vsix.js --self-test` 与 `node packaging/package_vsix.js`（或 `editors/vscode` 下 `npm run package`；仅用 Node 内置模块，无需 `npm install`/网络/`@vscode/vsce`）。输出 `packaging/dist/moonwiki-<ver>.vsix`：`extension.vsixmanifest`（Identity/Engine/Apache-2.0 LICENSE 资产）、`[Content_Types].xml`、`extension/package.json`、`extension/extension.js`、`extension/lib/core.js`、`extension/README.md`、`extension/LICENSE.txt`（仓库根 LICENSE 拷贝）；`test/**`/`*.test.js`/`.gitignore` 排除；固定时间戳、无随机字段，可重复构建。Marketplace 上架前仍建议补 `icon`（PNG，≥128px，非 SVG）、`CHANGELOG.md` 并用官方 `@vscode/vsce` 执行 `vsce ls`/`vsce package --no-dependencies` 做上架审计（当前未执行，`unverified`）；许可已与仓库一致为 Apache-2.0。
4. **隐私与安全声明**：Marketplace 要求扩展说明是否收集遥测或向第三方发送数据。本扩展自身零遥测、零网络请求；但 `mw generate/update` 会把代码证据发送至用户配置的模型 provider（如 DeepSeek/火山方舟），README 必须明确披露这一行为与 API Key 存储位置（VS Code SecretStorage）。`extension.js` 以 `shell:false` 启动 CLI、密钥不进 argv/配置，降低恶意代码审计风险；扩展随仓库 Apache-2.0 许可（若单独声明 MIT 需同步补 LICENSE 并避免与仓库/清单不一致）。
5. **Open VSX 备选**：如面向 VSCodium/Cursor 用户，可同步评估 Open VSX Registry（Eclipse 账号 + 签署 Publisher Agreement）；同样需用户显式授权后才可发布。

## 4. 历史分发记录（0.2.2，ADR-062/063）

- 0.2.2（run 51765277889）的 SHA256SUMS 已离线渲染并提交 Homebrew tap `d78dbe57` / Scoop bucket `64dd60c3`；Winget PR #517036 已关闭撤回且不再向第三方仓库提交（ADR-063）；历史哈希与细节见 ADR-062 与 Git 历史。

## 5. 0.3.0 实际分发记录（2026-12-26，ADR-068）

- 输入：GitHub Release `v0.3.0`（run 51899668664）的 `SHA256SUMS`：macOS `aac3a456e1f4545aaf07b66c0d16623638d84e3581567eac61d09df32dc7cd29`、Windows `a992d6fbb8419731b6898cc5f92042209c7f7ce9de2c3be2266af0cb39ec552d`、Linux `f3fb316b921a003b146c166c08c7f2c6c584986c2121027b45a2ffddf6873828`。
- 离线渲染：`python -I packaging/render_manifests.py --self-test` OK；`python -I packaging/render_manifests.py --version 0.3.0 --sha256sums ./SHA256SUMS --out-dir ./dist` 生成 5 清单（许可统一 `Apache-2.0`）。
- 已提交：Homebrew tap `441dd966`（`Formula/moonwiki.rb`，0.3.0）；Scoop bucket `37bc81f1`（`bucket/moonwiki.json`，0.3.0）；Winget 仅仓库内模板渲染，不向 `microsoft/winget-pkgs` 或其它第三方仓库提交（ADR-063）。
- 未验证/blocked：本机无 `brew`/`scoop`/`winget`，实际安装与 `brew audit`/`scoop checkver` 未执行；macOS 签名/公证 blocked；Marketplace 只评估不上架。`moon install hnlyxiaobing/moonwiki/src/mw@0.3.0` 安装验证已通过（`mw --version`=`moonwiki 0.3.0`）。

## 6. VSIX 打包与真实编辑器安装记录（2026-12-27，ADR-074）

- 离线打包：`node packaging/package_vsix.js --self-test` OK；`node packaging/package_vsix.js` 生成 `packaging/dist/moonwiki-0.3.0.vsix`（20,741 bytes，SHA-256 `da723f2a84cbcf1f00845c684965234d3194f097eee685e5c71e0d77c13c821b`，7 entries，确定性重复构建字节一致）。
- 安装验证（隔离 `--extensions-dir`/`--user-data-dir`，未改用户默认 profile）：官方 VS Code 1.151.1（commit `5333c1dd...`）、Qoder CN IDE 1.46.0（commit `44fa1493...`）、Trae CN 1.107.1（commit `a3c9d922...`）均 `--install-extension` exit 0，`--list-extensions --show-versions` 输出 `moonwiki.moonwiki@0.3.0`；解压目录含 `.vsixmanifest`/`package.json`/`extension.js`/`lib/core.js`/`README.md`/`LICENSE.txt`。
- 真实 Extension Host 冒烟（官方 VS Code 1.151.1，从已安装 VSIX 目录加载）：`moonwiki.moonwiki` found（`.../extensions/moonwiki.moonwiki-0.3.0`），package metadata `0.3.0/Apache-2.0`，真实激活 6 命令全部注册，脚本化 UI 调用 `moonwiki.search` exit 0、QuickPick 项 `src/a.mbt:1-9 symbol=alpha_one`、打开源文件并选中 `start_line`；9/9 检查通过。
- 未做：Marketplace/Open VSX 账号发布与商店上架；Qoder CN/Trae CN 的 Extension Host 运行激活（仅验证安装与扩展列表）；`vsce` 上架打包审计与图标/CHANGELOG 质量项。

## 7. 0.3.1 版本同步与离线打包记录（2026-12-27，ADR-077）

- VSIX：`node packaging/package_vsix.js --self-test` OK；`node packaging/package_vsix.js` 生成 `packaging/dist/moonwiki-0.3.1.vsix`（20,795 bytes，SHA-256 `695abad6a78632a02065dc431ceecdc20afa33839d520675d044484375a99e4d`，7 entries）；扩展代码未变，仅 `package.json` 版本随 CLI 同步 `0.3.1`；`node --test editors/vscode/test/*.test.js` 34/34。
- 发布与分发：GitHub Release `v0.3.1`（run 52122297547，attempt 4）三平台 SHA256SUMS：macOS `f3277ba1a842a114754469b355679429b01147c4f683e05f3e1711466ab87888`、Windows `5d5995d1aa6dca41a10d4f9583bf849ef450e17b510cc2dd1d33bac710dd6837`、Linux `4f9dcac9d10edf110395ebc342038dce1821072868fea7c0ba052e22043b02f7`；离线渲染 `python -I packaging/render_manifests.py --self-test` OK，`--version 0.3.1 --sha256sums <SHA256SUMS> --out-dir packaging/dist` 生成 5 清单（许可统一 `Apache-2.0`）。Homebrew tap/Scoop bucket 未随本次更新（待显式授权）；Winget 仅仓库内模板，不向第三方仓库提交（ADR-063）。本机无 `brew`/`scoop`/`winget`，实际安装与 `brew audit`/`scoop checkver` 未执行；macOS 签名/公证 blocked。`moon install hnlyxiaobing/moonwiki/src/mw@0.3.1` 安装验证 `moonwiki 0.3.1`。

## 8. 0.3.2 版本同步与离线打包记录（2026-12-30，ADR-079）

- VSIX：`node packaging/package_vsix.js --self-test` OK；`node packaging/package_vsix.js` 生成 `packaging/dist/moonwiki-0.3.2.vsix`（20,991 bytes，SHA-256 `231cbc2978d3cf01c351be818a29e9bdececb32bcf11a20f704b39e06932f64c`，7 entries）；扩展代码未变，仅 `package.json` 版本随 CLI 同步 `0.3.2`；`node --test editors/vscode/test/*.test.js` 35/35。
- 发布与分发：GitHub Release `v0.3.2`（run 52766324709，attempt 1）三平台 SHA256SUMS：macOS `0f9db08a9c255da5c27389ddbea3a60b7c68238e968475e19ae6f49227ff26dd`、Windows `c58809f4b14f44f1c597b16e1c271fffe53abac2e53e921ec1c38c58526ead4e`、Linux `f6685023a65ef530f82bcdb797fe7a840a612700508e3deb993814dc4df8f75b`；离线渲染 `python -I packaging/render_manifests.py --self-test` OK，`--version 0.3.2 --sha256sums <SHA256SUMS> --out-dir packaging/dist` 生成 5 清单（许可统一 `Apache-2.0`）。Homebrew tap/Scoop bucket 未随本次更新（待显式授权）；Winget 仅仓库内模板，不向第三方仓库提交（ADR-063）。本机无 `brew`/`scoop`/`winget`，实际安装与 `brew audit`/`scoop checkver` 未执行；macOS 签名/公证 blocked。`moon install hnlyxiaobing/moonwiki/src/mw@0.3.2` 安装验证 `moonwiki 0.3.2`。