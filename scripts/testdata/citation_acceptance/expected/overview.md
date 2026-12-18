---
title: "Ledger Demo：离线引用验收示例"
slug: "overview"
order: 1
generated_at: "1970-01-01T00:00:00Z"
commit: "local-directory-no-commit"
model: "model-x"
language: "zh"
confidence: "high"
sources:
  - "README.md"
  - "src/entry.mbt"
  - "src/formatter.mbt"
  - "src/ledger.mbt"
  - "src/money.mbt"
  - "src/report.mbt"
  - "src/storage.mbt"
---

> **本文引用的文件**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)、[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)、[src/storage.mbt:L1-L30](../../src/storage.mbt#L1-L30)、[README.md:L1-L6](../../README.md#L1-L6)、[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)、[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)

# Ledger Demo：离线引用验收示例

**目录**

- Ledger Demo：离线引用验收示例
  - 项目概览
  - 核心组件
  - 快速开始

## 项目概览

Ledger Demo 是一个为 MoonWiki 引用验收而固定下来的离线示例仓库，根目录包含说明文档、模块清单和六个位于源码目录下的 MoonBit 文件。夹具不读取环境变量，不访问网络，也不依赖时钟或随机数，因此同一份输入在任意机器上都会得到逐字节一致的页面与报告。页面里所有事实性陈述都必须来自证据白名单中的源码片段，模型只能返回证据编号，真实路径、行号和链接全部由系统渲染器注入，模型无法自行制造路径、行号、链接或原始 HTML。本页用于验证默认 PageJson 协议下的引用可核对性：每条事实性断言都带有可见的路径与行号来源，页面中不出现裸露的证据编号，发布前的渲染产物审计会逐条核对标签、锚点与证据是否一致。任何缺失来源、错配行号、错配锚点或被删除的引用都会阻断发布，并在严格校验时以引用错误的形式报告出来。

Ledger 的公开算术入口位于第 12 至 18 行：add 返回两个整数之和，double 返回一个整数与自身之和。[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)

六个源文件各自职责单一：算术入口只做整数加法与翻倍，金额模块统一以整数分计算，存储模块用有序数组保存条目，报告模块拼装摘要，格式化模块提供确定性文本工具，入口文件把整个流程串起来。每个文件都很短，方便在阅读本页时直接对照源码核对行号；其中算术入口文件的前十一行是模块说明，真正的函数定义位于第十二至十八行，因此它的引用必须指向这个精确区间。

**本节来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)

## 核心组件

核心组件围绕账本数据流组织。下面的图表给出模块之间的调用关系，表格列出主要文件的职责，代码块展示入口如何把金额计算、算术入口与格式化函数组合起来，提示块说明夹具的离线边界。图表、表格、代码、列表、提示与来源块都携带证据编号，因此渲染后各自出现对应的来源行；本节末尾还会汇总本节实际引用的全部来源，页首则按路径去重列出整页引用的文件。

金额统一使用整数分表示，cents 把元换算为分，金额格式化函数输出稳定的文本。[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)

```mermaid
flowchart TD
Entry --> Ledger
Ledger --> Money
Ledger --> Report
Report --> Formatter
Report --> Storage
```

**图表来源**：[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)

| 文件 | 职责 |
| --- | --- |
| 算术入口 | 提供 add 与 double 两个整数函数 |
| 金额模块 | 以整数分为单位完成换算与格式化 |
| 报告模块 | 组合标题、条目与汇总文本 |

**表格来源**：[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)

```moonbit
fn main {
  let ledger = Ledger::make()
  ledger.put("coffee", cents(350))
  let total = add(cents(350), double(cents(50)))
  println(format_cents(total))
}
```

**代码来源**：[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)

> 警告：本仓库只用于离线验收：不要写入真实凭据或私有源码，也不要把夹具输出当作真实项目文档。[src/storage.mbt:L1-L30](../../src/storage.mbt#L1-L30)

**本节来源**：[src/money.mbt:L1-L27](../../src/money.mbt#L1-L27)、[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)、[src/entry.mbt:L1-L12](../../src/entry.mbt#L1-L12)、[src/storage.mbt:L1-L30](../../src/storage.mbt#L1-L30)

## 快速开始

复现验收结果只需要三步：先把夹具复制到一个临时 Git 仓库并完成初始提交，然后使用默认的 PageJson 协议生成本地 Wiki，最后运行严格校验确认引用、页面契约与渲染审计全部通过。生成流程不调用真实模型，离线测试通过录制与回放假实现返回固定页面，因此输出不含时间戳、随机值或网络响应。若篡改渲染页面中的标签行号、锚点行号或删除引用链接，严格校验会以退出码 6 失败并输出引用诊断；同理，尝试使用显式 Markdown 输出格式也会在调用模型前被拒绝。

验收夹具同时是 README 中三十秒演示的输入。演示输出与测试断言使用同一份固定内容，因此文档里的引用片段可以直接与渲染结果对照；如果后续修改了夹具文件，需要同步更新页面响应、期望片段和测试断言，并重新运行完整门禁。

1. 把夹具目录复制到临时位置，初始化 Git 仓库并完成第一次提交。
2. 运行生成命令，默认输出协议为 PageJson，产物落在本地 wiki 目录。
3. 运行严格校验命令，正常情况下期望退出码 0。
4. 篡改页面中的引用行号或删除引用后再次运行严格校验，期望退出码 6。

**列表来源**：[README.md:L1-L6](../../README.md#L1-L6)

**来源**：[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)、[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)

**本节来源**：[README.md:L1-L6](../../README.md#L1-L6)、[src/report.mbt:L1-L18](../../src/report.mbt#L1-L18)、[src/formatter.mbt:L1-L30](../../src/formatter.mbt#L1-L30)
