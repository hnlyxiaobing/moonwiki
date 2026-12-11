# MoonWiki

[![CI](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml/badge.svg)](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml)

MoonWiki 将 Git 仓库转换为一套结构清晰、可评审、可增量更新的 Markdown Wiki 页面，并为关键结论附带可核查的文件与行号引用，而不是让模型自由编造出处。

项目使用 [MoonBit](https://www.moonbitlang.com/) 编写，定位为可离线运行的命令行工具。生成结果直接落在文件系统中，因此可以提交、评审、在 CI 中 diff，也可以被编辑器与 Agent 复用。

> **项目状态（v0.1.0）：M2 第一批次与 M3 主体批次已完成。** M1（确定性底座）、M2 第一批次（可信生成：真实 provider 适配器、HTTP/TLS/代理/CA、远程 git、重试与预算、发布事务与崩溃恢复、CLI 端到端）与 M3 主体（`.moonwiki/state.json`、`update` 增量与 AC-4、变更/恢复矩阵、config/pricing/doctor、AC-8 发布构建）已落地，门禁 `moon run scripts/gate.mbtx` 全绿、**1509 项测试通过**。L2 真实链路（Ark 模型 + 公开/私有 GitHub）与 L3 真实 judge 校准已执行；**真实 kill/断电/磁盘满/跨进程锁、企业代理 + 自定义 CA、MoonWiki 真实页面质量分/成本延迟**等仍为 `unverified`。细节与已知偏差见 [M2 第一批次交付记录](docs/m2-batch1-delivery.md) 与 [M3 主体交付记录](docs/m3-delivery.md)。

## 为什么需要另一个 Wiki 生成器？

多数 AI 文档工具以在线问答体验为中心，而 MoonWiki 解决的是另一个问题：产出团队可以**提交、评审并持续与代码保持同步**的 Wiki 页面。

- **可信引用** —— 模型只能返回 `evidence_id`，由 MoonWiki 映射为真实路径与行号，并在写入前校验每一条引用。
- **确定性控制面** —— 页面结构、导航、范围与预算均由确定性代码计算，只有页面正文由模型生成。
- **成本可控** —— 每次模型或 embedding 尝试都先按最坏情况预留预算，结束后再结算；单个仓库有硬性成本上限。
- **增量更新** —— 正确性由 manifest 与内容指纹决定，而不是仅依赖 `git diff`；人工修改过的页面会被保护并写入报告。
- **默认安全** —— 仓库内配置被视为不可信输入；凭据不会写入 URL、日志、缓存或报告。

完整的产品与架构论证见 [docs/product-spec.md](docs/product-spec.md) 与 [docs/system-architecture.md](docs/system-architecture.md)。

## 架构一览

MoonWiki 按依赖方向划分为三个依赖区（`core` → `app` → `platform`/入口），依赖关系严格单向：

```
src/
├── core/          纯领域逻辑（不访问文件系统、网络、时钟或随机源）
│   ├── model      不可变仓库快照与证据值对象
│   ├── inventory  确定性文件发现与过滤
│   ├── graph      包图、依赖边与入口识别
│   ├── retrieval  分块、分词与 BM25
│   ├── document   页面 IR、Markdown 渲染、链接与 Mermaid 校验
│   ├── change     快照比较与影响传播
│   ├── context    证据表与上下文打包
│   ├── plan       确定性页面规划与范围收缩
│   └── reporting  运行报告、覆盖率汇总与确定性 JSON
├── app/           仅做编排；使用 core 契约与注入的 API
│   ├── runner     DAG 调度、预算账本、取消传播、重试策略与恢复决策
│   └── usecases   generate / update / validate / search / index / config / doctor
├── api/           唯一默认组装根 + 公共 SPI 边界（GitAccess、ModelProvider、EmbeddingProvider、RunControl）
│   ├── spi        冻结的 SPI 契约与离线假实现（Recording/Replay）
│   └── session    公共 Session 门面、可信组装、事务化发布与恢复入口
├── platform/      平台适配器（只实现 api 声明的 SPI，不 import app/cli）
│   ├── local      FS、进程、HTTP/TLS/代理/CA、锁、journal、发布事务
│   ├── git        本地/bare 快照、plumbing、远程 clone/fetch/askpass
│   ├── model_*    openai / anthropic / gemini / ollama / azure
│   └── embedding  OpenAI-compatible embeddings（v0.2 可选）
├── cli/           参数、退出码、NDJSON、产物物化（只调用 api）
└── eval/          离线评测二进制（不被产品二进制依赖）
```

依赖方向由 `scripts/audit_deps.mbtx` 强制检查，并在 CI 中执行：

```
core  ←  app  ←  api  ←  platform
```

`core/` 下的任何包都不得访问文件、网络、环境变量或时钟；时间与随机性由调用方注入。

## 快速开始

环境要求：`moon` 0.1.20261207 或更新版本。

```bash
git clone https://github.com/hnlyxiaobing/moonwiki
cd moonwiki
moon check
moon test
```

作为依赖引入（目前仅包含库包，API 仍不稳定）：

```bash
moon add hnlyxiaobing/moonwiki
```

## 开发

仓库在本地开发和 CI 中使用统一的单一门禁：

```bash
moon run scripts/gate.mbtx
```

门禁按顺序执行：

1. `moon fmt --check`（**必须项目级、不带路径参数**；scoped `moon fmt <pkg>` 的行宽判定与项目级不同，会漏过收口检查）
2. `moon check --deny-warn`（警告即错误）
3. `moon test`
4. 依赖区审计（`scripts/audit_deps.mbtx`）
5. 可选的覆盖率棘轮

也可以单独运行各项检查：

```bash
moon fmt
moon check --deny-warn
moon test
moon test --target native
moon bench
```

基准测试位于 [`benchmarks/`](benchmarks)，通过 `moon bench` 运行。

### 文档

- [产品说明书](docs/product-spec.md)
- [系统架构设计](docs/system-architecture.md)
- [DSH 化开发方案](docs/dsh-development-plan.md)
- [M2 第一批次交付记录](docs/m2-batch1-delivery.md)
- [M3 主体交付记录](docs/m3-delivery.md)
- [L2 真实链路验收证据](docs/m2-l2-evidence.md)
- [L3 真实 judge 证据](docs/m2-l3-evidence.md)
- [发布构建与干净环境验证（AC-8）](docs/m2-release-build.md)
- [任务索引与交付记录](docs/tasks/INDEX.md)（历史冻结任务归档，只读）

## 路线图

| 里程碑 | 范围 | 状态 |
|--------|------|------|
| M0 | 关键假设：工具链、native、HTTP/TLS、原子写、canonical JSON、Mermaid spike | 已完成 |
| M1 | 确定性底座：Snapshot、清单、模块图、BM25、离线 validate/search、Session/CLI/eval | 已完成（956 测试全通过） |
| M2 | 可信生成：真实 provider、HTTP/TLS、重试、DAG、预算、渲染、单文件、报告 | 第一批次已完成；真实网络 L2 已执行（直连；代理/CA 仍 `unverified`），见 [交付记录](docs/m2-batch1-delivery.md) 与 [L2 证据](docs/m2-l2-evidence.md) |
| M3 | 可持续更新：state.json、manifest 比较、人工保护、pending、0/1/5/20% 变更与恢复矩阵 | 主体已完成（真实故障实测、真实 update 链路与真实页面质量评测待后续），见 [M3 交付记录](docs/m3-delivery.md) |
| M4 | v0.1 发布候选：评测、签名校验、干净安装 | 计划中 |

## 许可证

Apache License 2.0，详见 [LICENSE](LICENSE)。

## 参与贡献

欢迎提交 Issue 与 Pull Request。提交改动前请运行 `moon run scripts/gate.mbtx`，并确保工作区干净。开发红线见 [AGENTS.md](AGENTS.md) 与 `moonwiki-dev` 项目技能（DSH 会话中经 `skill` 加载）。
