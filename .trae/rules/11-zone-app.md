---
alwaysApply: false
globs: src/app/**
---

# app 区规范（src/app/**）

`app/usecases` 是用例编排，`app/runner` 是 DAG、并发、预算、取消、事件与发布事务。

- 只依赖 `core` 与 api 注入的 SPI；不得 import `platform` 具体实现或 `cli`。
- 调度按 PageSpec DAG；默认模型并发 4；磁盘枚举与 Git 操作有独立上限；不使用无界任务或无界队列。
- 预算纪律：每次模型/embedding 尝试先 `reserve(worst_case)`，结束 `settle(actual)`；取消与异常必须释放预留；重试只按分类（429、可重试 5xx、超时）进行，尊重 Retry-After，指数退避 + 有界抖动；鉴权/配置错误不重试。
- 取消传播：取消令牌到达所有长任务；一级停止新任务并短暂收尾，二级终止；所有路径产出可用部分报告。
- 事件：进度可按页限流合并，但 usage、预算、页面终态、校验、错误和 run/stage 终态事件不可丢弃；NDJSON 慢消费者用有界队列背压。
- 发布事务遵循架构 §7.2：staging/temp+fsync+rename、journal 阶段（prepared→committed→state→done）、state 最后提交；不承诺跨平台多文件原子可见性。
- 并发与崩溃场景必须有夹具测试：并发锁、kill 恢复、磁盘满。
