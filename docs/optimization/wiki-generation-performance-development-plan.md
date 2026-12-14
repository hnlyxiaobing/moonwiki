# Wiki 生成性能修复开发方案

- 日期：2026-12-14
- 设计基线：`6ad32c5df07ba55b95f55c32166316d1ec60962b`
- 依据：[对抗性审查报告](wiki-generation-performance-review.md)
- 目标：删除无效工作、合并重复工作、线性化必要计算，并在不破坏质量与契约的前提下并行化独立模型调用
- 状态：可分阶段实施；批量读取、物化 handoff、模型运行时三处必须先过契约/设计门禁

## 1. 目标、非目标与完成定义

### 1.1 目标

1. 消除发布前大字符串归一化的超线性开销。
2. 一次运行只准备一次内容快照，只读取和分块一次；generate/update 不再为导出索引重复工作。
3. 将逐文件 Git 子进程改为按需、有大小上限的批量读取，旧路径保留回退。
4. 让 JSONL、UTF-8 长度计算等必要计算保持线性，产物字节不变。
5. 不再在 generate/update/rebuild_index use case 中构造未使用的 BM25。
6. 修复 80 个非空文件因空 language 被静默跳过的问题。
7. 在运行时可行性得到证明后，按真实 DAG 实现默认并发 4 的有界模型调度。

### 1.2 非目标

- 不通过减少页面、减少证据、降低索引完整率或改变模型输出语义来换取速度。
- 不修改冻结的 `api:spi@v2` 既有 trait；不修改 `docs/tasks/**`。
- 不在 `prepare` 阶段预读全仓，不把整仓原始 blob 无界缓存在内存。
- 不使用工作区文件替代 Git snapshot 内容，不牺牲 commit 一致性。
- 不在性能提交中顺便改变按页上下文范围；该质量问题独立评审。
- 不以微基准倍数替代完整运行的 100x 验收。

### 1.3 完成定义

一个任务只有同时满足以下条件才算完成：

- 当前基线完整 gate 通过；
- 预期不变时完整 artifact tree 字节一致，预期变化时有经批准的 diff；
- 性能计数证明无效工作已经消失，而不只是墙钟偶然变快；
- 峰值 RSS、错误、partial、取消和回退语义均经过测试；
- 性能证据已回填到本文的执行记录或后续交付文档。

## 2. 第一性原理：Wiki 生成的最小必要工作

设 `E` 为 eligible 文件数，`C` 为 chunk 数，`P` 为需要模型生成的页面数，`A` 为发布产物数。

冷启动 generate 的必要数据流应为：

```text
一次 source/snapshot 准备
  -> 一次 manifest 元数据枚举
  -> 图分析与页面计划
  -> 每个所需文件的内容最多读取一次
  -> 每个文件最多分块一次
  -> evidence/context
  -> P 次必要的模型 attempt（重试另计）
  -> 一次索引序列化
  -> 每个发布产物一次语义归一化、摘要和事务写入
```

其中，BM25 不是 generate 的必要工作：当前持久化的是 chunks + manifest，`search` 会在内存中构建 BM25。

### 2.1 当前工作与最小工作对照

| 工作 | 当前 | 最小目标 | 处理方式 |
|---|---|---|---|
| 发布 LF 内容归一化 | 逐字符复制，超线性 | 一次线性扫描；有 CR 时线性重建 | LF 快路径 + StringBuilder |
| generate 内容读取/分块 | 模型前一次，导出时再一次 | 一次 | 传递同次运行的 IndexMaterial |
| update 内容读取/分块 | changed update 同样重复 | changed update 一次；no-change 另议 | 同上，不伪造空 chunks |
| Git 内容读取 | 每文件一个子进程 | 每个有界批次一个短生命周期子进程 | 可选 bulk 端口 + batch + 旧路径回退 |
| blob 路径查找 | 重复线性扫描 | 预计均摊 O(1) 查找 | PreparedSnapshot 内 HashMap |
| JSONL 聚合与转义 | 大字符串反复复制 | 线性 builder | 只改已证实热点 |
| generate/update/rebuild_index 的 BM25 | 构建后丢弃 | 不构建 | 拆分 chunk 与 BM25 |
| 模型调用 | 全部串行 | 保持依赖的有界并发 | 先验证运行时，再实现调度 |
| 未知扩展名文件 | 读取后以 EmptyLanguage 丢弃 | 明确语言或明确 ineligible | 独立正确性修复 |
| 发布事务、digest、state-last | 必须保留 | 必须保留 | 不优化掉安全防线 |

