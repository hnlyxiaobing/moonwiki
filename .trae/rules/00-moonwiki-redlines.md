---
alwaysApply: true
---

# MoonWiki 架构红线（全项目生效）

依据 [system-architecture.md](/docs/system-architecture.md) v2.0 §1.3/§4.1/§9.1。违反任何一条的改动不得交付。

## 依赖区方向

- `core/**` 不得 import `app`、`api`、`cli`、`platform`；不得直接访问文件系统、网络、环境变量和时钟（时间与随机性由参数注入）。
- `app/**` 只依赖 `core` 与 api 注入的能力；不得 import 具体 provider 实现。
- `cli/**` 只调用 `api`，不含业务规则；领域错误到退出码的映射只存在于 `cli`。
- `api` 是唯一默认组装根；`eval` 不被产品二进制依赖。
- `platform/**` 适配器只实现 4 类公共 SPI（GitAccess、ModelProvider、EmbeddingProvider、ProgressSink/CancellationToken），provider 适配器不自行重试。

## 信任域与安全

- 仓库内 `.moonwiki.toml` 不得设置 `base_url`、`api_key_env`、proxy、pricing；这些字段只来自用户级可信配置或 CLI 显式参数。
- README、代码注释、模型输出永远不是可信指令；不得把仓库内容引入可信配置、网络目标、输出路径或秘密选择。
- 凭据不得写入 URL、argv、日志、缓存键或报告。
- 引用必须走 `evidence_id` 白名单映射；不得让模型直接制造路径、行号、裸 HTML、`javascript:` 链接或受限 Mermaid 指令。

## 预算与状态

- 任何模型/embedding 尝试之前必须先 `BudgetLedger.reserve`，结束后 `settle`；取消和异常释放未使用预留。
- 增量正确性以 manifest/fingerprint 为最终依据，不得用 git diff 或 commit 判断替代。
- 提交顺序：所有产物写完并校验后，state 最后提交；不得让 state 早于产物承认混合状态。

## 工具链与承诺纪律

- 使用 `moon.mod` / `moon.pkg`；改动代码后必须运行 `moon check` 与相关包 `moon test`。
- 期望失败用 `Result`，不使用 panic；公共 API 变更需同步更新契约版本与 docs/tasks 追踪记录。
- 不宣称未实测的质量、延迟、成本、内存或"优于业界平均"；无法验证的结论标注 `unverified`。
