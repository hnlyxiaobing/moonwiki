# M1-core-document-001 执行清单

任务：PageIR 严格解析、Markdown 渲染与 frontmatter 生成（document 第一段）
执行目录：`d:\MoonBit\moonwiki\.worktrees\M1-core-document-001`
分支：`task/M1-core-document-001`

## §2 职责边界

- [x] 核对 `core:model@v1` 冻结契约：`src/core/model/pkg.generated.mbti` 存在，
      含 `RepoPath`、`Evidence`、`ModelError`，实现与 `.mbti` 一致。
- [x] 创建 `src/core/document/moon.pkg`，仅 import
      `hnlyxiaobing/moonwiki/src/core/model`，不 import 上层区。
- [x] 定义 PageIR 数据模型：`schema_version`、`page_id`、`confidence`、
      `blocks[]`；块类型为 `HeadingBlock`（level+text）、`ClaimBlock`
      （kind=fact/inference、text、evidence_ids）、`ParagraphBlock`。
      无可执行内容块。
- [x] 严格 JSON 解析：拒绝未知字段、重复键、越界 heading level、空 text、
      非法 confidence、非法 claim kind、空 page_id、控制字符；失败返回
      `DocumentError`，不使用正则抢救正文。
- [x] 渲染：heading 输出等量 `#`；普通文本按纯文本转义；无原始 HTML、
      `javascript:`、data URI、远程图片链接。claim 保留 kind 语义
      （inference 以 `> 推断：` 标注）。
- [x] frontmatter：固定顺序输出
      `title/slug/order/generated_at/commit/model/language/confidence/sources`；
      全部来自 `RenderContext`（系统注入），模型 IR 无法覆盖。
- [x] 确定性：同一 `(page_ir, render_context)` 重复渲染字节相等；换行规则显式化。
- [x] 公开类型/函数均有文档注释；同包黑盒 L0 测试使用 `@document.` 限定。

- [x] 未实现引用存在性/链接解析/frontmatter 合规/Mermaid 校验（属 002）。
- [x] 未调用模型/embedding，未读文件系统、网络、环境变量、时钟、随机源。
- [x] 未修改 `moon.mod`、其他包、`INDEX.md`、`.trae/**`、`scripts/**`。

## §5 验收标准

- [x] `moon run scripts/gate.mbtx --task M1-core-document-001 --base main` →
      `[GATE] PASS`（提交后实测，见 report.md）。
- [x] `moon test src/core/document -v` 全部通过；用例数 56（≥ 30）。
- [x] `moon info` 生成 `src/core/document/pkg.generated.mbti`，与源码同一提交；
      新包首次为新文件，删除行 0。
- [x] 合法 IR 解析成功；未知字段、重复键、越界 heading level、空 text、
      非法 confidence 分别被拒。
- [x] fact/inference 结构保留，未被静默丢弃。
- [x] 渲染输出无原始 HTML、无 `javascript:`/data URI/远程图片。
- [x] heading 层级与 `#` 数量一致；换行/末尾格式确定。
- [x] frontmatter 字段齐全且顺序稳定；模型 IR 无法覆盖九个系统字段。
- [x] 同一输入两次渲染字节相等。
- [x] `moon run scripts/audit_deps.mbtx --root .` 退出 0；本包 import 不含
      `app`/根 `api`/`cli`/`platform`/`eval`。
- [x] `git diff --name-only main..HEAD` 与 `paths_write` 求差集为空。
- [x] G3 Blocker 1：JSON 容器嵌套深度上限 64，1000 层数组/对象返回
      `DocumentError` 而非栈溢出；新增 3 个 L0 用例。
- [x] G3 Blocker 2：`slug` 与每个 `source` 拒绝 C0/C1、DEL、U+2028/U+2029；
      新增 3 个 L0 用例锁定，且未修改既有断言。
- [x] `checklist.md` 全部勾选；`report.md` 无占位/待补/TODO，偏差已声明。