### 2.2 不可破坏的约束

1. 性能改动不能改变 source commit、snapshot、chunk 和证据的对应关系。
2. `BudgetLedger` 必须保持每次 attempt 先 reserve、结束 settle/cancel；provider 不自重试。
3. 模型输出顺序只由计划决定，不能由线程完成顺序决定。
4. 发布事务的 stage、digest、journal、恢复和 state-last 语义不变。
5. 信任域不变：仓库配置不能提供 endpoint、凭据、代理或 pricing；凭据不能进入 argv、日志或缓存。
6. 开发验证只使用离线 L0/L1 和 Recording/Replay，不调用真实外部模型。
7. 依赖方向不变：core 纯函数；app 只通过注入 SPI；platform 实现 SPI；cli 只调用 api。

## 3. 目标数据流与契约设计

### 3.1 目标数据流

```text
GitAccess.prepare
  -> manifest / canonical snapshot
  -> graph / plan
  -> [dry-run：到此为止，不批量读取文件正文]
  -> 按批读取（仅需要的路径；每批有字节预算）
  -> decode + chunk 一次
  -> IndexMaterial { chunks, eligible, skipped }
  -> evidence / context / DAG 模型阶段
  -> GenerateReport + IndexMaterial
  -> 共享 index 序列化器
  -> IndexExport
  -> 现有 artifact/publish 流程
```

`search` 走独立分支：

```text
snapshot -> 按批读取 -> chunk -> 内存 BM25 -> search
```

`index rebuild` 的 CLI 物化路径使用同一读取、分块和序列化组件，但不构建无消费者的 BM25。

### 3.2 三个契约门禁

| 门禁 | 必须裁决的问题 | 未通过时的处理 |
|---|---|---|
| G-BULK | 是否允许新增独立、可选的 `BulkGitAccess` port 和 DTO；既有 `GitAccess@v2` 不变 | 保留逐文件读取，其他任务继续；不得硬改 v2 |
| G-HANDOFF | 是否允许新增 additive `generate/update_with_index` 与 app 内部 IndexMaterial | 不把 chunks 塞进旧 DTO；保留重复导出 |
| G-MODEL | 同步 provider 能否在目标运行时安全并发；重试、预算和关闭如何设计 | 模型保持串行，端到端 100x 标记 unverified |

这些门禁是设计评审，不是可跳过的形式步骤。任何需要改变既有契约的方案先置 `blocked`。

## 4. 具体改造设计

### 4.1 P0-1：newline 归一化线性化

**写域**：`src/platform/local/text.mbt`、`text_test.mbt`、对应 benchmark。

实现步骤：

1. 先遍历输入寻找 CR；不存在时直接返回 `text`。
2. 存在 CR 时使用 StringBuilder，保持现有 pending-cr 状态机：
   - CRLF -> LF；
   - lone CR -> LF；
   - 尾部 CR -> 尾部 LF；
   - 其他字符原样写回。
3. 不改 `prepare_publish` 的 normalize 语义，不删除 stage 的 `is_lf_only` 防线。
4. 不再把整个 publish 的时间描述为 `<1ms`；stage 和 digest 仍需线性处理内容。

测试设计：

- 保留现有 CRLF/CR 测试，并增加尾部、连续、混合 CR 和 Unicode 用例。
- 使用固定 golden vectors 对比旧实现的完整输出。
- 增加 LF-only 大输入的线性增长检查，以及 CR-heavy fallback 基准。
- 在真实 `chunks.jsonl` 大小输入上直接计时，避免只依赖小输入外推。

回滚：单提交 revert，无数据格式或状态迁移。

### 4.2 P0-3：按需、短生命周期的 Git 批量读取

**推荐方案**：新增可选 bulk 能力，每批启动一次 `git cat-file --batch`，发送该批 OID 后关闭 stdin；命令结束后解析输出。不要使用常驻 batch 进程。

**写域**：

- 契约：`src/api/spi` 中新增独立 bulk 定义，需 G-BULK；
- 平台：`src/platform/git/{command,git_access,manifest,stub}.mbt/c` 及测试；
- 注入：`src/api/session` 的 additive builder 和默认组装根；
- 消费：app/usecases 的分块读取器。

#### 4.2.1 Bulk port 语义

