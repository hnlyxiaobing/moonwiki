# M1-platform-local-001 自检清单

- [x] 任务书 §5 全部验收命令已执行，退出码与用例数写入 report.md
  - `moon test src/platform/local -v`：83 通过 / 0 失败（G3 修复前 74；M1 里程碑时点 43）
  - `moon check -d`：退出 0
  - `moon run scripts/audit_deps.mbtx --root .`：退出 0，`violations=0`
  - `moon run scripts/gate.mbtx --task M1-platform-local-001 --base main`：`[GATE] PASS`
- [x] `git diff --name-only` 与 paths_write 求差集为空（gate whitelist audit 通过，全部在 `src/platform/local/**` 与三个任务文档内）
- [x] 公开 API 均有文档注释与 L0 用例（不变量 → 用例逐条映射见 report.md §6；`WorkspaceLock::path` 与 `LockError::message` 亦有用例）
- [x] `.mbti` 与源码同一提交，G3 修复后仅新增内容、删除行 0，未手工编辑（由 `moon info src/platform/local` 生成）
- [x] 无占位/TODO；偏差与 `unverified` 声明已在 report.md §5 列明（跨进程锁、进程磁盘/kill、真实 TLS）
