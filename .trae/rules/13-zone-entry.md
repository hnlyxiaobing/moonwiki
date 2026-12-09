---
alwaysApply: false
globs: src/cli/**, src/api/**, src/eval/**
---

# 入口与组装区规范（src/cli、src/api、src/eval）

- `cli`：参数、TTY、信号、退出码、NDJSON stdout。不含业务规则；命令、参数和退出码以产品规格 §6 为准，领域错误映射只在 cli；`--json` 时 stdout 只输出 NDJSON，诊断走 stderr；`run_finished` 携带最终结果摘要。
- `api`：Session（`open/generate/update/validate/search/close`）、公共 DTO、SPI 与默认组装。`close` 幂等；禁止在已关闭 Session 上启动操作；同一 workspace 同时只允许一个写操作；路径全部显式传入，无隐式网络、无全局配置、无环境后门；新增可选字段保持 minor 兼容，删除/改义/改默认安全语义需要 major。
- SPI 变更纪律：`GitAccess`/`ModelProvider`/`EmbeddingProvider`/`ProgressSink/CancellationToken` 签名变更必须走契约任务（串行），冻结版本升级（如 `@v2`）。
- `eval`：独立二进制；只通过公共 Session 注入 Recording/Replay Provider 与事件 sink，或进程外捕获 CLI `--json`；生产代码不得读取评测专用环境变量；不被产品二进制依赖（CI 检查依赖闭包）。
- 公共 API/SPI 精确签名以实现核对的 `.mbti` 为准。