建议语义如下，最终名称以契约为准：

```text
read_many(snapshot, requests)
  -> 每个请求对应一个 Result[ReadOutput, SpiError]

request = { path, byte_limit }
```

约束：

- 输出必须与 requests 同序，调用方不能按完成顺序重排。
- 请求先做 path、snapshot 和 eligible 校验；平台内部通过路径查 OID，不接受模型或仓库提供任意 OID。
- 单个 missing/invalid 请求不能让整批其他文件丢失；进程级失败可以返回整批错误。
- 不记录正文、凭据或完整敏感诊断。

#### 4.2.2 批次规划

1. 先用 HashMap 建立 `path -> BlobRecord`，保留原路径校验和重复路径语义。
2. 按 snapshot 顺序收集本阶段确实需要的路径，不读取无需内容的其他文件。
3. 每批同时受“响应字节预算”和“请求数上限”约束。初始响应预算可设为 4 MiB，并计入响应头；最终常数由基准确定。
4. 单文件超过预算时走旧的单文件 read，避免破坏 8 MiB capture 和 truncation 语义。
5. 每批处理后只保留 chunks 和必要统计，再释放原始 blob；不能把所有批次响应同时留在内存。
6. dry-run 不进入 bulk 内容读取，保持其不读取全仓正文的性质。

#### 4.2.3 命令执行

- 为内部 `GitCommand` 增加 optional stdin；旧命令默认空 stdin，行为不变。
- 原生 capture 增加带 stdin 的入口：写入请求、关闭 stdin、并发读取 stdout/stderr，避免管道死锁。
- 继续直接执行 git，不经过 shell；沿用环境过滤、超时和进程树清理。
- 按二进制协议读取 `header -> size bytes -> LF`，禁止按文本行切分内容。
- EOF、缺 header、size 不符、额外字节、非零退出和 spawn 失败都必须显式报错。

#### 4.2.4 回退与关闭

- 未注入 bulk、单文件过大或 batch 基础设施不可用时，使用旧 `GitAccess::read` 逐文件路径。
- 一旦发现协议解析错误，不能把部分响应当完整数据；丢弃该批并回退或报错，由契约测试固定。
- 回退只用于恢复读取能力，不能静默把部分索引变成完整索引。
- 每条命令随 stdin EOF 和进程退出结束，不引入 Session 之外的常驻资源。

验收：

- Git 进程数从内容读取的 O(E) 降为 O(批次数)，用 scripted runner 精确断言。
- 覆盖空 blob、NUL/二进制、非法 UTF-8、Unicode 路径、limit 边界、超限、missing、坏 framing、取消和回退。
- 完整索引字节不变，dry-run 不发生全仓预读。

### 4.3 P0-2：用 IndexMaterial 复用同次运行结果

**推荐方案**：新增 additive 物化入口，不向现有 `GenerateReport` 强塞 chunks，也不改变旧 `Session::generate`。

#### 4.3.1 App 层

引入内部物化结果：

```text
IndexMaterial {
  chunks
  files_eligible
  files_skipped
}
```

- generate 非 dry-run 路径在首次分块时同时生成 chunks、eligible 和 skipped。
- 新增 additive `generate_materialized`，返回 `(GenerateReport, IndexMaterial?)`；dry-run 为 None。
- 原 `generate` 保持签名和返回值，可调用共享内部实现后丢弃 material，确保两条路径不会逐渐分叉。
- update 采用相同模式；no-change/dry-run 返回 None，继续现有行为，不能把空 chunks 当成有效索引。

#### 4.3.2 API/session 层

新增 additive `generate_with_index`：

- 返回现有 `GenerateReport` 和可选 `IndexExport`；
- 内部复用同一个 run token、取消注册和 services，不复制第二套业务编排；
- 使用 `GenerateOptions` 中已有的 run_id/source/inventory_policy 构造导出上下文；
- 抽取共享的 `index_export_from_material`，旧 `export_index_blobs` 和新路径都调用同一序列化/manifest 实现。

#### 4.3.3 CLI 接线

- generate 非 dry-run 优先使用 material 导出；material 缺失时才走旧导出。
- changed update 同样接线；no-change update 暂不跳过索引重写。
- 不在 CLI 中引用 app 私有类型或 platform 具体实现。

验收：

