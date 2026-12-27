# MoonWiki 文档索引

日常任务先读根 [AGENTS.md](../AGENTS.md)（唯一必读入口），其余按需查阅，每份单一职责：

| 文档 | 职责 |
|---|---|
| [product-spec.md](product-spec.md) | 受控基线 v1.31：产品目标、范围、CLI/输出契约与验收（受控变更同步） |
| [system-architecture.md](system-architecture.md) | 受控基线 v2.31：架构不变量、接口/数据契约、安全、事务（受控变更同步） |
| [wiki-generation-design.md](wiki-generation-design.md) | 现行实现、校验/预算/缓存细节 |
| [project-status.md](project-status.md) | 当前状态、已验证证据、限制、unverified、下一步 |
| [operations-and-release.md](operations-and-release.md) | 安装、配置、CLI 参数、产物、发布与排障 |
| [development-guide.md](development-guide.md) | 开发命令、测试规范与工程坑位 |
| [decisions.md](decisions.md) | 决策索引（ADR-001～072，一行一条；细节查 Git 历史） |
| [artifact-contracts.md](artifact-contracts.md) | 产物/schema 契约边界、版本兼容与机器可读 schema（ADR-070） |
| [moonwiki-application.md](moonwiki-application.md) | 历史申报材料（原文保留、不改） |

维护规则：`product-spec.md`/`system-architecture.md` 为受控基线（文首版本为准），规范级变更按 ADR-021（先 ADR、同 commit 升版本并同步条款）；`moonwiki-application.md` 为历史申报不改。其余可精简文档（本索引、根 `README.md`、`AGENTS.md`、`.trae/skills/moonwiki-dev/SKILL.md`、`wiki-generation-design.md`、`project-status.md`、`operations-and-release.md`、`development-guide.md`、`decisions.md`、`benchmarks/performance_baseline.md`）合计 ≤80KB，新增须同时删减/合并旧内容。单一真源，不复制；其余文档一次只改相关的一个；重大不可逆决策在 `decisions.md` 追加一行；未实现/未验证必须显式标注；`.qoder/` 不纳入维护。
