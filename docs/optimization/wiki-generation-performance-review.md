# Wiki 生成性能优化：对抗性审查与分阶段实施报告

- 审查日期：2026-12-14
- 审查基线：`6ad32c5df07ba55b95f55c32166316d1ec60962b`
- 审查对象：用户提供的《100x 可达……》性能调查报告
- 适用范围：`mw generate` / `mw update` / `mw index rebuild` 的本地流水线、模型调度和索引正确性
- 本文性质：后续开发的设计与验收基线，不是性能已达标声明
- 本轮变更：仅新增本文；未修改产品源码，未重跑完整门禁或完整性能基准

## 0. 审查结论

**优化方向值得推进，但原报告只能证明“存在数量级巨大的本地优化机会”，不能证明“端到端 100x 已可达”。**

具体裁决如下：

1. `normalize_newlines` 是最高优先级、高置信的本地热点；快速路径和线性兜底方案合理。
2. 约 4700 秒是从小输入微基准按二次增长外推的估值，不是 4.74M 字符的完整实测；`98.7%`、非模型 `400x` 也都是估算。
3. `index rebuild` 的探针分解不能直接当作 `generate` 的完整本地基线；后者还包含模型前的首次读取、分块、BM25 和上下文构建。
4. 端到端公式误设了“8 页同波次并发”。当前架构默认并发为 4，调度器还要求根页面最后执行，因此原阈值 `L <= 38.7s` 不适用于当前 DAG。
5. 批量 Git 读取、复用 chunks、模型并发都很有价值，但分别存在冻结 SPI、进程/缓存生命周期、预算与确定性等设计约束，不能按“小改动”估算落地。
6. `skipped=80` 已由本轮代码与数量核对定位为 `EmptyLanguage`：不是 Windows 路径/大小写问题。该正确性修复会改变索引内容，必须与字节不变的性能提交分开。
7. 原报告遗漏了一个可测候选：`generate`、`update` 和 `rebuild_index` use case 构建后立即丢弃内存 BM25；只有 `search` 使用它。应先测量，再按需移除。

因此，后续开发应采用两个独立目标：

- **本地流水线目标**：以固定仓库、固定 commit 的 `index rebuild` 和离线 replay 验证，争取并证明至少 100x。
- **端到端目标**：在固定 DAG、并发、模型延迟、重试和质量口径下测量；100x 是条件性目标，不是对所有真实模型的承诺。

## 1. 证据等级与审查边界

本文使用以下证据标签：

| 标签 | 含义 |
|---|---|
| **S：源码确证** | 当前基线源码可直接确认的结构、调用或语义 |
| **P：外部探针实测** | 来自用户报告及 `mw-probe` / `mw-bench` 的数据，本轮未完整重跑 |
| **R：本轮只读复核** | 本轮通过只读源码检查、Git 查询和本地统计得到 |
| **E：推算** | 由微基准、复杂度模型或理想调度假设推导，不能写成实测 |

已检查的探针脚手架存在以下限制：

- `mw-bench/src/bench/main.mbt` 只保存了 LF-only 的 `normalize_newlines` 基准；未找到 chunks JSONL 和 Git batch 数字对应的可重复基准源码。
- newline 基准每个尺寸只运行一次，没有 warm-up、样本数、p50/p95 或冷/暖缓存记录。
- `IDENTICAL` 只在合成 LF-only 输入上检查，不能证明 CRLF、 lone CR、Unicode 和控制字符下完整等价。
- `prepare_publish` 内没有直接环绕 `normalize_newlines` 的计时探针；其定位依据是调用链、stage 未进入、CPU 特征和独立微基准，置信度高但仍属间接定位。

## 2. 原报告中被源码确认的事实

### 2.1 发布前归一化存在灾难性拷贝

- `src/platform/local/text.mbt:20-40`：`normalize_newlines` 逐字符执行 `out = out + ...`。
- `src/api/session/workspace_txn.mbt:670-707`：`prepare_publish` 对每个发布产物调用它。
- `src/platform/local/publish_txn.mbt:487-510`：stage 另有 `is_lf_only` 防线。