- 固定输入下 `chunks.jsonl`、manifest 与旧路径字节一致。
- 第二次 prepare/read/chunk 的调用计数为零。
- skipped、eligible、partial、complete 和 language 顺序一致。
- generate、changed update、dry-run、no-change 均有回归测试。
- 记录 chunks 生命周期延长后的峰值 RSS，不得超过架构资源上限。

### 4.4 P1-1：JSONL 线性序列化

**写域**：`src/api/session/index_export.mbt`、测试和 benchmark。

1. `export_json_escape` 改为 StringBuilder，逐字符写入，不再创建逐渐增长的 `out`。
2. `heading` 和 `chunks_jsonl` 聚合也使用 builder。
3. 保留字段顺序、转义规则、stable chunk order、language 首次出现顺序及 LF 结尾。
4. 其他静态字符串拼接候选不随本任务批量修改。

测试使用当前真实的 891 chunks / 4.74M 形状，并覆盖中文、非 BMP、引号、反斜杠及全部 `<0x20` 控制字符。旧新输出必须逐字节一致。

### 4.5 M7：按需构建 BM25

将 pipeline 拆成两个职责：

```text
read_chunks_tracked -> (chunks, skipped)
build_index(chunks) -> BM25
```

- generate/update/rebuild_index use case 只调用前者。
- `search` 在前者之后显式调用后者。
- 删除或收敛不再有消费者的旧包装，避免继续误用。

测试断言 generate/rebuild 路径的 BM25 构建次数为零，同时 search 的命中、顺序和评分保持不变。

### 4.6 P2-2：UTF-8 字节数无分配计算

1. 单独测量 decode、split、utf8_len 和 join 的耗时。
2. 若 utf8_len 仍是显著热点，改为按 Unicode scalar 累计 UTF-8 字节数，不创建编码后的 Bytes。
3. 与现有 `@encoding/utf8.encode(...).length()` 做属性测试，覆盖 ASCII、中文、组合字符、非 BMP 和 lossy decode 结果。
4. chunk 的行边界、id、heading_path、text 和 bytes 必须完全不变；收益不显著则不合入。

### 4.7 P1-2：模型并发的可行性与调度设计

模型调用在语义上彼此独立，但当前同步 HTTP bridge、共享 BudgetLedger 和事件数组并不支持直接多线程调用。本任务必须先做 runtime spike，再改生产调度。

#### 4.7.1 Runtime spike

在不使用真实外网和凭据的条件下验证：

- 两个受控同步 provider 调用能否在目标 native 运行时安全重叠；
- 是否触发嵌套 event-loop、fail-fast、连接或 provider 内部状态问题；
- worker 是否能只执行 `complete` 并返回结果，而不触碰 DAG、ledger、pages、warnings 和 seq。

若不能证明，生产模型保持串行，并记录阻塞原因；不得以“线程已经启动”视为成功。

#### 4.7.2 调度原则

通过 spike 后，采用“单一编排者 + 有界 worker”的设计：

- 编排者独占 DAG、BudgetLedger、重试策略、事件序列、pages、warnings 和发布状态。
- worker 只执行单次 provider attempt 并返回结果，不自行重试。
- 默认 `C=4`；每次只从 ready 集合按计划序领取不超过 C 的节点。
- root-last 不变；根页面只能在全部非根依赖 settled/cancelled 后运行。
- 每次 attempt 前由编排者 reserve，完成后由编排者 settle/cancel；重试也创建新的独立预留。
- 页面写入预分配的计划槽位或最终按计划序组装，完成顺序不影响 report/artifact 字节。
- 紧预算下按计划序准入，明确并发预留可能改变后续准入的语义。
- 取消后不领取新节点，并等待/收尾所有在途预留。

#### 4.7.3 重试与慢页

首版可采用“按 attempt 波次推进”：失败页进入重试状态，但不得绕过 Retry-After 和 backoff。若必须等待整波才能重试，要单独测量 retry-heavy 场景；不能接受时保持关闭，后续再引入非阻塞 retry gate，而不是首版就引入复杂定时器。

验收必须证明：

- 实际并发不超过 C，且 DAG 依赖不被破坏；
- 相同 replay 下完整产物与串行版本一致；测试 fake 必须按 page/request id 返回响应，不能依赖全局完成顺序，调用日志则在断言前按确定顺序整理；
- 429/5xx/超时、慢页、取消、预算不足和 Session close 均正确；
- 重试场景没有不可接受的 p95 回退；
- 没有重复 reserve id、遗失 settle/cancel 或完成顺序导致的非确定性。

