# MoonWiki

[![CI](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml/badge.svg)](https://github.com/hnlyxiaobing/moonwiki/actions/workflows/ci.yml)

MoonWiki 将 Git 仓库转换为一套结构清晰、可评审、可增量更新的 Markdown Wiki 页面，并为关键结论附带可核查的文件与行号引用，而不是让模型自由编造出处。

项目使用 [MoonBit](https://www.moonbitlang.com/) 编写，定位为可离线运行的命令行工具。生成结果直接落在文件系统中，因此可以提交、评审、在 CI 中 diff，也可以被编辑器与 Agent 复用。

> **项目状态（v0.1.0）：早期开发中。** M1（确定性底座）已完成并通过 956 项测试：core 契约、app runner/用例、公共 Session API、CLI 入口与离线 eval 均已落地。M2（可信生成）进行中——CLI 已支持离线 dry-run，但真实模型 Provider 适配器与真实 provider 的端到端 `mw generate` 尚不可用；当前提前公开该包，便于评审契约与架构设计。

## 为什么需要另一个 Wiki 生成器？

多数 AI 文档工具以在线问答体验为中心，而 MoonWiki 解决的是另一个问题：产出团队可以**提交、评审并持续与代码保持同步**的 Wiki 页面。

- **可信引用** —— 模型只能返回 `evidence_id`，由 MoonWiki 映射为真实路径与行号，并在写入前校验每一条引用。
- **确定性控制面** —— 页面结构、导航、范围与预算均由确定性代码计算，只有页面正文由模型生成。
- **成本可控** —— 每次模型或 embedding 尝试都先按最坏情况预留预算，结束后再结算；单个仓库有硬性成本上限。
- **增量更新** —— 正确性由 manifest 与内容指纹决定，而不是仅依赖 `git diff`；人工修改过的页面会被保护并写入报告。
- **默认安全** —— 仓库内配置被视为不可信输入；凭据不会写入 URL、日志、缓存或报告。

完整的产品与架构论证见 [docs/product-spec.md](docs/product-spec.md) 与 [docs/system-architecture.md](docs/system-architecture.md)。

## 架构一览

MoonWiki 按依赖方向划分为四个区，依赖关系严格单向：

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
│   ├── runner     DAG 调度、预算账本、取消传播与发布事务
│   └── usecases   generate / update / validate / search / index / config / doctor
├── api/           公共 SPI 边界（GitAccess、ModelProvider 等）
└── platform/      本地文件系统与 Git 适配器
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

1. `moon fmt --check`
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
- [任务索引与交付记录](docs/tasks/INDEX.md)（历史冻结任务归档，只读）

## 路线图

| 里程碑 | 范围 | 状态 |
|--------|------|------|
| M0 | 关键假设：工具链、native、HTTP/TLS、原子写、canonical JSON、Mermaid spike | 已完成 |
| M1 | 确定性底座：Snapshot、清单、模块图、BM25、离线 validate/search、Session/CLI/eval | 已完成（956 测试全通过） |
| M2 | 可信生成：真实 provider、HTTP/TLS、重试、DAG、预算、渲染、单文件、报告 | 进行中（见 DSH 任务板） |
| M3 | 可持续更新：manifest 比较、人工保护、pending、发布事务 | 计划中 |
| M4 | v0.1 发布候选：评测、签名校验、干净安装 | 计划中 |

## 许可证

Apache License 2.0，详见 [LICENSE](LICENSE)。

## 参与贡献

欢迎提交 Issue 与 Pull Request。提交改动前请运行 `moon run scripts/gate.mbtx`，并确保工作区干净。开发红线见 [AGENTS.md](AGENTS.md) 与 `moonwiki-dev` 项目技能（DSH 会话中经 `skill` 加载）。
