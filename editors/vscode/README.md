# MoonWiki VS Code 薄插件（0.3.2 离线交付）

`editors/vscode/` 是 MoonWiki 的 VS Code 客户端扩展，**只调用 MoonWiki CLI（`mw`）**，不复制任何生成、校验或引用核查业务逻辑，也不读取 `.moonwiki/state.json` 等内部状态文件。

## 提供命令

命令面板（`Ctrl+Shift+P`）中 6 个命令（原有 5 个对应产品规格 §5.5 / AC-9，新增 `moonwiki.search` 为 ADR-073 只读检索薄封装）：

| 命令 ID | 面板标题 | 行为 |
|---|---|---|
| `moonwiki.generate` | `MoonWiki: Generate Wiki` | 选择仓库/URL、语言与输出目录后执行 `mw generate ... --output-format json --json`，流式解析 NDJSON 事件并更新可取消进度；成功后打开 `<outDir>/SUMMARY.md` |
| `moonwiki.update` | `MoonWiki: Update Wiki` | 执行 `mw update ... --json`（CLI 固定输出 `wiki/`、不支持 `--out`，插件不传 `--out`）；成功后打开 `wiki/SUMMARY.md` |
| `moonwiki.openWiki` | `MoonWiki: Open Wiki` | 在工作区/最近生成目录中查找 `SUMMARY.md` 并用编辑器打开；不存在时弹出明确错误提示 |
| `moonwiki.showCoverageReport` | `MoonWiki: Show Coverage Report` | 打开产物目录中的 `coverage.md`；不存在时弹出明确错误提示 |
| `moonwiki.setModelApiKey` | `MoonWiki: Set Model / API Key` | 设置模型名（存 `globalState`）、token 环境变量名（仅变量名）以及 API Key（仅存 VS Code `SecretStorage`） |
| `moonwiki.search` | `MoonWiki: Search Repository` | 选择本地工作区目录并输入查询词后执行 `mw search <query> --json --limit 10`（零模型、不弹 API Key 输入、不注入凭据）；解析 `run_finished.hit_details`（含可选 `symbol`/`heading_path`/`snippet`）并 QuickPick 展示，选中后在工作区边界内打开源文件并跳转到 `start_line`；无命中/错误/取消均给出可读提示 |

## 安全约束

- **API Key 不经 argv**：通过 `context.secrets`（VS Code SecretStorage）读取；调用子进程时注入环境变量（默认 `DEEPSEEK_API_KEY` 或用户在 Set Model / API Key 中配置的变量名），`args` 中绝不出现密钥值，也不写 `--api-key` 参数或配置文件。`moonwiki.search` 为零模型只读检索，不向子进程注入任何 API Key（并从继承环境中剔除模型 token 变量），不读取 `.moonwiki/state.json`、不复制搜索业务逻辑。
- **错误可见且日志脱敏**：非零退出码、spawn 失败（如找不到 `mw`）都会弹出包含退出码语义（0/2/3/4/5/6/7/8）与 stderr 摘要的错误提示；OutputChannel 与弹窗前统一将密钥值替换为 `***`。
- **子进程调用**：固定 `shell: false`、`windowsHide: true`，校验 source 不以 `-` 开头；远程 URL 仅放行 `https://`（与 CLI ADR-069 一致，`ssh://`/`git://`/明文 `http://` 由前端直接拒绝），防止参数注入。
- **链接与路径契约**：`outDir` 为绝对路径时自动使用 `--source-links none`（与 CLI 默认 `relative` 冲突退码 2 的规则对齐）；`update` 不传 `--out`。
- **依赖最小**：`package.json` 零第三方运行时/开发依赖，直接用 `node --test` 离线测试。

## 本地测试（纯离线，无需安装扩展依赖）

需要 Node.js ≥ 18（使用内置 `node:test`）：

```sh
node --test editors/vscode/test/*.test.js
# 或在本目录下：
npm test
```

测试通过 mock `vscode` API 与 fake 子进程流覆盖（当前 **34/34** 通过）：六命令注册与标题、参数构造（`generate --out` / `update` 无 `--out` / 绝对 `outDir` 链接模式 / `search --json --limit`）、检索 query/limit/本地目录校验、`run_finished` `hit_details` 解析（含/不含 `symbol`）、QuickPick 与跳转行号、工作区路径边界、无命中/错误（脱敏）/取消、跨 chunk CRLF 与多字节 UTF-8 行切分、NDJSON 进度转发、env 传 key 且日志脱敏、非零退出与 spawn error 可见、取消 kill、缺失产物提示、SecretStorage 存取与后续调用。