**S：成立。** 大字符串反复拼接是当前最危险的热点。

但“它纯粹是空操作”只对**已经 LF-only 的输入**成立。公共函数仍负责把 CRLF 和 lone CR 转为 LF；不能删除归一化，也不能用 stage 的拒绝语义替代当前 normalize 语义。

### 2.2 generate / update 之后重复导出索引

- `src/cli/persist.mbt:448`：generate 完成后调用 `session.export_index`。
- `src/cli/persist.mbt:923`：update 也做同样的事情，原报告漏掉了这一处。
- `src/api/session/index_export.mbt:147-204`：导出重新 prepare、读取、解码和分块。
- `src/app/usecases/generate.mbt:146-150`：模型前已经生成 chunks。

**S：成立。** 但可消除的是第二次 prepare/read/chunk，不是整个导出成本；JSONL 序列化、manifest 和发布仍需存在。

### 2.3 每次读取启动一个 Git 子进程

- `src/platform/git/git_access.mbt:349-389`：每次 read 执行 `git cat-file blob`。
- `src/platform/git/git_access.mbt:408-417`：查找 blob 使用线性扫描。
- `src/platform/git/command.mbt:481-520`：当前 `GitRunner` 是“一条同步命令、捕获输出”的抽象，没有流式或常驻进程接口。

**S：逐文件子进程成立；52x 仅是独立 Git 读取实验，不是集成收益。**

### 2.4 模型调用串行，全局上下文复用

- `src/app/usecases/generate.mbt:198-354`：ready 节点逐页执行。
- `src/app/usecases/generate.mbt:159`：所有页共享一个预构建全局 pack。
- `src/app/usecases/generate.mbt:570-644`：按包构建函数已经存在。
- `src/app/usecases/update.mbt:1632-1644`：增量路径已经按页使用它。

**S：代码事实成立。** “按包一定提高质量”和“模型一定 8x”不成立，见后文。

### 2.5 UTF-8 长度计算会分配

- `src/core/retrieval/chunk_split.mbt:94-99,172-174`：每行调用 `utf8.encode(text).length()`。

**S：每行一次编码分配成立。** 但“分块独占 8 秒”没有独立探针支撑。

## 3. 对关键结论的逐项反驳与修正

| 原结论 | 审查裁决 | 后续应使用的表述 |
|---|---|---|
| 4.74M 归一化约 4700 秒是实测元凶 | **高置信热点，但时间是 E** | 由 1.6M 的 539.016s 按二次模型外推约 4730s；必须在真实大输入上直接测量 |
| 超二次增长所以 4700 秒是下界 | **不成立** | 两个区间呈超二次，不足以证明更大输入的渐近下界；只能说二次外推给出点估计 |
| 归一化占 98.7% | **仅为估算占比** | 在外推模型中约占 98.7%，不是已完成运行的实测占比 |
| 快路径后 4.74M `<1ms` | **与自有数据不一致** | 1.6M 快路径 0.768ms，线性外推 4.739877M 约 2.28ms；stage 还会再扫描一次。应写“毫秒级” |
| stage 已有 LF 守卫，因此归一化可去掉 | **不成立** | prepare 当前会修复 CR；stage 只检查它收到的字符串。保留语义，增加 LF 快路径和线性 fallback |
| 非模型 `4760s -> 12s = 400x` | **目标模型，不是结果** | 12s 尚未由优化后的完整运行证明，且各优化收益有重叠，不能直接相加 |
| `4760 + 8L` 是 generate 基线 | **口径混用** | 该本地量主要来自 index rebuild；generate 需另加模型前首次读取/分块/BM25/上下文等 |
| P0-2 收益 `58s -> 0` | **夸大** | 仅第二次 prepare/read/chunk 可归零；序列化、manifest、内存交接和发布不归零 |
| Git batch 带来 52x | **仅限微基准范围** | 52x 是 530 次进程与一次 batch 的读取对比；集成后还需 decode、chunk、序列化和发布 |
| find_blob 每次固定扫描 530 条、总计 280900 次 | **上界被写成实数** | 命中会提前停止，只有 miss 扫全表；530×530 是一轮全读取的比较上界，不是精确计数 |
| 19 处字符串拼接都是同级 O(L²) 热点 | **过度泛化** | 它们是静态候选；输入是否有界、是否在大循环中、实际字符串实现和调用频率都需分别测量 |
| 分块耗时 8 秒，可再压数倍 | **未证实** | read+chunk 只有合计 55.0–78.6s；先分离 read/decode/chunk，再评估 utf8_len |
| 按包上下文一定提升质量 | **需质量实验** | 可能提高相关性，也可能丢失跨包依赖证据；根页面和架构页可能仍需要全局/依赖证据 |
| 模型阶段可 8x | **理想上界，不适用于当前默认调度** | 默认并发 4，root-last，且受 DAG 宽度、慢页、重试、限流和预算约束 |
| skipped=80 最可能是 Windows 路径问题 | **已被本轮复核否定** | 80 个非空未知语言文件与 skipped=80 精确闭合，根因是 EmptyLanguage |
| dry-run + mock + 1538 测试即可验证 | **必要但不充分** | dry-run 不覆盖 chunk/export/publish；1538 是历史基线，实际改动前后都必须重跑当前 gate |

