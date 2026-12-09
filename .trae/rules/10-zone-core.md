---
alwaysApply: false
globs: src/core/**
---

# core 区规范（src/core/**）

`core` 是纯函数与数据契约区：model、inventory、graph、plan、retrieval、context、document、change、reporting。

- 只做纯计算与数据变换；文件系统、网络、环境变量、时钟一律通过参数注入（在 platform/app 层实现）。
- 同输入必须同输出；确定性哈希不得包含时间戳、run ID、事件顺序或估算费用。
- 期望失败用 `Result` 表达并给出可操作错误信息；不用 panic/abort。
- 公共类型与函数必须有文档注释；契约示意以实现核对的 `.mbti` 为准。
- 每个公共函数配套 L0 测试（同包测试文件），覆盖正常路径、边界与错误分支。
- 数据结构遵循架构 §5 契约：`Evidence` 用 1-based 闭区间行号且来自同一 Snapshot；`PageSpec` 的平局按路径字典序；缩减必须记录原因。
- 新增字段遵循 major 内只增不改；不得引入新的公共 Port 或全局状态。
