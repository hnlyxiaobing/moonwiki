# MoonWiki 文档索引

本目录只保留**当前有效、长期有用**的文档。历史交付记录、逐任务检查表、阶段计划和调研过程已移出 `docs/`；需要追溯时请查阅 Git 历史（例如 `git log -- docs/`）与 [decisions.md](decisions.md)。

## 阅读顺序与单一真源

| 文档 | 职责（单一真源） | 什么时候读 |
|---|---|---|
| [product-spec.md](product-spec.md) | **产品规格 v1.11（受控基线）**：产品目标、范围、用户故事、用户可见 CLI/输出契约、质量目标与验收口径 | 确认“产品应该是什么样、验收标准是什么” |
| [system-architecture.md](system-architecture.md) | **系统架构 v2.11（受控基线）**：第一性原理、依赖区、接口与数据契约、流程、持久化与事务、可靠性、安全、评审清单、规格冲突裁决状态 | 设计/修改核心链路与契约前 |
| [wiki-generation-design.md](wiki-generation-design.md) | **现行生成实现**：当前代码真实采用的 DocKind/页面模板、PageJson 协议与渲染审计、页面契约、证据/切块、质量门禁、输出预算、索引与性能实现、代码地图 | 修改生成、校验、产物格式前 |
| [project-status.md](project-status.md) | **状态与证据唯一清单**：当前快照、已实现能力、已验证证据、已知限制与偏差、`unverified` 清单、下一步 | 需要知道“现在做到哪、还剩什么” |
| [operations-and-release.md](operations-and-release.md) | 运行与维护：安装、配置信任域与白名单、CLI 参数/退出码、产物布局、反馈通道、发布流程、恢复与排障 | 部署、配置、发布、排障、CI 集成 |
| [development-guide.md](development-guide.md) | 开发指南：依赖红线、协作方式、门禁命令、测试规范、提交纪律、Windows 工程坑位 | 开始任何代码改动前 |
| [decisions.md](decisions.md) | 决策记录（ADR-001～ADR-034）：背景、裁定、影响与取代关系 | 理解某个设计为何如此、查询规范条款是否被取代 |
| [moonwiki-application.md](moonwiki-application.md) | 项目申报书（历史申报材料，不随实现基线修改） | 对外介绍或申报参考 |

**冲突处理顺序**：状态/证据问题以 `project-status.md` 为准；现行实现细节以 `wiki-generation-design.md` 为准；产品目标/验收以 `product-spec.md` 为准；架构不变量与契约以 `system-architecture.md` 为准；已裁决决策及其取代关系以 `decisions.md` 为准。若规范与实现冲突，先查 ADR；仍冲突则按本文维护约定显式评审，不得静默按实现改规范或反之。

## 基线文档的受控变更（ADR-021）

- `product-spec.md`（当前 v1.11）与 `system-architecture.md`（当前 v2.11）是**受控基线**：冻结的含义是“变更受控”，不是“永不可改”。
- 任何改变规范级条款的变更必须先形成 ADR 并写入 [decisions.md](decisions.md)，在同一变更中递增对应基线版本、更新受影响条款，并同步 `wiki-generation-design.md` / `project-status.md`（行为或状态变化）与 `AGENTS.md` / `development-guide.md` / `SKILL.md`（门禁或工作流变化）。
- 基线文档不保留带时间戳的实现状态快照；状态、证据、已知限制与 `unverified` 只在 `project-status.md` 维护；精确 CLI 参数/配置默认值统一维护在 `operations-and-release.md`。
- 未实现或未验证的能力必须显式标注，不得在规范中写成现状或静默删除目标；目标（质量/时间/成本/覆盖率）与安全红线不因重基线而降级。
- `moonwiki-application.md` 保留为历史申报文档，不随实现修改。

## 文档维护约定

- **产品目标/范围/验收口径**写进 `product-spec.md`；**架构约束、接口契约与安全红线**写进 `system-architecture.md`；**实现设计与代码地图**写进 `wiki-generation-design.md`。
- **过程记录**（交付记录、逐任务 checklist、临时方案、postmortem 草稿）不进 `docs/`：提交信息、PR 描述或任务板即可。
- **状态与边界**只维护一份：`project-status.md`。验证结论区分“已验证”与 `unverified`，不省略边界。
- **决策**记录在 `decisions.md`，包含背景、裁定、影响与替代关系；实现细节放设计文档。
- 新增/改名文档时同步更新本索引与 `README.md`、`AGENTS.md`、`.trae/skills/moonwiki-dev/SKILL.md` 中的链接；项目技能唯一副本位于 `.trae/skills/moonwiki-dev/SKILL.md`。