另外，优化收益**不可线性叠加**。例如先做 Git batch 后，第二次 read/chunk 的 58 秒已经缩小，复用 chunks 的边际收益也随之下降。

## 4. 修正后的性能基线

### 4.1 已有数据应如何呈现

下表保留原调查价值，但纠正证据属性：

| 阶段 | 数值 | 属性与限制 |
|---|---:|---|
| git.prepare | 0.22–0.31s | P；外部探针 |
| manifest + snapshot | 约 2.5ms | P；外部探针 |
| read + chunk，530 eligible / 891 chunks | 55.0–78.6s | P；read/decode/chunk 未分离，波动约 43% |
| chunks.jsonl 构建 | 2.55–3.99s | P；含拼接与转义 |
| IndexManifest | 约 0.08ms | P |
| normalize_newlines(4,739,877 chars) | 约 4730s | **E**；由 1.6M/539.016s 二次外推 |
| index rebuild 总体 | 13m16s 未完成 | P；超时，不是完成基线 |
| Git batch / 逐文件 | 1.241s / 推算 64.8s | P+E；不是集成后的同口径阶段对比 |
| JSONL StringBuilder | 2525ms -> 40ms | P；需保存并复现基准，且用当前 891-chunk/4.74M 输入复核 |

不得再用“search 55s、rebuild 超时，所以差异全在 publish”作严格减法：`search` 还会构建并使用 BM25，而 `export_index` 路径不构建它，两者不是同一工作集。

### 4.2 新基准必须分开记录

1. **INDEX-LOCAL**：本地仓库、固定 commit、无模型、无网络的 `mw index rebuild`。
2. **GENERATE-REPLAY**：固定 Recording/Replay provider，固定响应和延迟，完整 generate/export/publish。
3. **GENERATE-REAL**：真实 provider 仅在明确授权的发布验证中使用，记录模型、revision、并发、重试、网络和缓存状态。

每条基准至少记录：源码 commit、目标仓库 commit、构建模式、OS/CPU/内存、冷/暖缓存、样本数、p50/p95 或中位数与范围、峰值 RSS、进程调用数、eligible/indexed/skipped/chunk 数、产物字节数和完整阶段分解。

## 5. 100x 的数学重算

### 5.1 本地 100x

唯一有效定义是：

```text
S_local = T_index_before / T_index_after
```

当前只有 `T_index_before > 796s` 的超时信息，没有完成值。因此：

- 若优化后为 15s，只能由该超时证明 `S_local > 53.1x`，不能证明 100x。
- 若想只凭 796s 超时证明 100x，优化后必须 `<7.96s`。
- 否则需让原始版本在同一环境完成一次，或使用经过真实大输入校准的阶段基线；不能用未校准外推值直接宣布达标。

### 5.2 端到端通用模型

设：

- `B`：优化前 generate 的全部非模型墙钟时间；
- `B'`：优化后的全部非模型墙钟时间；
- `L_i`：每页模型及重试的实际占用时间；
- `C`：并发上限；
- `D`：真实 DAG。

