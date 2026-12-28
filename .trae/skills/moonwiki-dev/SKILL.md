---
name: moonwiki-dev
description: MoonWiki（MoonBit CLI）开发、评审或发布改动时使用。唯一规则入口是根 AGENTS.md；本文件只保留指针，不复制易变状态与数字。
---

# MoonWiki 开发规则

唯一入口是根 [AGENTS.md](../../../AGENTS.md)：依赖方向、信任域/安全、预算/状态、冻结契约、开发期禁网、精简流程、门禁与工程坑位均以它及其链接为准。

- 先读 `AGENTS.md`，再读相关源码/测试/`.mbti`，按最小范围改动；文档默认只改相关的一个文件，受控基线按 ADR-021 规则。
- 快速循环 `moon check --deny-warn`/`moon test -p <pkg>`；交付前运行唯一完整门禁 `moon run scripts/gate.mbtx`（Windows 先设独立外部 TEMP；完整门禁要求干净工作区，必要时显式 `--allow-dirty`）。
- 不在此处维护状态数字、发布证据或 `unverified` 清单；它们只维护在 [docs/project-status.md](../../../docs/project-status.md) 与 [docs/decisions.md](../../../docs/decisions.md)。