### 4.8 C0：EmptyLanguage 正确性修复

**写域**：`src/platform/git/manifest.mbt`、相关 inventory/retrieval/index 测试。

1. 不再让未知扩展名返回空 language。
2. 建议显式映射：
   - `moon.mod` -> `toml`；
   - `moon.pkg` -> 稳定的 MoonBit package 标签；
   - `.mbti` -> 稳定的 MoonBit interface 标签；
   - `.mbtx` -> MoonBit 脚本标签；
   - 其余未知文本 -> 通用非空 `text`。
3. 若产品决定某类文件不应索引，应在 inventory 阶段标记 ineligible 和 skip reason，而不是读取后丢弃。
4. 保留 `ChunkInput::make` 对空 language 的防御性拒绝。

验收：

- 仓库 80 个未知语言非空文件全部有明确去向，不再出现 EmptyLanguage 静默跳过。
- 本仓库无其他读取错误时，`files_indexed=530`、`files_eligible=530`、`partial=false`；chunk 数允许增加，具体值以实测为准。
- 对 language 列表、manifest、chunks 和模型提示词的预期 diff 进行评审。
- 性能验收必须在此修复后的完整索引上重新运行，不能沿用少 15% 文件的旧数据。

### 4.9 Q1：按页上下文范围

本任务不与性能修复合并。建议：

- 根页面保留全局证据；
- 包页面试验“本包 + 直接依赖”的证据；
- 缓存可复用的 sanitize/select 中间结果；
- 使用固定 replay 做结构回归，使用 L3 rubric、断言支持度和人工抽样判断质量。

## 5. 实施顺序与依赖

```text
M0 基线/探针
  -> P0-1 newline
  -> C0 EmptyLanguage（独立提交）
  -> M0' 在完整索引上重建基线

M0 + G-BULK -> P0-3 Git batch + HashMap
M0 + G-HANDOFF -> P0-2 IndexMaterial（建议在 P0-3 后接线并复测）
M0 -> P1-1 JSONL
M0 -> M7 按需 BM25
M0 -> P2-2 utf8_len（先测量）

上述本地任务 + G-MODEL -> P1-2 runtime spike -> 有界调度 -> 默认开启评审
C0 -> Q1 按页上下文质量实验
```

newline 修复不等待 C0；最终性能签字必须包含 C0。批量读取和物化 handoff 可以独立设计，但合并后要重新测量边际收益，不能累加原估值。

## 6. 任务拆分与交付物

| 任务 | 写域 | 交付物 | 依赖/停止条件 |
|---|---|---|---|
| PERF-00 | benchmarks、必要诊断 | 可重复基准、阶段计数、原始结果 | 无；先建立当前基线 |
| PERF-01 | platform/local/text* | 线性 normalize、golden/Unicode 测试、实测 | PERF-00 |
| COR-01 | platform/git/manifest、相关测试 | 非空语言映射、530/530 索引回归 | 独立提交；产品裁决语言标签 |
| BULK-CONTRACT | api/spi additive 定义、契约测试 | bulk DTO/port、错误与顺序规范 | G-BULK；未批准则停止 |
| PERF-02 | platform/git、session builder、分块读取器 | stdin batch、HashMap、回退、进程计数测试 | BULK-CONTRACT；不得改变 v2 |
| HANDOFF-CONTRACT | app/usecases、api/session additive 定义 | IndexMaterial、物化入口、共享序列化接口 | G-HANDOFF |
| PERF-03 | generate/update、session、persist | 一次分块、零第二次读取、RSS 记录 | HANDOFF-CONTRACT；建议在 PERF-02 后复测 |
| PERF-04 | api/session/index_export* | 线性 JSONL、字节一致、真实形状基准 | PERF-00 |
| PERF-05 | app/usecases pipeline/index/search | 按需 BM25、零无效构建断言 | 独立热点测量 |
| PERF-06 | core/retrieval/chunk_split* | 无分配 utf8_len 或“不实施”结论 | 先测；Unicode 等价 |
| MODEL-SPIKE | 独立测试/基准，不接生产 | 并发可行性报告 | G-MODEL；失败即停止 |
| PERF-07 | app/runner、app/usecases、经评审的平台能力 | 有界 DAG 调度和完整矩阵 | MODEL-SPIKE；默认关闭直至通过 |
| QUAL-01 | generate/update context、eval | 按页证据质量实验 | C0 后新基线；独立评审 |

