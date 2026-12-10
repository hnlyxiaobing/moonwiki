# M1-core-inventory-001 执行报告 (core:inventory@v1)

- 执行者：`moonbit-core-dev`
- 分支：`task/M1-core-inventory-001`（未合并、未推送、未更新 `INDEX.md`；状态由主控写入）
- worktree：`d:\MoonBit\moonwiki\.worktrees\M1-core-inventory-001`
- 实现提交：`fe073e154801f4cb62b6a18a01d80ca93e2af4ef`
- 工具链：`moon 0.1.20261207 (454d7df 2026-12-07)`，Windows PowerShell 5
- 执行日期：2026-12-10

## 1 `requires: core:model@v1` 冻结契约核对

核对 `src/core/model/pkg.generated.mbti` 与源码。契约存在且与任务书 §3 描述一致，未发现缺陷，未触发 ICR。

| 使用点 | 实际签名（核对自 `.mbti`） |
|--------|----------------------------|
| `RepoPath::parse(String) -> Result[RepoPath, ModelError]` | 存在；拒绝空路径、绝对路径、盘符、UNC、反斜杠、NUL、`.`/`..`/空段 |
| `RepoPath::to_string(Self) -> String`、`RepoPath::compare(Self, Self) -> Int32` | 存在；比较为大小写敏感的码元字典序 |
| `FileEntry::make(RepoPath, Int32, String, FileKind, String, Bool, String?, Sensitivity) -> Result[FileEntry, ModelError]` | 存在；空 hash / 负大小 / 跳过原因不一致均 `Err` |
| `Snapshot::make(String, String?, SourceKind, String, String, String, Array[FileEntry]) -> Result[Snapshot, ModelError]` | 存在；校验空身份、`LocalDirectory` 无 commit、subdir、排序与重复路径 |
| `FileKind` / `Sensitivity` / `SourceKind` 变体 | 与任务书一致 |
| `ModelError::message(Self) -> String` | 存在；用于包装可诊断信息 |

本包未修改 `core/model` 任何文件，也未制造平行的 `Snapshot`/`FileEntry` 类型。

## 2 交付物

| 路径 | 内容 |
|------|------|
| `src/core/inventory/moon.pkg` | 仅 import `hnlyxiaobing/moonwiki/src/core/model` |
| `src/core/inventory/policy.mbt` | `InventoryPolicy`（限额、include/exclude、跳过类别、敏感路径）与 `SkipCategories` |
| `src/core/inventory/input.mbt` | `RawFileEntry`、`InventoryInput`、`ManifestResult` |
| `src/core/inventory/error.mbt` | `InventoryError` 与稳定诊断 `message` |
| `src/core/inventory/glob.mbt` | 确定性 `matches_glob`（`*`、`**`、`?`） |
| `src/core/inventory/path_safety.mbt` | Windows 保留名、结尾空格/点、大小写冲突检查 |
| `src/core/inventory/manifest.mbt` | `build_manifest` 过滤/去重/排序/组装流水线 |
| `src/core/inventory/*_test.mbt` | 黑盒 L0 测试 67 项（全部以 `@inventory.` 引用被测符号） |
| `src/core/inventory/pkg.generated.mbti` | `moon info` 生成，与源码同一提交，未手改 |

## 3 关键决策（确定性规则）

1. **限额判定顺序**：负大小 → 路径解析与写出安全 → 文件数 → 总字节 → 单文件字节 → 大小写冲突 → 去重 → 过滤。三类限额针对**上游报告的全部文件**（过滤之前），因此超限不会被“文件本来就会被跳过”掩盖；该语义固定在 `build_manifest` 文档与用例 `caps apply before filtering` 中。
2. **跳过原因优先级**：敏感路径 → 二进制 → 构建产物 → 依赖目录 → 锁文件 → 压缩包 → 媒体 → exclude → include 白名单。敏感优先保证敏感信号不会被其它类别降级。
3. **include/exclude 裁决**：exclude 恒定优先；`includes` 为空表示全量，非空表示白名单。
4. **去重与冲突**：完全相同的路径且元数据一致 → 折叠为一条；同路径元数据冲突 → `DuplicatePath`；仅大小写不同 → `CaseInsensitiveCollision`，绝不静默择一。
5. **排序**：构建期用 `RepoPath::compare` 排序，`@model.Snapshot::make` 以同一比较器二次排序，二者一致。
6. **身份字段**：`snapshot_id`、`policy_hash`、`manifest_hash`、`commit`、`source_kind`、`subdir` 全部由 `InventoryInput` 提供；本包只经 `Snapshot::make` 校验非空与不变量，不计算任何哈希。
7. **默认值单一来源**：产品规格 §5.1 的 1 GiB / 50,000 文件 / 2 MiB 只在 `InventoryPolicy::default_safe()` 中声明，未在别处复制。
8. **敏感处理**：上游敏感信号或敏感路径规则命中均记为 `Sensitive` 且不进入索引，与 `core/model` 中 “Sensitive handled by inventory layer” 的约定一致。

