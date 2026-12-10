# M1-core-document-002 执行清单

- 任务：引用/链接/frontmatter/Mermaid 四类校验与 `core:document@v1` 冻结（document 第二段）
- 分支：`task/M1-core-document-002`
- worktree：`D:\MoonBit\moonwiki\.worktrees\M1-core-document-002`

## 1 前置核对

- [x] 读取 `docs/tasks/M1-core-document-002/task.md`，确认 `zone: core`、`package: src/core/document`
- [x] `paths_write` 白名单与 `requires: core:model@v1` 已核对
- [x] `M1-core-document-001` 已合并（main = `a3ee86c`）；`core:model@v1`、`src/core/document/pkg.generated.mbti` 与源码一致
- [x] 未修改 `moon.mod`、`docs/tasks/INDEX.md`、其他任务文件、`.trae/**`、`scripts/**`
- [x] 所有命令以 worktree 为 cwd；文件读写使用绝对路径

## 2 职责边界（任务书 §2）

- [x] 引用校验：fact 至少一个已知 evidence_id；inference 显式标注且可有证据
- [x] 引用校验：evidence 必须存在于调用方 Snapshot 且通过 `Snapshot::check_evidence`
- [x] 引用校验：每页至少 5 个不同源文件；快照天然不足时记录显式豁免，不伪造
- [x] 链接校验：`LinkResolver` 三档 `relative`/`remote`/`none`
- [x] 链接校验：`remote` 必须绑定已解析 commit；拒绝 `javascript:`、data URI、原始 HTML、模型自创链接、远程图片
- [x] 链接校验：`none` 保留可读 `path:Lx-Ly` 文本
- [x] frontmatter：必填字段、类型、slug/order、generated_at 格式、sources 去重排序
- [x] frontmatter：系统字段不得被模型覆盖
- [x] Mermaid：仅 `flowchart`/`sequenceDiagram`/`classDiagram`/`stateDiagram`/`erDiagram`
- [x] Mermaid：拒绝 `click`、`init` directive、回调与任意 HTML；确定性序列化；失败不输出坏图
- [x] `ValidationReport`：errors 阻断 / warnings 可降级，稳定顺序，同输入 `Eq`
- [x] 全部校验为纯函数，不读盘/时钟/环境/随机源
- [x] 新增公开类型与函数均有文档注释与黑盒 L0（`@document.` 限定）

## 3 001 G3 minor（冻结前处理）

- [x] block 级 schema 错误携带索引路径（claim kind / unknown block type；heading 见 report 偏差说明）
- [x] `InvalidEvidenceId` 消息区分“空”与“含控制字符”
- [x] JSON 容器上限 64：64 层通过、65 层拒绝，补 64/65 边界用例
- [x] `page_id` 增加路径形态校验
- [x] 未修改/删除 001 既有测试断言；仅新增测试

## 4 交付物

- [x] 新增 `validation.mbt`、`references.mbt`、`links.mbt`、`frontmatter_validation.mbt`、`mermaid.mbt`
- [x] 新增 `validation_test.mbt`、`references_test.mbt`、`links_test.mbt`、`frontmatter_validation_test.mbt`、`mermaid_test.mbt`、`parse_hardening_test.mbt`
- [x] `moon info` 生成 `src/core/document/pkg.generated.mbti`，未手改，与源码同一提交
- [x] 未改写 `moon.pkg`（无需新增 import）
- [x] `checklist.md`、`report.md`、`task.md §7`

## 5 验收命令（任务书 §5）

- [x] `moon run scripts/gate.mbtx --task M1-core-document-002 --base main` → `[GATE] PASS`
- [x] `moon test src/core/document -v` → 118 passed / 0 failed（≥65；G3 major 修复后新增 7 个用例）
- [x] G3 major 修复：裸 `>`/blockquote/Mermaid `-->` 不再误判 raw HTML；`<script>`/`<img>`/`<a href>` 仍拒绝
- [x] 凭据红线：remote base / 绝对 target 的 authority 含 userinfo（`@`）被拒，补 L0
- [x] `.mbti` 相对 001 基线删除行 = 0
- [x] `moon run scripts/audit_deps.mbtx --root .` → 退出 0，`violations=0`
- [x] `git diff --name-only main..HEAD` ⊆ `paths_write`
- [x] `moon check -d` 零错误零警告