则：

```text
T_before = B + sum(L_i)
T_after  = B' + ScheduleCriticalPath(D, C, L_i)
S_e2e    = T_before / T_after
```

只有所有页同一个 ready 波次、等延迟、无重试、`C>=8` 时，才可简化为原报告的 `(B+8L)/(B'+L)`。

### 5.3 当前 root-last DAG 下的反例

`src/app/runner/scheduler.mbt:240-290` 规定根页面依赖所有非根页面。架构 §4.3/§8.1 规定默认模型并发 4。

为暴露原公式问题，暂时沿用其未验证假设 `B=4760s`、`B'=12s`，并假设 8 页含 1 个根页、其余 7 页同波次、每页等延迟：

| 调度情形 | 理想模型阶段 | 100x 对 L 的要求 | L=60s 时倍数 | L=120s 时倍数 | L 极大时上界 |
|---|---:|---:|---:|---:|---:|
| 原报告假设：无根约束，C=8 | L | <=38.70s | 72.78x | 43.33x | 8x |
| root-last，C=8 | 2L | <=18.54s | 39.70x | 22.70x | 4x |
| **root-last，默认 C=4** | **3L** | **<=12.19s** | **27.29x** | **15.38x** | **2.67x** |

这些数字仍只是说明性演算，不是性能预测。它们足以证明：**真实模型较慢时，仅做本地优化和页面并发不能保证端到端 100x。** 若必须在慢模型上也达到 100x，需要另行研究减少调用次数、复用已有页面/响应或降低模型延迟，并重新评估质量与成本，不能混入本轮字节不变优化。

## 6. 分阶段优化方案

### M0：先固化可重复基准与可观测性

改动原则：不改变输出。

- 把 newline、JSONL、Git batch 和完整 replay 基准保存为仓库内可重复入口，记录原始输出。
- 将 read、UTF-8 decode、chunk、BM25、evidence/context、JSONL、normalize、stage、digest、rename 分别计时。
- 将 skipped 拆为 `read_error` / `empty_text` / `empty_language` / `empty_hash` / `chunk_error`，诊断不得回显文件正文或凭据。
- 保存每个阶段的调用次数和字节数，避免只用墙钟猜测。

验收：同一二进制重复运行可复现；探针开关本身不明显改变数量级；基准输入形状和实际 530/891/4.74M 数据一致。

### M1 / P0-1：线性化 newline 归一化

建议实现：

1. 无 CR 时直接返回原 String。
2. 有 CR 时使用 StringBuilder，最好按切片批量写入普通区段，而非每字符创建临时 String。
3. 保留 `prepare_publish` 的 normalize 语义和 stage 的 LF 拒绝防线。

必须测试：

- 空串、纯 LF、CRLF、lone CR、尾部 CR、连续 CR、混合换行；
- ASCII、中文、非 BMP Unicode、控制字符；
- LF-only 输入对象/字节完全不变，所有输入与旧实现结果相同；
- 真实 4.74M LF 输入以及 CR-heavy fallback 都有基准。

验收：输出字节不变；归一化降至线性、真实大输入为毫秒级；当前完整 gate PASS。不得声称整个 publish 同为 `<1ms`。

### M2 / P0-3 + P2-1：批量 Git 读取与索引化 blob 查找

这是高收益但也是高设计风险项，需先交契约设计：

- 不得修改冻结的 `api:spi@v2`；若现有抽象无法承载，先阻塞并评审 additive 方案。
- 不得在 `prepare` 无条件预读全仓，否则 dry-run 和大仓库内存会回退。
- `GitRunner` 当前没有常驻进程能力；透明复用 `cat-file --batch` 需要解决进程生命周期、关闭、取消和错误恢复。
- 若采用一次性 batch，必须按累积大小分片；当前捕获上限是 8 MiB，4.23MB 样例不能代表一般仓库。
- 按二进制 `<oid> <type> <size>\n<bytes>\n` 协议解析，不能用文本行拆分 blob。
- 保持 path 校验、eligible 拒绝、byte_limit、truncated、缺失对象和错误分类不变。
- find_blob 可在 PreparedSnapshot 内构建 HashMap；它是顺带的复杂度修正，不单独宣称明显墙钟收益。

