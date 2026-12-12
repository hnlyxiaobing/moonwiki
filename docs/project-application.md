# MoonWiki 项目申报书

## 基本信息

- **项目名称**：MoonWiki
- **参赛者**：hnlyxiaobing（GitHub）
- **项目方向**：MoonBit 开发者工具 / 代码文档基础设施
- **是否为移植项目**：否，原创项目
- **GitHub 仓库**：https://github.com/hnlyxiaobing/moonwiki
- **开源许可证**：Apache-2.0

## 项目简介

MoonWiki 是一个用 MoonBit 编写的命令行工具：输入 Git 仓库地址或本地目录，输出一套结构清晰、引用可核查、可增量更新的 Markdown Wiki，并同时生成可供 IDE 与 Agent 使用的检索索引。它不做在线问答，而是把结果落到文件系统，使其可以提交、评审、diff 并接入 CI。目前确定性 core 契约、应用用例层、平台适配层、M2 第一批次（真实 provider 适配器、HTTP/TLS、远程 git、重试与预算、CLI 端到端）、**M3 主体批次**（`.moonwiki/state.json` v1、`update` 增量与 AC-4、变更/恢复/故障矩阵、L4 安全门禁、config/pricing/doctor、AC-8 发布构建）与 **M4 发布候选（v0.1.1）**（`coverage.md`/`coverage.json`/`.moonwiki/scope.json`、退出码裁决 4/7、`--max-pages` 与 scope glob、`--include`/`--exclude`/`--package`/`--exclude-package`/`--allow-large-repo`、`--source-token-env`、`update` compare 降级）已完成，门禁 `moon run scripts/gate.mbtx` PASS、**1538 项测试**；真实网络 L2（公开/私有 GitHub + Ark 模型）、L3 真实 judge 校准、B2 三平台 release 产物与干净安装、B3 私有远程+模型、真实 `update` 增量、跨进程锁与 staged kill/恢复均已验证并留下证据（[L2](m2-l2-evidence.md) / [L3](m2-l3-evidence.md) / [M4](m4-delivery.md)），但真实 committed 阶段 kill、磁盘满、企业代理/CA、MoonWiki 真实页面质量分与同口径基准等仍为 `unverified`（不得据此宣称）。交付明细见 [M2 第一批次交付记录](m2-batch1-delivery.md)、[M3 交付记录](m3-delivery.md) 与 [M4 交付记录](m4-delivery.md)。

## 项目方向与通用性说明

MoonWiki 面向 MoonBit 生态中的本地优先开发者工具，属于"代码理解与文档自动化"基础设施。其通用性体现在三方面：

- **输入通用**：支持 GitHub、GitLab、Gitee 与本地目录，公有/私有仓库均可；依赖识别覆盖 npm、Cargo、Go modules、Python pyproject 等常见清单。
- **架构通用**：核心为纯函数与注入式 SPI，同一套用例可服务 CLI、VS Code 插件与 Agent 工具链，不绑定具体模型或托管平台。
- **输出通用**：产物为标准 Markdown 与 JSON（页面、报告、索引），不引入私有格式，可直接进入现有文档与 CI 流程。

## 预期使用场景

1. **陌生开源仓库快速上手**：开发者输入仓库 URL，MoonWiki 生成包含概览、架构、模块与关键流程的多页 Wiki，附 Mermaid 架构图和文件/行号引用，帮助在阅读代码前建立整体认知。
2. **团队内部私有仓库文档**：成员对本地或私有仓库运行生成命令，Token 仅从环境变量读取且不进入日志、缓存与报告，产出可提交、可评审的架构文档。
3. **代码变更后的增量维护**：提交代码后运行 `mw update`，系统依据 manifest 与内容指纹只重算受影响页面，保护人工修改页面并在报告中标记"需复核"，避免每次全量重新生成。
4. **IDE 与 Agent 检索增强**：导出 BM25 检索索引，供 VS Code 插件或 Agent 工具在不调用模型的情况下定位仓库中的模块、符号与文档片段。

## 拟实现的核心功能

- `generate` / `update` / `validate` / `search` / `index` / `config` / `doctor` 七个用例门面；
- 基于 `evidence_id` 白名单的引用机制：模型只返回证据编号，由系统映射真实路径与行号并在写前校验；
- 确定性页面规划、范围收缩与 DAG 调度，页面结构不交由模型决定；
- 预算账本：每次模型/embedding 尝试先预留、后结算，单仓库设有硬性成本上限；
- 多页 Markdown、单文件输出、Mermaid 图与覆盖率/生成报告（`coverage.md`/`coverage.json`/`scope.json`）；
- 跨平台单二进制运行（Windows / macOS / Linux），允许调用系统 `git`。

## 项目性质与参考项目

本项目为**原创项目**，不是移植项目。设计阶段参考了 deepwiki-open、官方 DeepWiki、CodeWiki 等公开项目的产品形态与架构取舍，但未复制、移植或修改其代码。因此"移植项目参考项目名称、来源链接和许可证"一项不适用。

## GitHub 仓库与提交记录

仓库地址：https://github.com/hnlyxiaobing/moonwiki

截至 2026-12-12（M4 发布候选批次，含本提交），`main` 分支共有 **221 个提交**，覆盖契约冻结、核心实现、测试、平台适配器、端到端接线、质量门禁与文档交付。提交均为真实功能或工程记录，不存在空提交、重复提交或为凑数而做的无意义拆分。
