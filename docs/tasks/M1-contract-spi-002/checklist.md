# M1-contract-spi-002 自检清单

- [x] 任务书 §5 全部验收命令已执行，退出码与用例数写入 report.md
  - gate `[GATE] PASS`（exit 0）；spi 测试 65/65；`moon check -d` exit 0；audit violations=0。
- [x] `git diff --name-only` 与 paths_write 求差集为空
  - 7 个变更文件全部落在 `src/api/spi/**` 或本任务文档；gate whitelist audit PASS。
- [x] 公开 API 均有文档注释与 L0 用例
  - 5 个 trait 文档注释补充 `pub(open)` 说明；新增 5 项黑盒 L0（`trait_open_test.mbt`），既有 60 项未改。
- [x] `.mbti` 与源码同一提交，删除行 0，未手工编辑
  - `moon info` 生成；`git diff --numstat` 为 `5 5`，仅 5 个 trait 可见性行替换。
- [x] 无占位/TODO；偏差已在 report.md 声明
  - 偏差：新增 1 个测试文件（加法）；`moon.pkg` 注释版本号更新。