验收：与逐文件实现做差异测试，覆盖空 blob、二进制/NUL、非法 UTF-8、Unicode/空格路径、精确 limit、超限、缺失对象、批边界和取消；dry-run 不退化；完整索引产物字节不变；集成 benchmark 证明收益。

### M3 / P0-2：复用同一次运行的 snapshot 与 chunks

范围同时覆盖 generate 和 changed update。

前置条件：

- 通过 additive API/DTO 或内部 handoff 传递，不修改冻结 SPI。
- 首次分块必须保留 skipped 统计，不能只传 chunks；否则 manifest 的 `file_count`、`complete` 和 `partial` 会失真。
- 保证相同 source commit、inventory policy、chunk policy、排序和 language 首次出现顺序。
- 明确 chunks 生命周期和峰值 RSS；不得为了满足复用而无界保留更多整仓数据。
- no-change update 当前没有 chunks 可复用；若要跳过索引重写，需要另行验证已有索引的 provenance/完整性，不能复用空数组。

验收：固定 run id 下 `chunks.jsonl` 与 `manifest.json` 字节不变；第二次 prepare/read/chunk 调用为零；失败与 partial 语义不变；generate 和 update 都覆盖。

### M4 / P1-1：按热点重写序列化，不做“19 处大扫荡”

优先处理已测出 2.5–4.0s 的 `index_export`：

- JSON escape 和 JSONL 聚合使用线性 builder/切片。
- 保持字段顺序、转义风格、LF 结尾和 language 顺序。
- 其他静态候选必须在大输入上确实成为热点后再改，避免扩大回归面。

验收：使用当前真实 891 chunks / 4.74M 形状，保留中文、引号、反斜杠和所有 `<0x20` 控制字符用例；旧新输出逐字节比较；报告集成节省的秒数，而不是只报函数 63x。

### M5 / P1-2：按真实 DAG 做有界模型并发

默认以 4 为基准，不以 8 页同时运行作为验收前提。

必须保持：

- root-last 和其他 DAG 依赖；
- 每次 attempt 的 reserve -> complete -> settle/cancel，重试也独立预留；
- provider 不自重试，重试、退避、Retry-After 仍由 app/runner 管理；
- 计划序决定页面/report/publish 顺序，完成顺序不得影响产物字节；
- warnings、事件 seq、pages 等共享数组由单一编排者维护，worker 不并发修改；
- 紧预算下的准入顺序明确且确定；并发预留不得无意间改变页面集合；
- 取消后不再启动新任务，在途预留全部释放；
- 429/5xx/超时和慢页不会因无界并发放大；
- 不在已有 async 上下文嵌套同步 HTTP/event-loop bridge。若需要线程或新的 provider 能力，先做运行时设计评审。

验收：使用可控延迟 replay 验证实际并发数、DAG、critical path、确定性、预算、重试和取消矩阵；再按真实 provider 的速率限制测 p50/p95。模型阶段的 8x 只能作为理想上界，不能作为验收数字。

### M6 / P2-2：消除逐行 UTF-8 编码分配

先做独立 chunk benchmark。可用无分配方式计算 UTF-8 字节数，但必须与 `@encoding/utf8.encode(...).length()` 对 Unicode 全范围保持一致。

验收：chunk 边界、id、heading_path 和文本字节不变；覆盖中文、组合字符、非 BMP 和非法输入经 lossy decode 的情况；只有实测收益显著才合入。

### M7：按需构建 BM25

当前以下来源调用 `build_chunks_and_index*` 后丢弃 `_index`：

- `src/app/usecases/generate.mbt:146-150`
- `src/app/usecases/update.mbt:166-169,1522-1525`
- `src/app/usecases/index.mbt:54-58`

只有 `src/app/usecases/search.mbt:54-67` 使用该 index。

建议把“生成 chunks”和“构建内存 BM25”拆开，search 显式构建，其余路径不构建。此项为 **S：无效工作存在；收益未知**，须先测量再定优先级。验收为已有发布产物不变、search 命中与评分不变。