## 配置项

- `moonwiki.mwPath`（默认 `"mw"`）：`mw` 可执行文件路径。
- `moonwiki.outDir`（默认 `"wiki"`）：Generate 默认输出目录；Update 按 CLI 契约固定 `wiki`。
- `moonwiki.tokenEnv`（默认 `"DEEPSEEK_API_KEY"`）：传递 API Key 的环境变量名（可被 Set Model / API Key 命令覆盖）。

## 打包与分发（离线、零 npm 依赖）

- **离线生成 VSIX**（Node.js 内置模块，无需 `npm install`、网络或 `@vscode/vsce`）：

  ```sh
  node packaging/package_vsix.js --self-test
  node packaging/package_vsix.js
  # 或在 editors/vscode 下：npm run package
  ```

  输出 `packaging/dist/moonwiki-<version>.vsix`（确定性打包）。包内结构：`extension.vsixmanifest`、`[Content_Types].xml`、`extension/package.json`、`extension/extension.js`、`extension/lib/core.js`、`extension/README.md`、`extension/LICENSE.txt`（仓库根 LICENSE）；`test/**`、`*.test.js`、`.gitignore` 等不进入包。`package.json` 许可为 `Apache-2.0`（与仓库及打包 LICENSE 一致）。
- **安装到真实 VS Code / 类 VS Code 编辑器**：扩展视图 “Install from VSIX...” 或 CLI，例如 `code --install-extension packaging/dist/moonwiki-0.3.2.vsix`（Qoder CN IDE 用其 `code`/`qodercn`，Trae CN 用 `trae-cn`）。
- **真实编辑器安装与 Extension Host 验证（2026-12-27）**：在隔离的 `--extensions-dir`/`--user-data-dir` 下，官方 VS Code 1.151.1、Qoder CN IDE 1.46.0、Trae CN 1.107.1 均成功安装并列出 `moonwiki.moonwiki@0.3.0`；官方 VS Code 1.151.1 真实 Extension Host 从已安装 VSIX 的扩展目录激活通过：6 个命令全部注册，`moonwiki.search` 返回 QuickPick（`src/a.mbt:1-9 symbol=alpha_one`）并在工作区内打开源文件跳转到 `start_line`。
- **0.3.1 版本同步（2026-12-27）**：扩展代码未变，仅 `package.json` 版本随 CLI 同步为 `0.3.1`；`node --test editors/vscode/test/*.test.js` 34/34 与 `node packaging/package_vsix.js --self-test` 复跑通过；`packaging/dist/moonwiki-0.3.1.vsix` 打包字节/哈希见 `packaging/README.md` §7。
- **0.3.2 版本同步（2026-12-30）**：扩展代码未变，仅 `package.json` 版本随 CLI 同步为 `0.3.2`；`node --test editors/vscode/test/*.test.js` 35/35 与 `node packaging/package_vsix.js --self-test` 复跑通过；`packaging/dist/moonwiki-0.3.2.vsix`（20,991 bytes，SHA-256 `231cbc2978d3cf01c351be818a29e9bdececb32bcf11a20f704b39e06932f64c`，7 entries）见 `packaging/README.md` §8。
- **历史真实 VS Code Extension Host 验收（2026-12-25，官方 VS Code 1.151.1，仓库外运行）**：五命令注册；`openWiki`/`showCoverageReport` 缺失与存在两路；`setModelApiKey` 写入真实 SecretStorage 并跨重启持久化（普通窗口驱动扩展，SHA-256 哈希一致，测试后清理）；真实 `mw` 生成/更新并打开 `SUMMARY.md`/`coverage.md`；`mw` 不在 PATH 时 `spawn mw ENOENT` 错误提示；长任务 5s 取消后无残留 `mw.exe`、已有 `wiki/SUMMARY.md` 哨兵原样保留、仅留空 `workspace.lock`（不阻塞后续运行）。验收同时发现并修复 `--json` NDJSON 在管道下被 libc 全缓冲的问题（`mw` 每行 `out` 后 `fflush(stdout)`，修复后 6s 内首事件 224ms 到达、取消前收到 5 条进度；`stdio_flush_wbtest.mbt` 覆盖）。
- **Marketplace / Open VSX 上架**：真实账号发布与商店上架仍属外部动作，当前未执行、未上架（详见 `packaging/README.md` §3）；本地 VSIX 打包与安装已验证。
