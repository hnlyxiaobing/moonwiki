---
alwaysApply: false
globs: src/platform/**
---

# platform 区规范（src/platform/**）

适配器区：local（fs/process/http/锁/journal）、git（bare 快照/plumbing）、model_* 与 embedding。

- 只实现 `api` 声明的 SPI，不包含业务规则；不得 import `app`/`cli`。
- provider 适配器不自行重试——重试、预算与事件归 app/runner；适配器如实返回 finish reason、usage 与 `usage_estimated`。
- 网络目标只来自用户级可信配置；忽略仓库配置中的 `base_url`/`api_key_env`/proxy/pricing 并告警；HTTPS 跨源重定向剥离 Authorization。
- 凭据只经内存凭据回调/askpass 语义提供；不写入 URL、argv、日志、缓存键或报告。
- Git 安全：不跟随仓库 hooks/子模块递归/仓库脚本；使用 plumbing（`ls-tree`/`cat-file`）构造快照；获取过程接受资源监督（墙钟、进程树、磁盘增量）。
- 文件操作：字节上限内流式读取；符号链接与 Windows reparse point 不跟随到快照外；路径写出前检查平台冲突、保留名与规范化形式。
- 缓存：身份键含 provider/endpoint/模型 revision/完整请求/schema；物理位置在用户 OS 缓存目录，owner-only 权限；`put-if-absent`。
- 平台差异（Windows 路径/锁/rename、Unix 权限）必须有测试夹具；每类失败与降级都要记录原因。
