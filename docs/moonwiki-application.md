# MoonWiki 项目申报书

## 基本信息

- **项目名称**：MoonWiki
- **参赛者**：hnlyxiaobing（GitHub）
- **项目方向**：MoonBit 开发者工具 / 代码文档基础设施
- **是否为移植项目**：否，原创项目
- **GitHub 仓库**：https://github.com/hnlyxiaobing/moonwiki
- **开源许可证**：Apache-2.0

## 项目简介

MoonWiki 是一个用 MoonBit 编写的本地命令行工具：输入代码仓库，输出一套带文件和行号出处的 Markdown Wiki，代码改动后只更新受影响的部分。

MoonBit 生态长得很快，但帮人“读懂一个项目”的工具还很少。官方 moon doc 能从注释生成 API 文档，却说不清项目整体怎么运转、关键流程在哪、难点卡在哪。AI 让代码产出变快，作者却未必掌握项目的架构与细节；接手的人往往只能从头读起。据我们调研，这块在 MoonBit 生态中仍接近空白。

通用生态里已有 DeepWiki、deepwiki-open、CodeWiki 等探索，需求是真实的；但它们都不是 MoonBit 原生：DeepWiki 是在线服务，另外两个是通用工具，对 MoonBit 没有专门支持。这给 MoonWiki 留出了生态位。

MoonWiki 的差异是：MoonBit 原生、一个可执行文件、本地运行，私有仓库也能用；Wiki 落成 Markdown，可进 Git、评审和 CI；关键结论都能追溯到文件和行号，引用由系统核对；增量更新会保护人工修改，单仓库有成本上限。它让“理解项目”变成可积累、可检查的资产，补上 MoonBit 生态缺失的基础设施。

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

本项目为**原创项目**，不是移植项目。设计阶段参考了 [deepwiki-open](https://github.com/AsyncFuncAI/deepwiki-open)（MIT，社区版）、[官方 DeepWiki](https://deepwiki.com/)（闭源在线服务）与 [CodeWiki](https://github.com/FSoft-AI4Code/CodeWiki)（MIT）的产品形态与架构取舍，但未复制、移植或修改其源代码与素材，仓库中不包含上述项目的任何源码或资源。

参考项目的具体取舍：deepwiki-open 参考“仓库读取→分块检索→先定结构、再逐页生成”的短链路与本地持久化；官方 DeepWiki 参考“先索引、再生成，页面带架构图和源码跳转”的产品体验，其内部实现未公开，未照搬；CodeWiki 参考“依赖图→模块树→叶到根汇总、按模块增量更新”的分解方法与 CodeWikiBench 评测思路。

本项目以确定性控制面为骨架：页面规划、范围收缩、DAG 调度、预算账本和发布事务由代码决定，模型只写单页正文；引用校验以证据白名单为契约；产物是可提交的 Markdown/JSON 与可离线检索的 BM25 chunk 索引；`update` 支持增量重算和人工修改保护；MoonBit 原生单二进制，Windows/macOS/Linux 三平台发布。让计划与结构可复现，产物可评审、成本可控、可增量维护。