## 7. 独立的正确性与质量任务

### C0：修复 EmptyLanguage，停止静默漏索引 80 个文件

本轮只读统计结果：

```text
HEAD blobs=530, empty=0, nonempty=530
非空且 language_of 返回空串的文件=80
构成：41 .pkg + 25 .mbti + 8 .mod + 3 .mbtx
     + .gitattributes + .gitignore + LICENSE
```

代码链：

1. `src/platform/git/manifest.mbt:485-510` 对未知扩展名返回 `""`。
2. `src/core/retrieval/chunk.mbt:275-291` 以 `EmptyLanguage` 拒绝。
3. `src/api/session/index_export.mbt:177-200` 把它折入 skipped。

这与 `eligible=530 / skipped=80` 完全闭合，足以否定“仓库无空文件，所以主要怀疑 Windows 路径”的推断。

修复前需做产品裁决：

- 若这些文件应进入证据库，为其定义稳定语言标签，例如 MoonBit package/interface 专用标签或通用 `text`；不要继续让空语言流入 retrieval。
- 若某类文件不应索引，应在 inventory 阶段标记 ineligible 和明确 skip reason，而不是读取后再以 EmptyLanguage 丢弃。

**该修复会故意改变 chunks、文件计数、language 列表、证据和模型提示词。** 必须独立提交、独立评审，并在修复后重新建立性能基线；不得要求它与旧产物字节一致。预期在本仓库无其他错误时，`files_indexed` 从 450 恢复为 530，`partial` 从 true 变为 false，chunk 数从 891 增加。

### Q1：按包上下文是质量实验，不是字节不变优化

- 根页面可继续使用全局上下文。
- 包页面可试验“本包 + 直接依赖”的证据，而不是只保留本包。
- 需要评估重复 sanitize/select 的 CPU 成本，避免每页无缓存全扫 chunks。
- 用固定 replay 做结构回归，用 L3 rubric、断言支持度和人工抽样判断质量；不得仅以提示词更短推断质量更高。

## 8. 优先级与依赖

| 顺序 | 项目 | 当前证据 | 主要收益 | 风险/依赖 |
|---|---|---|---|---|
| 1 | M0 基准与阶段探针 | S/P | 防止继续错误归因 | 必须先做 |
| 2 | P0-1 newline | S+P，最高置信 | 消除外推数千秒热点 | 低，字节不变 |
| 3 | P0-3 Git batch + HashMap | S+P | 当前约数十秒读取开销 | 高，SPI/进程/8MiB/内存 |
| 4 | P0-2 chunks 复用 | S | 消除 generate/update 第二轮工作 | 中高，additive 契约/partial/RSS |
| 5 | P1-1 JSONL 线性化 | S+P | 当前约 2.5–4s | 低中，限定热点 |
| 6 | M7 按需 BM25 | S，收益未测 | 去除无效工作 | 低中，先测量 |
| 7 | P2-2 utf8_len | S，收益未测 | 可能降低 chunk CPU/分配 | 中，Unicode 等价 |
| 8 | P1-2 DAG 并发 | S | 模型墙钟，条件性收益 | 高，预算/确定性/运行时 |
| 独立 | C0 EmptyLanguage | **R，根因闭合** | 恢复 15% 文件与证据 | 输出有意变化，重新基线 |
| 独立 | Q1 按包上下文 | S，质量未知 | 可能提高相关性 | 需 L3，不算性能保证 |

P0-3 与 P0-2 的边际收益相互重叠；每完成一步都应重测，再决定是否按原估值继续。

## 9. 验收矩阵

### 9.1 每个性能提交都必须通过

1. 项目级 `moon fmt --check`。
2. `moon check --deny-warn`。
3. 当前完整 `moon test`，不得沿用“1538 已通过”的历史结论。
4. 依赖方向审计和可选覆盖率棘轮；统一使用 `moon run scripts/gate.mbtx`。
5. Windows 全仓测试前使用隔离 TEMP；避免 `_build` 并发锁和 WER 弹窗等既有工程坑。
6. 开发期只用离线 L0/L1、Recording/Replay，不调用真实外部模型或网络。

