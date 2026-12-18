# MoonWiki 文档索引

本目录只保留**当前有效、长期有用**的文档。历史交付记录、逐任务检查表、阶段计划和调研过程已移出 `docs/`；需要追溯时请查阅 Git 历史（例如 `git log -- docs/` 或提交 `1e89ff1` 及之前的内容）。

## 阅读顺序

| 文档 | 职责 | 什么时候读 |
|---|---|---|
| [product-spec.md](product-spec.md) | 产品规格 v1.0（冻结）：定位、用户故事、CLI 规格、输出契约、质量目标、非目标 | 想确认“产品应该是什么样” |
| [system-architecture.md](system-architecture.md) | 系统架构 v2.0（冻结）：依赖区、核心数据与接口、流程、持久化与事务、可靠性、安全、评审清单 | 设计/修改核心链路前的技术真源 |
| [wiki-generation-design.md](wiki-generation-design.md) | **现行生成设计**：DocKind、页面模板、文档树、PageIr block、引用与链接、渲染引用契约与产物级审计（ADR-010）、证据上下文、校验门禁、strict validate、`--out` 深度、报告指标 | 修改生成、校验、产物格式前必读 |
| [development-guide.md](development-guide.md) | 开发指南：依赖红线摘要、任务与评审协作方式、门禁命令与脚本自测、测试与提交纪律、Windows 工程坑位 | 开始任何代码改动前 |
| [operations-and-release.md](operations-and-release.md) | 运行与维护：安装、配置信任域与凭据、产物与状态布局、反馈通道、退出码、发布流程、恢复与排障 | 部署、发布、排障、容器/CI 集成 |
| [project-status.md](project-status.md) | 当前状态：已实现能力、已验证证据、初审驳回三点对账与对外说明要点、已知偏差/边界、`unverified` 清单、下一步路线图 | 需要知道“现在做到哪、还剩什么” |
| [decisions.md](decisions.md) | 已裁决决策记录（ADR 摘要）：embedding 推迟、SPI 冻结、默认 PageJson、契约门禁、`--out` 深度、发布矩阵、ADR-010 引用可核对硬约束（渲染契约/审计/旧协议失效）、ADR-011 提示词页内契约与扣留诊断、ADR-012 P0 收敛（截断诊断/输出预算、空壳页拦截、DocKind 补齐、L4 离线基准）等 | 需要理解某个设计为何如此 |
| [moonwiki-application.md](moonwiki-application.md) | 项目申报书：项目背景、生态位、应用场景与参考项目取舍 | 对外介绍或申报材料 |

## 冻结文档说明

`product-spec.md`、`system-architecture.md`、`moonwiki-application.md` 是冻结基线，本次整理与 ADR-010 引用契约迭代均未改动。其中：

- 两份规范文档里标注“实现状态（2026-12-12）”或“§14 实现进度”的段落是历史快照；**当前实现状态**以 [project-status.md](project-status.md) 与 [wiki-generation-design.md](wiki-generation-design.md) 为准。
- `product-spec.md` 与 `system-architecture.md` 中指向已删除历史记录的内嵌链接保持原文（冻结文档不允许修改）；对应历史内容在 Git 历史中可查（提交 `1e89ff1` 及之前）。

## 文档维护约定

- **规范**（产品目标/验收口径）写进 `product-spec.md`；**架构约束与契约**写进 `system-architecture.md`。两者均为冻结基线，变更需显式评审或新增裁决记录。
- **新的实现设计**写进 `wiki-generation-design.md`，不要散落在临时报告里。
- **过程记录**（交付记录、逐任务 checklist、临时方案、postmortem 草稿）不放进 `docs/`：提交信息、PR 描述或任务板已足够。
- **状态与边界**只维护一份：`project-status.md`。验证结论要区分“已验证”与 `unverified`，不要省略边界。
- **决策**记录在 `decisions.md`，包含背景、裁定与影响；实现细节放设计文档。
- 新增/改名文档时同步更新本索引与 `README.md`、`AGENTS.md`、`.trae/skills/moonwiki-dev/SKILL.md`、`.dsh/skills/moonwiki-dev/SKILL.md` 中的链接；两份 `SKILL.md` 副本必须保持逐字节一致（gate `skill sync` 校验）。
