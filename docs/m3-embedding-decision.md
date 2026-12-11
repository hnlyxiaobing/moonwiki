# 裁决记录：embedding / hybrid 是否提前到 M3

| 项目 | 内容 |
|---|---|
| 记录日期 | 2026-12-11 |
| 状态 | **裁决：推迟到 v0.2**（维持 SPEC-6 归属；M3 不做 embedding/hybrid） |
| 依据 | [product-spec.md](product-spec.md) §5.4/§6.2/AC-6、[system-architecture.md](system-architecture.md) §8.1（总预算含 embedding）、§10（阶段门禁） |
| 裁定人 | Lead（用户授权裁决） |
| 可用向量模型 | `doubao-embedding-vision`（用户 2026-12-11 提供的 Ark 模型列表） |

## 1. 第一性原理

1. **没有任何验收场景依赖 hybrid**：AC-6 只要求 `chunks.jsonl` 字段完整、`mw search` 可命中；检索质量评测（§8.2 指标）并未把向量召回列为门禁。BM25 对代码文档（符号、路径、错误串）本就是强基线。
2. **hybrid 引入的是“新依赖 + 新失败面”，不是“免费加分”**：
   - 每次 embedding 尝试都要 `reserve/settle` 且计入**同一仓库总预算**（架构 §8.1），成本与延迟模型立刻复杂化；
   - 新增向量文件/index schema/维度与模型 revision 漂移、损坏检测、降级路径（embedding 持续失败必须降级 BM25 且不得声称 hybrid）；
   - 跨平台构建与离线可用性（Ollama 场景）受额外约束。
3. **M3 的主题是“可持续更新”**：state.json、update 增量、变更/崩溃矩阵。在这些未闭环前引入 hybrid，会让 state/index 契约同时变动，增大回归面且难以归因。
4. **可逆性已具备**：`state.json` 的 `index_schema` 与 index manifest 设计已预留 additive 演进空间；v0.2 增加向量索引不需要破坏 v0.1 的产物契约。
5. **证据不足时不得宣称收益**：当前没有同口径实测证明 hybrid 在代码 Wiki 检索上带来可归因提升；按项目红线，未实测不得宣称质量提升。

## 2. 裁定

- **M3 不实现 embedding/hybrid**；`--embed` 维持确定性拒绝（exit 2），不产生任何虚假 hybrid 声明。
- M3 的 `state.json` / index schema 保持**additive 可扩展**，为 v0.2 预留；不提前写向量字段。
- `doubao-embedding-vision` 作为 v0.2 候选向量模型记录在案（待 v0.2 实测维度/价格/延迟后确认）。

## 3. v0.2 启动前置清单（满足后再评估）

1. BM25 基线检索质量与失败样本已有 L2/L3 实测数据；
2. embedding 适配器的预算reserve/settle、失败分类、降级 BM25 与“不得声称 hybrid”的确定性行为通过 L0/L1；
3. 向量 index schema（含模型 revision/维度/规范化内容 hash）与缓存身份键设计通过评审；
4. 三平台可离线运行（或明确标注 hybrid 需要网络）；
5. 同口径 A/B 评测证明检索/引用指标提升，否则只提供可选能力并如实标注未验证收益。

## 4. 收口同步（2026-12-11，`0b51dd2`）

- 本裁决已同步到 [AGENTS.md](../AGENTS.md)、[m2-batch1-delivery.md](m2-batch1-delivery.md) §5、[m3-delivery.md](m3-delivery.md) §5 与 [system-architecture.md](system-architecture.md) §14 附录。
- M3 主体批次按本裁决落地：`state.json` 的 `index_schema` 与 index manifest 保持 additive 预留，未写任何向量字段；`--embed` 维持确定性拒绝（exit 2），不产生虚假 hybrid 声明。
- v0.2 候选向量模型 `doubao-embedding-vision` 仍为候选，未实测维度/价格/延迟；§3 的 5 条前置清单均未满足。
