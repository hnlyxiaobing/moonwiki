# MoonWiki VS Code 薄插件（0.2.2 离线交付）

`editors/vscode/` 是 MoonWiki 的 VS Code 客户端扩展，**只调用 MoonWiki CLI（`mw`）**，不复制任何生成、校验或引用核查业务逻辑，也不读取 `.moonwiki/state.json` 等内部状态文件。

## 提供命令

命令面板（`Ctrl+Shift+P`）中 5 个命令（对应产品规格 §5.5 / AC-9）：

| 命令 ID | 面板标题 | 行为 |
|---|---|---|
| `moonwiki.generate` | `MoonWiki: Generate Wiki` | 选择仓库/URL、语言与输出目录后执行 `mw generate ... --output-format json --json`，流式解析 NDJSON 事件并更新可取消进度；成功后打开 `<outDir>/SUMMARY.md` |
| `moonwiki.update` | `MoonWiki: Update Wiki` | 执行 `mw update ... --json`（CLI 固定输出 `wiki/`、不支持 `--out`，插件不传 `--out`）；成功后打开 `wiki/SUMMARY.md` |
| `moonwiki.openWiki` | `MoonWiki: Open Wiki` | 在工作区/最近生成目录中查找 `SUMMARY.md` 并用编辑器打开；不存在时弹出明确错误提示 |
| `moonwiki.showCoverageReport` | `MoonWiki: Show Coverage Report` | 打开产物目录中的 `coverage.md`；不存在时弹出明确错误提示 |
| `moonwiki.setModelApiKey` | `MoonWiki: Set Model / API Key` | 设置模型名（存 `globalState`）、token 环境变量名（仅变量名）以及 API Key（仅存 VS Code `SecretStorage`） |

## 安全约束

- **API Key 不经 argv**：通过 `context.secrets`（VS Code SecretStorage）读取；调用子进程时注入环境变量（默认 `DEEPSEEK_API_KEY` 或用户在 Set Model / API Key 中配置的变量名），`args` 中绝不出现密钥值，也不写 `--api-key` 参数或配置文件。
- **错误可见且日志脱敏**：非零退出码、spawn 失败（如找不到 `mw`）都会弹出包含退出码语义（0/2/3/4/5/6/7/8）与 stderr 摘要的错误提示；OutputChannel 与弹窗前统一将密钥值替换为 `***`。
- **子进程调用**：固定 `shell: false`、`windowsHide: true`，校验 source 不以 `-` 开头、拒绝非 `https://`/`ssh://` 远程 scheme，防止参数注入。
- **链接与路径契约**：`outDir` 为绝对路径时自动使用 `--source-links none`（与 CLI 默认 `relative` 冲突退码 2 的规则对齐）；`update` 不传 `--out`。
- **依赖最小**：`package.json` 零第三方运行时/开发依赖，直接用 `node --test` 离线测试。

## 本地测试（纯离线，无需安装扩展依赖）

需要 Node.js ≥ 18（使用内置 `node:test`）：

```sh
node --test editors/vscode/test/*.test.js
# 或在本目录下：
npm test
```

测试通过 mock `vscode` API 与 fake 子进程流覆盖：五命令注册与标题、参数构造（`generate --out` / `update` 无 `--out` / 绝对 `outDir` 链接模式）、跨 chunk CRLF 与多字节 UTF-8 行切分、NDJSON 进度转发、env 传 key 且日志脱敏、非零退出与 spawn error 可见、取消 kill、缺失产物提示、SecretStorage 存取与后续调用。

## 配置项

- `moonwiki.mwPath`（默认 `"mw"`）：`mw` 可执行文件路径。
- `moonwiki.outDir`（默认 `"wiki"`）：Generate 默认输出目录；Update 按 CLI 契约固定 `wiki`。
- `moonwiki.tokenEnv`（默认 `"DEEPSEEK_API_KEY"`）：传递 API Key 的环境变量名（可被 Set Model / API Key 命令覆盖）。

## 打包与上架边界（当前状态）

- 未在本环境执行 `npm install` 或 `vsce package`（开发期禁网，且零依赖源码本身不依赖 npm 包）；如需本地生成 `.vsix`，可在有 `@vscode/vsce` 的环境中离线执行 `vsce package --no-dependencies`。
- VS Code Marketplace 上架、真实账号发布与 Marketplace 策略评估属于外部动作，本轮只评估不上架（详见计划结论文档）；扩展尚未在真实 VS Code Extension Host 中运行验收，记为 `unverified`（离线 mock 测试已通过）。