### 9.2 字节不变组

适用于 P0-1、P0-3、P0-2、P1-1、M7、P2-2：

- 固定 source commit、run id、generated_at、模型 replay、配置和输出目录。
- 比较完整 artifact tree，而不只比较单个函数输出。
- `chunks.jsonl`、manifest、report、state 和页面均保持预期一致；事件若允许并发完成，需先定义哪些顺序属于公开契约。
- 同时记录峰值 RSS，防止以内存暴涨换墙钟。

不适用于 C0 和 Q1；它们必须给出明确的预期 diff 与质量证据。

### 9.3 性能验收

- 使用 release native 构建，探针版和正式版分开报告。
- 冷/暖缓存分开；不得只选最好一次。
- INDEX-LOCAL 报告总墙钟及各阶段；GENERATE-REPLAY 另外报告模型 critical path 和实际并发。
- 若只有 796s 超时基线，倍数只能写成下界；证明 100x 需满足 `<7.96s`，或取得完成的原始基线。
- 端到端必须列出真实 DAG、页面数、C、每页延迟、重试和失败率；禁止只给 L 的单点理想公式。

## 10. 建议的开发任务边界

| 任务 | 建议写域 | 前置依赖 |
|---|---|---|
| PERF-00 基准与探针 | `benchmarks/**`、必要的非产物诊断与测试 | 无 |
| PERF-01 newline | `src/platform/local/text*.mbt`、对应 benchmark | PERF-00 |
| PERF-02 JSONL | `src/api/session/index_export*.mbt`、对应 benchmark | PERF-00 |
| PERF-03 Git batch | `src/platform/git/**`、必要 additive 契约设计 | PERF-00；契约评审 |
| PERF-04 chunks 复用 | app/api/cli 中经评审的 additive handoff 与 `persist.mbt` | 契约评审；skipped 统计 |
| PERF-05 按需 BM25 / utf8_len | 对应 usecases / retrieval 与测试 | 独立热点数据 |
| PERF-06 DAG 并发 | app/runner、app/usecases、经评审的平台执行能力 | 运行时与预算设计评审 |
| COR-01 EmptyLanguage | `platform/git/manifest`、retrieval/index 测试 | 独立提交，不与字节不变组合并 |
| QUAL-01 上下文范围 | `app/usecases/{generate,update}` 与 eval | C0 后重新基线，L3 质量评审 |

遵循“一任务一包、契约先行、评审与作者分离”；任何需要修改冻结契约才能实现的设计先置 blocked，不得自行改契约。

## 11. 可替代原报告结论的最终表述

> 当前最严重的已定位本地热点是发布前对大产物执行逐字符 newline 归一化。外部微基准显示其增长远超线性，但 4.74M 输入约 4730 秒仍是二次外推，不是完整实测。优先增加 LF 快路径和线性 fallback，随后通过批量 Git 读取、复用同次运行 chunks、线性 JSONL 序列化及移除无效 BM25 工作降低本地耗时。各项收益必须通过固定 fixture 的完整运行验证，且不可直接相加。
>
> 本地流水线获得 100x 以上提升具有现实可能，但当前尚无完成基线与优化后完整运行，结论为 unverified。端到端 100x 还受真实模型延迟、默认并发 4、root-last DAG、重试和限流约束，不能承诺。模型并发应作为独立高风险管理改动实施。
>
> `skipped=80` 已定位为空 language 对未知扩展名的拒绝，不是 Windows 路径问题。该正确性修复会扩大索引和证据集合，应独立合入并重新建立质量与性能基线。

## 12. 本轮未验证事项

- 未重新执行原始 13m16s 复现，也未等待原始版本完整跑完。
- 未重新运行 539s 微基准、Git batch 或 JSONL benchmark。
- 未实现任何优化，故没有优化后的 `12s`、`15s`、`100x` 或 `400x` 实测。
- 未运行完整 gate；本轮只有文档新增，没有产品代码变更。
- 未验证真实 provider 的质量、限流、费用和延迟；不得据此修改发布质量声明。
