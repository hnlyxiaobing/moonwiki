# citation_acceptance —— ADR-010 离线引用验收夹具

本目录是 MoonWiki **ADR-010（引用可核对硬约束）** 的固定离线验收夹具，同时用作
README 30 秒演示的输入仓库。所有文件都是确定的：没有时间戳、网络请求、随机值或
机器相关路径；同一份输入在任意机器上得到逐字节一致的页面与报告。

## 目录结构

```text
scripts/testdata/citation_acceptance/
├── README.md            # 本说明（不是夹具仓库的一部分）
├── EXPECTED.md          # 30 秒 demo 命令与固定输出片段
├── repo/                # 演示输入仓库（可整体复制到临时目录做 git init）
│   ├── README.md
│   ├── moon.mod
│   └── src/{ledger,money,formatter,storage,report,entry}.mbt
├── replay/overview.json # fake/replay 模型返回的确定性 PageJson 响应
└── expected/overview.md # 默认 PageJson 协议渲染出的期望页面（逐字节）
```

## 固定行号与证据分块

`repo/` 共 8 个 eligible 文件、11 个证据分块（默认 200 行 / 8000 字节策略；文档按 ATX 标题边界切分，ADR-014）：

| 文件 | 行数 | 证据 id | 说明 |
|---|---:|---|---|
| `src/ledger.mbt` | 18 | `src/ledger.mbt#L1-L11` | 11 行模块说明（7,980 字节，独占第一块） |
| `src/ledger.mbt` | 18 | `src/ledger.mbt#L12-L18` | `add` 与 `double` 两个导出函数；引用目标 |
| `src/money.mbt` | 27 | `src/money.mbt#L1-L27` | 整数分金额换算与格式化 |
| `src/formatter.mbt` | 30 | `src/formatter.mbt#L1-L30` | 确定性文本工具 |
| `src/storage.mbt` | 30 | `src/storage.mbt#L1-L30` | 内存账本条目存储 |
| `src/report.mbt` | 18 | `src/report.mbt#L1-L18` | 汇总文本渲染 |
| `src/entry.mbt` | 12 | `src/entry.mbt#L1-L12` | 演示入口 |
| `README.md` | 20 | `README.md#L1-L6` | `# Ledger Demo` 章节（被引用） |
| `README.md` | 20 | `README.md#L7-L16` | `## Files` 章节 |
| `README.md` | 20 | `README.md#L17-L20` | `## Expected output` 章节 |
| `moon.mod` | 7 | 不作为引用目标 | 根清单（`Overview` 页） |

`src/ledger.mbt` 是专门做字节预算的：第 1–11 行合计 7,980 字节（含换行），再追加
第 12 行（37 字节）会超过 8,000 字节上限，因此第 12 行开始第二个分块。这样引用标签
固定为 `src/ledger.mbt:L12-L18`，相对锚点固定为 `#L12-L18`；在默认 `--out wiki`
布局下 `wiki/overview/overview.md` 渲染为：

```markdown
[src/ledger.mbt:L12-L18](../../src/ledger.mbt#L12-L18)
```

## 夹具清单（用于防止测试镜像与磁盘文件漂移）

| 文件 | 行数 | UTF-8 字节 | 校验和 |
|---|---:|---:|---:|
| `README.md` | 20 | 774 | `561771067` |
| `moon.mod` | 7 | 164 | `967538284` |
| `src/ledger.mbt` | 18 | 8072 | `31810499` |
| `src/money.mbt` | 27 | 526 | `451628186` |
| `src/formatter.mbt` | 30 | 491 | `950810279` |
| `src/storage.mbt` | 30 | 516 | `607652512` |
| `src/report.mbt` | 18 | 468 | `431926559` |
| `src/entry.mbt` | 12 | 335 | `545367464` |
| `expected/overview.md` | 96 | 6252 | `539023231`（正文 `716832083`；ADR-015 本地目录 `commit: "local-directory-no-commit"`） |

校验和为多项式滚动哈希：对每个 Unicode 标量值 `h = (h * 131 + (code + 128)) mod 1_000_000_007`。

## 测试如何消费夹具

- `src/app/usecases/citation_acceptance_test.mbt`（11 个测试）：app 包的 blackbox 测试无法
  import 文件系统，因此内嵌了 `repo/` 的逐行镜像，并用上表断言行数/字节/校验和；渲染正文的
  校验和必须等于 `expected/overview.md` 的正文校验和。除生成/回放/旧协议/validate 用例之外，
  该测试直接调用 `@document.validate_rendered_citations`，对生成页做正向审计并覆盖
  label 行号错配、label 缺行号、anchor 错配、删引用、伪造引用与裸 evidence id 负例。
- `src/cli/citation_acceptance_test.mbt`（8 个测试）：CLI 测试进程 cwd 为模块根，直接读取磁盘上的
  `repo/`、`replay/overview.json` 与 `expected/overview.md`，断言同一份清单校验和；
  覆盖默认 generate 页面与 `expected/overview.md` 逐字节一致、干净页 strict/普通 validate
  exit 0、anchor 篡改 exit 6；6 类“links/references/contract 仍通过、仅渲染审计拒绝”的篡改
  （label 行号错配、label 缺行号、删 claim 引用、删全部引用、正文裸 evidence id、伪造池内未
  IR 引用）在 strict 与普通 validate 均 exit 6，stderr 含
  `error: citation: overview/overview.md: <code> at <location>: <detail>`；
  `--output-format markdown` 在 generate/update 均 exit 2、模型 0 调用、FakeFS 无产物；
  旧协议 state（`prompt_version = "page-json@1"`）无人工修改时 update/generate 自动重生成并写
  新 token，人工修改旧协议页未 `--force` 时 update/generate exit 2、模型 0 调用、人工内容保留，
  `--force` 后重生成并写新 token。
- `expected/overview.md` 含全部 evidence-bearing block 的可见来源：claim/callout 行内引用、
  mermaid/table/code/list 的 `**图表来源**`/`**表格来源**`/`**代码来源**`/`**列表来源**`、
  citation 的 `**来源**`，以及页首 `**本文引用的文件**` 与每节末尾 `**本节来源**`。
- 两端共同锚定同一份内容：修改夹具必须同时更新镜像、replay 响应、expected 页面与文档。

## 维护规则

1. 不改行数/字节：任何 `repo/src/*.mbt` 的增删行都会移动分块边界或改变引用标签。
2. 若必须修改夹具：同步更新 `replay/overview.json`、`expected/overview.md`、
   `src/app/usecases/citation_acceptance_test.mbt` 中的内嵌镜像与清单常量、
   `src/cli/citation_acceptance_test.mbt` 的清单常量，以及本文件与 `EXPECTED.md`。
3. 输出必须保持固定：不得引入当前时间、随机数、网络访问或本机绝对路径；
   `generated_at` 使用确定性占位（CLI 为 `1970-01-01T00:00:00Z`）。
4. 开发期离线运行：`moon test` 前把 `TEMP`/`TMP` 指向独立目录（见 `EXPECTED.md`）。

## 相关位置

- ADR-010 与验收矩阵：`docs/decisions.md`（AC1 / AC4 / AC5 / AC6 / AC9）
- 渲染与审计实现：`src/core/document/`；发布门禁：`src/app/usecases/{generate,update,validate}.mbt`
- 30 秒 demo：见 [EXPECTED.md](EXPECTED.md)