## 7. 测试与性能验收矩阵

### 7.1 功能回归

- [ ] 所有旧 `Session::generate/export_index` 调用保持原行为。
- [ ] 新 bulk 未注入时与旧路径一致；注入后每个请求的 path/limit/truncated/error 一致。
- [ ] generate/update/dry-run/no-change 的 material 有无均符合预期。
- [ ] partial、complete、eligible、indexed、chunk_count 和 language 顺序正确。
- [ ] 发布事务、恢复、state-last、手工编辑保护和预算守卫不变。
- [ ] C0 未知文件不再静默消失；Q1 未混入性能提交。

### 7.2 字节与确定性

- [ ] P0-1/P0-3/P0-2/P1-1/M7/P2-2 的完整 artifact tree 与基线一致。
- [ ] 固定 run id、generated_at、source commit、模型 replay 和配置。
- [ ] 并发模型页面的 report、pages、warnings 和发布顺序由计划决定。
- [ ] C0/Q1 只允许出现经批准的预期 diff。

### 7.3 性能计数

- [ ] newline 在真实大输入上直接计时，目标为毫秒级；超过 100ms 时继续 profile，不能直接签字。
- [ ] generate/changed update 第二次 prepare/read/chunk 为零。
- [ ] generate/update/rebuild_index use case 的 BM25 构建为零。
- [ ] 内容读取 Git 进程数与批次数一致，而不是与文件数一致。
- [ ] dry-run 不触发正文批量预读；峰值 RSS 符合架构上限。
- [ ] 每个任务分别报告节省量，合并后重新测量，不累加微基准倍数。

### 7.4 100x 判定

- INDEX-LOCAL 的初始工程目标可设为 `<15s`，但它不自动等于 100x。
- 若仅有 796s 超时基线，必须 `<7.96s` 才能证明 `>100x`；否则取得原始版本完成基线。
- C0 后以完整 530 文件索引重新建立 `T_before/T_after`，同时保留 LEGACY-PARTIAL fixture 用于字节回归。
- 端到端报告必须列出真实 DAG、C、页面数、模型延迟、重试、失败率和质量；不能继续使用 `L<=38.7s` 的旧理想公式。

## 8. 风险、回滚与停止条件

| 风险 | 预防 | 回滚/停止 |
|---|---|---|
| bulk 修改冻结 SPI | 新 port 独立评审，旧 trait 不变 | G-BULK 未过即停止 |
| batch 管道死锁/坏 framing | 写 stdin 与读 stdout 并发；严格二进制解析 | 丢弃坏批，保留旧 read 回退 |
| 大文件内存放大 | 响应预算、逐批释放、超大文件旧路径 | RSS 超限则停止合入 |
| material 延长 chunks 生命周期 | 明确作用域、测 RSS、共享序列化 | 回退旧 export，不影响页面产物 |
| 并发导致预算/顺序错误 | 单一编排者、attempt 级预算、计划槽位 | 默认关闭或 revert；不牺牲正确性 |
| C0 改变输出 | 独立提交、预期 diff、独立质量评审 | 不与性能改动混合 revert |
| 为追求 100x 降低证据完整性 | C0 后才能最终性能签字 | 禁止用部分索引速度冒充完整结果 |

## 9. 推荐的实际执行批次

1. **第一批：可独立回滚的急救**：PERF-00 -> PERF-01。先消除最大热点并取得完整本地基线。
2. **第二批：正确性闭环**：COR-01，随后重建完整索引基线。
3. **第三批：本地流水线**：PERF-04、PERF-05 可先做；BULK-CONTRACT -> PERF-02；HANDOFF-CONTRACT -> PERF-03。每合并一项就重测。
4. **第四批：剩余 CPU 热点**：PERF-06 只在独立测量支持时实施。
5. **第五批：模型调度**：MODEL-SPIKE -> PERF-07；未通过运行时和预算矩阵前不默认开启。
6. **独立质量批次**：QUAL-01，在完整索引和新性能基线上评估，不计入字节不变优化收益。

每个批次结束都执行统一 gate：`moon run scripts/gate.mbtx`，并按项目要求使用隔离 TEMP、避免并发构建和 Windows WER 弹窗。最终交付必须附原始性能输出、产物 diff 和未验证项，不能只提交代码。