## 4 偏差与 unverified

- **observation（跨包重复，非本任务缺陷）**：`api:spi@v1` 在 M0 已冻结一个 SPI 层 `InventoryPolicy`，字段为 `includes`/`exclude`/`max_files`/`max_bytes`。本任务按任务书 §2.3 在 `core:inventory@v1` 建立权威策略（7 字段，含跳过类别与敏感路径）。两类型的映射应在后续契约任务完成；本任务未修改 `api/spi`（白名单外），也不因此置 `blocked`，因为 `requires` 仅 `core:model@v1` 且其契约完好。
- **decision**：限额作用于全部上游文件（见 §3.1），因此一个超大但会被跳过的文件仍返回 `FileTooLarge`。这是为满足任务书“超限返回专用错误”而选择的确定性语义。
- **decision**：跳过原因字符串为稳定的英文诊断（`"binary file"` 等），不依赖语言环境；不进入哈希。
- **unverified**：Unicode NFC/NFD 规范化冲突未检测。本工具链可用的标准库接口未提供 Unicode 规范化，`check_path_safety` 文档已显式标注该限制；该冲突类别留给平台写出层（架构 §9.3）。
- **unverified**：不宣称真实 Git 仓库、超大仓库、性能或内存表现；测试为纯 L0，无文件系统/网络/模型调用。
- **`.mbti` 基线**：`src/core/inventory` 为新增包，`pkg.generated.mbti` 首次生成，相对基线删除行 = 0。

## 5 G1 自检（全部在 worktree 内执行）

| 命令 | 退出码 | 结果 |
|------|--------|------|
| `moon fmt src/core/inventory` | 0 | 仅格式化 `src/core/inventory/**` |
| `moon check -d` | 0 | 0 errors，0 warnings（警告即错误通过） |
| `moon test src/core/inventory -v` | 0 | `Total tests: 67, passed: 67, failed: 0` |
| `moon test` | 0 | `Total tests: 176, passed: 176, failed: 0` |
| `moon info` | 0 | `.mbti` 已是最新（`no work to do`），未手改 |
| `moon run scripts/audit_deps.mbtx --root .` | 0 | `audit: source=moon_tree root=.`；`audit: packages=3 violations=0` |
| `moon run scripts/gate.mbtx --task M1-core-inventory-001 --base main` | 0 | `[PASS] fmt --check`、`[PASS] check --deny-warn`、`[PASS] test`、`[PASS] dependency audit`、`[PASS] whitelist audit (13 changed files)`、`[GATE] PASS`；`[INFO] isolation: worktree` |

实现提交 `fe073e1` 的白名单审计仅含 `src/core/inventory/**`（13 个文件），全部落在 `paths_write` 内。文档提交后复跑同一门禁：`[PASS] whitelist audit (16 changed files, all within paths_write)`、`[GATE] PASS`，新增 3 个文件均为本任务 `paths_write` 显式列出的 `docs/tasks/M1-core-inventory-001/{task,checklist,report}.md`。

## 6 未做事项（任务书明确排除）

未实现 Git plumbing、符号链接/reparse point、二进制内容嗅探、敏感信息脱敏渲染、PagePlan、选包、检索、上下文、渲染或报告；未读取文件系统、网络、环境变量、时钟或随机源；未调用任何真实模型 API。
