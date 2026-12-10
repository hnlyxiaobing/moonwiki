# M1-core-reporting-001 自检清单

- [x] 任务书 §5 全部验收命令已执行，退出码与用例数写入 report.md
- [x] 以 `merge-base(main, HEAD)` 为基线的 `git diff --name-only` 与 paths_write 求差集为空（门禁同口径）
- [x] 公开 API 均有文档注释与 L0 用例
- [x] `.mbti` 与源码同一提交，删除行 0，未手工编辑
- [x] 无占位/TODO；偏差已在 report.md 声明
- [x] G3 第 1 轮 BLOCKER 已修复：`CredentialInUrl` 无 payload，`message()` 固定文案，L0 断言不出现 `token`/`user:`
- [x] G3 第 1 轮 MAJOR 已修复：无 scheme 的 `user:token@host` 与 query/fragment 凭据参数均被拒绝，scp 形式与普通 query 仍接受
- [x] G3 minor 已处置：页面 id 仓库相对路径边界、`report_hash` 覆盖 analyzed/skipped 路径身份、warnings/errors 集合语义文档化、用例数与 merge-base 口径修正
- [x] 第 2 轮重跑：`moon check -d` 退出 0；包内 82/82；全仓 565/565；`audit: packages=7 violations=0`；`[GATE] PASS`
