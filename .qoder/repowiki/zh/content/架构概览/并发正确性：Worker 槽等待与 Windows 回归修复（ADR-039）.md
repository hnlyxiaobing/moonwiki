# 并发正确性：Worker 槽等待与 Windows 回归修复（ADR-039）

<cite>
**本文引用的文件**   
- [decisions.md](file://docs/decisions.md)
- [project-status.md](file://docs/project-status.md)
- [product-spec.md](file://docs/product-spec.md)
- [system-architecture.md](file://docs/system-architecture.md)
- [development-guide.md](file://docs/development-guide.md)
- [worker_windows_regression.mbtx](file://scripts/worker_windows_regression.mbtx)
- [worker.mbt](file://src/api/session/worker.mbt)
</cite>

## 目录

1. [文档目标与范围](#文档目标与范围)
2. [决策背景：ADR-039 的定位](#决策背景adr-039-的定位)
3. [系统架构总览](#系统架构总览)
4. [Worker 进程与同步 HTTP 桥](#worker-进程与同步-http-桥)
5. [Windows 回归测试脚本](#windows-回归测试脚本)
6. [Worker 槽等待缺陷与修复](#worker-槽等待缺陷与修复)
7. [并发正确性断言](#并发正确性断言)
8. [依赖关系分析](#依赖关系分析)
9. [性能与默认行为](#性能与默认行为)
10. [故障排查指南](#故障排查指南)
11. [结论](#结论)

## 文档目标与范围

本文聚焦 ADR-039 所记录的并发正确性问题，尤其是 Windows 平台上真实 `mw.exe` 父进程、真实 `mw __worker` 子进程与同步 HTTP 桥之间的交互。它不讨论混合生成、检索索引、发布事务或模型评测基线本身，而是围绕以下问题展开：

- 原生多进程 worker 是否真的通过同步 HTTP 桥调用外部模型服务；
- 在 `--concurrency 1/2/4` 下，HTTP 请求是否按预期并发；
- 凭据是否通过继承环境变量到达 worker；
- report、state、wiki 输出是否与串行运行字节一致；
- `run_process_batch` 的 worker 槽等待是否存在提前取消的真实缺陷；
- 该缺陷如何被白盒回归和实机回归同时覆盖。

本文面向两类读者：一是需要理解并发 worker 实现细节的开发者；二是需要判断 ADR-039 验证边界、默认行为与回退策略的产品与维护人员。

## 决策背景：ADR-039 的定位

ADR-039 是 MoonWiki 并发授权验证的关键里程碑。它并不改变默认生成器、默认并发、协议 token 或 state schema，而是在 ADR-029 设计、ADR-038 落地的基础上，增加一条针对 Windows 实机的回归证据链。

从决策索引看，ADR-039 的核心结论包括：

| 维度 | ADR-039 记录的内容 |
|---|---|
| 平台 | Windows 本地 loopback mock HTTP 实机回归 |
| 进程模型 | 真实 `mw.exe` 父进程 + 真实 `mw __worker` 子进程 |
| 并发配置 | `--concurrency 1/2/4` |
| HTTP 在途峰值 | c1=1、c2=2、c4=3 |
| 输出一致性 | report、state、wiki 字节与串行运行一致 |
| 凭据路径 | 继承的 bearer token 到达 mock HTTP 服务 |
| 已修复缺陷 | `run_process_batch` slot 使用 `no_wait=true` 导致任务提前返回 `WorkerCancelled` |
| 回归方式 | 新增 process 层白盒回归 + `scripts/worker_windows_regression.mbtx` 实机回归 |
| 授权真实模型 | 当前配置 `glm-5.3-flash`，三包夹具，en，`--no-cache`，`max_output_tokens=16384`，单样本 |
| 未验证边界 | 多模型、多仓库、更高并发统计、真实外网 timeout/cancel/限流 |

项目状态文档进一步说明，Windows 实机回归观察到最大在途 HTTP 请求为 1/2/3，并确认继承 `MOCK_TOKEN` 的 Bearer 头到达 mock 服务；同时发现并修复了 `run_process_batch` slot 使用 `no_wait=true` 导致的真实缺陷，随后补充了 process 层回归。

产品规范将并发能力描述为 opt-in：默认 `--concurrency 1`，`2..4` 启用，大于 4 夹到 4，仅 `llm` 生成器；父进程保持计划、DAG、预算账本、事件序列、发布事务与 state 权威；worker 只执行同步 provider/HTTP 桥，凭据不进 argv、JSON、文件、日志、缓存或报告。

系统架构文档同样强调 ADR-039 已完成 Windows worker 本地 HTTP 回归、修复 `run_process_batch` 等待缺陷，并完成授权真实模型单样本对照；默认仍串行，多模型/多仓统计与外部故障边界未验证。

**本节来源**
- [decisions.md:43](file://docs/decisions.md#L43)
- [project-status.md:24-26](file://docs/project-status.md#L24-L26)
- [product-spec.md:635](file://docs/product-spec.md#L635)
- [system-architecture.md:10](file://docs/system-architecture.md#L10)

## 系统架构总览

ADR-039 涉及的运行时由四个关键部分组成：

1. **回归脚本**：创建确定性三包 fixture，启动 loopback-only 的 OpenAI 兼容 mock HTTP 服务，依次以 `--concurrency 1/2/4` 运行真实 `mw.exe`，并对输出做字节级比较。
2. **父进程**：解析 CLI、构建 Plan、构造首回合请求、reserve 预算、调用 `page_worker`。
3. **Worker 进程**：内部 `mw __worker`，读取 stdin JSON job，校验 auth，构建 ModelDispatcher，调用同步 provider 完成函数，写回 stdout JSON response。
4. **同步 HTTP 桥**：worker 内发起 HTTP 请求，mock 服务记录并发、Authorization 头、请求体，并返回 OpenAI 兼容响应。

```mermaid
graph TB
Script["回归脚本<br/>scripts/worker_windows_regression.mbtx"] --> Parent["父进程 mw.exe<br/>generate 与 page_worker"]
Parent --> Worker1["子进程 mw __worker<br/>concurrency 1"]
Parent --> Worker2["子进程 mw __worker<br/>concurrency 2"]
Parent --> Worker4["子进程 mw __worker<br/>concurrency 4"]
Worker1 --> Bridge["同步 HTTP 桥"]
Worker2 --> Bridge
Worker4 --> Bridge
Bridge --> Mock["loopback mock HTTP 服务<br/>127.0.0.1"]
Parent --> Output["report.json<br/>state.json<br/>wiki 输出"]
Script --> Output
```

**图表来源**
- [worker_windows_regression.mbtx:600-703](file://scripts/worker_windows_regression.mbtx#L600-L703)
- [worker.mbt:965-1060](file://src/api/session/worker.mbt#L965-L1060)

## Worker 进程与同步 HTTP 桥

Worker 的实现位于 `src/api/session/worker.mbt`。其设计要点如下：

- Worker 入口是内部子命令 `__worker`，不是公开 CLI 表面。
- 父进程通过绝对可执行路径启动 worker，并通过继承环境变量传递认证信息。
- Job payload 通过 stdin/stdout JSON 传输。
- 凭据不会出现在 argv、payload、文件、日志或报告中。
- 父进程是唯一权威：负责计划、DAG 调度、预算预留、事件序列分配与发布。
- Worker 只运行一次同步 provider completion，即现有 provider/HTTP 桥。

Worker 协议包含三个常量：协议名、认证名以及认证环境变量名。此外还有代理用户、代理密码、worker 二进制路径、worker 超时等环境变量键。

WorkerProviderConfig 承载 provider 配置，包括 kind、model、base_url、proxy、ca_bundle、timeout_ms、token_env、capabilities、api_version、deployment、proxy_username、proxy_password。其中 proxy userinfo 会被拆分，仅以内存形式传给子进程的环境变量，不会被序列化。

父侧通过 `ModelDispatcher::page_worker` 构建 PageWorkerRunner。它会检查 token_env 是否设置，计算 supervision timeout，组装 jobs，注入 WORKER_AUTH_ENV、WORKER_PROXY_USER_ENV、WORKER_PROXY_PASSWORD_ENV，然后调用 `@local.run_process_batch`。

```mermaid
classDiagram
class WorkerProviderConfig {
+String kind
+String model
+String base_url
+String? proxy
+String? ca_bundle
+Int32 timeout_ms
+String? token_env
+ModelCapabilities capabilities
+String api_version
+String? deployment
+String? proxy_username
+String? proxy_password
}
class WorkerJob {
+String auth
+WorkerProviderConfig config
+ModelRequest request
}
class ModelDispatcher {
+page_worker() Result[PageWorkerRunner, SessionError]
}
class PageWorkerRunner {
+make(runner) PageWorkerRunner
}
ModelDispatcher --> WorkerProviderConfig : "编码进 job"
ModelDispatcher --> PageWorkerRunner : "返回 runner"
WorkerJob --> WorkerProviderConfig : "包含"
WorkerJob --> ModelRequest : "包含"
```

**图表来源**
- [worker.mbt:36-56](file://src/api/session/worker.mbt#L36-L56)
- [worker.mbt:268-356](file://src/api/session/worker.mbt#L268-L356)
- [worker.mbt:965-1060](file://src/api/session/worker.mbt#L965-L1060)

### Worker 主流程

Worker 主流程大致分为四步：

1. 读取 `MOONWIKI_WORKER_AUTH` 环境变量；缺失时返回退出码 2。
2. 异步读取 stdin 全部内容，解码为 UTF-8 文本。
3. 解析 job，校验 protocol、auth、config、request。
4. 构建 ModelDispatcher，调用 provider_complete，编码 response，写入 stdout，返回退出码 0。

如果 job 格式非法或 auth 不匹配，worker 直接返回退出码 2。

```mermaid
flowchart TD
Start["Worker 启动"] --> ReadAuth["读取 MOONWIKI_WORKER_AUTH"]
ReadAuth --> AuthOk{"环境变量存在?"}
AuthOk --> |否| Exit2["返回退出码 2"]
AuthOk --> |是| ReadStdin["读取 stdin 全部数据"]
ReadStdin --> DecodeJob["解析 job JSON"]
DecodeJob --> JobOk{"job 合法?"}
JobOk --> |否| Exit2
JobOk --> |是| BuildDispatcher["构建 ModelDispatcher"]
BuildDispatcher --> ProviderCall["调用 provider_complete"]
ProviderCall --> EncodeResponse["编码 response"]
EncodeResponse --> WriteStdout["写入 stdout"]
WriteStdout --> Exit0["返回退出码 0"]
```

**图表来源**
- [worker.mbt:794-827](file://src/api/session/worker.mbt#L794-L827)

**本节来源**
- [worker.mbt:1-10](file://src/api/session/worker.mbt#L1-L10)
- [worker.mbt:12-49](file://src/api/session/worker.mbt#L12-L49)
- [worker.mbt:52-96](file://src/api/session/worker.mbt#L52-L96)
- [worker.mbt:794-827](file://src/api/session/worker.mbt#L794-L827)
- [worker.mbt:965-1060](file://src/api/session/worker.mbt#L965-L1060)

## Windows 回归测试脚本

`scripts/worker_windows_regression.mbtx` 是一个独立的 MoonBit 脚本，用于在 Windows 上对真实 `mw.exe` 进行并发回归。它的职责不是替代单元测试，而是端到端验证真实进程、真实 worker、真实同步 HTTP 桥与真实 CLI 参数的组合。

脚本的主要阶段如下：

| 阶段 | 行为 |
|---|---|
| 参数解析 | 要求 `<mw-exe>` 与 `<work-root>` |
| Fixture 准备 | 创建 `moon.mod`、README、alpha/beta/gamma 三个 package，初始化 Git 并提交 |
| Mock 服务 | 绑定 `127.0.0.1:0`，记录请求数、活跃连接、最大活跃连接、Authorization 头 |
| 串行运行 | 以 `--concurrency 1` 运行 `mw.exe generate` |
| 并发运行 | 以 `--concurrency 2` 与 `--concurrency 4` 运行 `mw.exe generate` |
| 输出比对 | 比较 c1 与 c2、c1 与 c4 的 wiki 树 |
| State 比对 | 比较 c1、c2、c4 的 `.moonwiki/state.json` |
| 成功条件 | 退出码 0、非 partial、至少 3 次 HTTP 请求、并发时最大活跃 ≥ 2、Bearer token 到达 |

Mock 服务会模拟 OpenAI 兼容 `/v1` 接口，解析消息中的 user 内容，生成带 heading、paragraph、claim 的 page JSON，并在响应前睡眠 250 毫秒，从而让并发请求真正重叠。

```mermaid
sequenceDiagram
participant Script as "回归脚本"
participant Server as "loopback mock HTTP 服务"
participant Parent as "父进程 mw.exe"
participant Worker as "子进程 mw __worker"
participant Bridge as "同步 HTTP 桥"
Script->>Server : 启动 127.0.0.1 : 0
Script->>Parent : concurrency 1/2/4 generate
Parent->>Worker : run_process_batch 提交 job
Worker->>Bridge : 同步 provider 调用
Bridge->>Server : POST /v1
Server->>Server : 记录 active/max_active/authorization
Server-->>Bridge : OpenAI 兼容 JSON
Bridge-->>Worker : ModelResponse
Worker-->>Parent : stdout JSON
Parent->>Parent : settle/release_unknown
Parent-->>Script : exit 0 + report/state/wiki
Script->>Script : 字节比对并断言
```

**图表来源**
- [worker_windows_regression.mbtx:600-703](file://scripts/worker_windows_regression.mbtx#L600-L703)
- [worker.mbt:990-1016](file://src/api/session/worker.mbt#L990-L1016)

**本节来源**
- [worker_windows_regression.mbtx:13-27](file://scripts/worker_windows_regression.mbtx#L13-L27)
- [worker_windows_regression.mbtx:342-430](file://scripts/worker_windows_regression.mbtx#L342-L430)
- [worker_windows_regression.mbtx:488-597](file://scripts/worker_windows_regression.mbtx#L488-L597)
- [worker_windows_regression.mbtx:600-703](file://scripts/worker_windows_regression.mbtx#L600-L703)

## Worker 槽等待缺陷与修复

ADR-039 明确记录了一个真实缺陷：`run_process_batch` 的 worker 槽使用了 `no_wait=true`，导致组提前取消任务，返回 `WorkerCancelled`。

这个缺陷之所以重要，是因为它影响并发正确性的核心语义：

- 父进程期望每个 job 对应一个结果；
- 如果槽位任务被提前取消，结果可能变成 `WorkerCancelled`；
- 上层会把这类错误映射为 `SpiError::Cancelled` 或 `SpiError::Provider`；
- 最终可能导致页面被记为 unknown、partial 或失败，而不是真实的 provider 错误；
- 在 Windows 上，由于进程调度、task group 生命周期与 IO 行为差异，这种缺陷更容易暴露。

修复方向是把 worker 槽的任务从“立即 detached”改为“等待完成”。这样：

1. 槽位任务的生命周期与 batch 生命周期对齐；
2. 只有 job 真正结束、超时、崩溃或被显式取消时，才返回对应错误；
3. `WorkerCancelled` 不再因为 task group 提前退出而误报；
4. 并发在途请求、stdout 长度限制、超时、崩溃等错误路径仍可被正确分类。

process 层的错误类型包括：

| 错误类型 | 含义 |
|---|---|
| WorkerSpawnFailed | worker 进程无法启动 |
| WorkerCrashed | worker 进程以非零码退出 |
| WorkerTimeout | worker 超过 supervision timeout |
| WorkerCancelled | worker 被显式取消 |
| WorkerOutputTooLarge | worker stdout 超出上限 |

父进程把这些错误统一转换为 `SpiError`，避免把 child stderr 或 prompt 内容泄露到警告中。

```mermaid
flowchart TD
Batch["run_process_batch 提交 jobs"] --> Slot["分配 worker 槽"]
Slot --> Spawn["启动 mw __worker"]
Spawn --> Run{"任务是否完成?"}
Run --> |正常完成| Collect["收集 stdout"]
Run --> |超时| Timeout["WorkerTimeout"]
Run --> |崩溃| Crash["WorkerCrashed"]
Run --> |显式取消| Cancelled["WorkerCancelled"]
Run --> |输出过大| Large["WorkerOutputTooLarge"]
Collect --> Map["映射为 SpiError 或 ModelResponse"]
Timeout --> Map
Crash --> Map
Cancelled --> Map
Large --> Map
Map --> Parent["父进程 reserve/settle/release_unknown"]
```

**图表来源**
- [worker.mbt:919-959](file://src/api/session/worker.mbt#L919-L959)
- [worker.mbt:990-1057](file://src/api/session/worker.mbt#L990-L1057)

**本节来源**
- [decisions.md:43](file://docs/decisions.md#L43)
- [project-status.md:25-26](file://docs/project-status.md#L25-L26)
- [worker.mbt:919-959](file://src/api/session/worker.mbt#L919-L959)
- [worker.mbt:990-1057](file://src/api/session/worker.mbt#L990-L1057)

## 并发正确性断言

ADR-039 的并发正确性不是单一指标，而是一组相互支撑的断言。

### 1. 真实 worker 进程参与

回归脚本通过 mock HTTP 服务的请求计数证明：`--concurrency 1/2/4` 确实触发了多次 HTTP 请求，且请求数量不少于 3。这排除了“并发只是父进程内部调度、没有真正进入 worker 与同步 HTTP 桥”的情况。

### 2. 并发请求重叠

当 `concurrency > 1` 时，脚本要求 `max_active >= 2`。Mock 服务在每个请求处理前后维护 `active` 计数器，并在每次请求前睡眠 250 毫秒，使并发窗口足够明显。若最大活跃仍为 1，则说明 worker 槽等待或批处理逻辑仍然串行。

### 3. 凭据到达 worker

脚本向 `mw.exe` 传入 `--token-env MOCK_TOKEN`，并在 extra_env 中注入 `MOCK_TOKEN=mock-token`。Mock 服务检查 `authorization` 或 `Authorization` 头是否为 `Bearer mock-token`。若未观察到，则断言失败。

这条断言验证的是凭据传递路径：CLI → 父进程 → 继承环境变量 → worker → provider → HTTP 桥 → mock 服务。

### 4. 输出字节一致

脚本对 c1、c2、c4 的 wiki 目录做递归排序后的相对路径与字节比对，并要求 `.moonwiki/state.json` 完全一致。这是并发等价性的强断言：即使 HTTP 请求顺序不同，最终页面、报告、state 也必须与串行运行一致。

### 5. 非 partial

脚本读取 `report.json` 的 `partial` 字段，若为 true 则失败。这说明 ADR-039 不仅要求“不崩溃”，还要求“完整生成”。

### 6. 退出码为零

任何 `mw.exe` 非零退出都会触发失败，并保留 stdout 与 stderr 片段。

```mermaid
flowchart TD
Start["开始回归"] --> C1["concurrency 1"]
C1 --> C2["concurrency 2"]
C2 --> C4["concurrency 4"]
C4 --> WikiCompare["wiki 字节比对"]
WikiCompare --> StateCompare["state.json 字节比对"]
StateCompare --> Requests{"HTTP 请求 ≥ 3?"}
Requests --> |否| Fail["失败"]
Requests --> |是| Active{"并发时 max_active ≥ 2?"}
Active --> |否| Fail
Active --> |是| Auth{"Bearer token 到达?"}
Auth --> |否| Fail
Auth --> |是| Partial{"report.partial = false?"}
Partial --> |否| Fail
Partial --> |是| Pass["PASS"]
```

**图表来源**
- [worker_windows_regression.mbtx:488-597](file://scripts/worker_windows_regression.mbtx#L488-L597)
- [worker_windows_regression.mbtx:600-703](file://scripts/worker_windows_regression.mbtx#L600-L703)

**本节来源**
- [worker_windows_regression.mbtx:488-597](file://scripts/worker_windows_regression.mbtx#L488-L597)
- [worker_windows_regression.mbtx:600-703](file://scripts/worker_windows_regression.mbtx#L600-L703)

## 依赖关系分析

ADR-039 的依赖关系可以分为三层：

| 层级 | 组件 | 依赖方向 |
|---|---|---|
| 测试层 | `scripts/worker_windows_regression.mbtx` | 依赖 `mw.exe`、文件系统、HTTP server、socket、process、env、json |
| 控制层 | `src/api/session/worker.mbt` | 依赖 SPI、本地进程、JSON、encoding、stdio、env、usecases |
| 契约层 | decisions.md、project-status.md、product-spec.md、system-architecture.md | 记录 ADR-029/038/039 的行为、默认值与未验证边界 |

回归脚本不直接导入 `worker.mbt`，而是通过真实 `mw.exe` 间接验证其对外行为。这是一种有意的设计：它验证的是 ABI 与运行时行为，而不是模块内部实现。

```mermaid
graph LR
Decisions["decisions.md"] --> ProductSpec["product-spec.md"]
Decisions --> ProjectStatus["project-status.md"]
Decisions --> SystemArch["system-architecture.md"]
ProductSpec --> Worker["worker.mbt"]
ProjectStatus --> Worker
SystemArch --> Worker
Worker --> Regression["worker_windows_regression.mbtx"]
Regression --> Binary["mw.exe"]
```

**图表来源**
- [decisions.md:43](file://docs/decisions.md#L43)
- [project-status.md:24-26](file://docs/project-status.md#L24-L26)
- [product-spec.md:635](file://docs/product-spec.md#L635)
- [system-architecture.md:10](file://docs/system-architecture.md#L10)
- [worker.mbt:965-1060](file://src/api/session/worker.mbt#L965-L1060)
- [worker_windows_regression.mbtx:600-703](file://scripts/worker_windows_regression.mbtx#L600-L703)

**本节来源**
- [decisions.md:43](file://docs/decisions.md#L43)
- [project-status.md:24-26](file://docs/project-status.md#L24-L26)
- [product-spec.md:635](file://docs/product-spec.md#L635)
- [system-architecture.md:10](file://docs/system-architecture.md#L10)

## 性能与默认行为

ADR-039 的授权真实模型对照是单样本，不构成统计结论。根据决策索引和项目状态，相关数据如下：

| 并发 | accepted | tokens | 墙钟 |
|---|---|---|---|
| c1 | 3/4 | 85,601 | 1066.9s |
| c2 | 4/4 | 72,763 | 743.7s |
| c4 | 4/4 | 74,910 | 580.2s |

相对于 c1，c2 墙钟下降约 30.3%，c4 下降约 45.6%。但 ADR-039 明确标注这是单样本非统计结论，不能据此宣称吞吐收益稳定成立。

更重要的是默认行为：

- 默认生成器仍为 `llm`；
- 默认并发仍为 `--concurrency 1`；
- 并发必须显式开启；
- 任何回归都可回退到 `--concurrency 1`；
- 多模型、多仓库、更高并发统计仍未验证；
- 真实外网 timeout、cancel、限流等故障边界仍未验证。

开发指南还记录了 Windows worker/同步 HTTP 桥本机回归的运行方式：先构建 native target，再运行回归脚本，传入 `mw.exe` 绝对路径与全新 work root。

**本节来源**
- [decisions.md:43](file://docs/decisions.md#L43)
- [project-status.md:25-26](file://docs/project-status.md#L25-L26)
- [product-spec.md:635](file://docs/product-spec.md#L635)
- [development-guide.md:8](file://docs/development-guide.md#L8)

## 故障排查指南

### 现象一：并发运行退出码非零

优先查看 `run.stderr.log` 与 `run.stdout.ndjson`。脚本会在非零退出时保留 stderr 前 2000 字符，便于定位 worker spawn、protocol error、provider error 或超时。

常见原因包括：

- `mw.exe` 路径无效；
- `--token-env` 指向的环境变量未设置；
- worker 进程启动失败；
- worker stdout 超限；
- worker 超时；
- worker 崩溃；
- job JSON 不合法；
- auth 不匹配。

### 现象二：并发时最大活跃仍为 1

如果 `max_active < 2`，说明 worker 槽等待或批处理逻辑没有真正并发。可能的根因包括：

- `run_process_batch` 的槽任务被提前取消；
- 并发度被夹到 1；
- 所有 job 串行排队；
- HTTP 桥或 provider 层阻塞了整个 batch。

修复后应重新运行 `scripts/worker_windows_regression.mbtx`，确保 `max_active >= 2`。

### 现象三：report.partial 为 true

partial 为 true 表示运行不完整。可能原因包括：

- 某个 worker 崩溃或超时；
- 某个请求缺少 usage；
- 页面截断；
- 并发竞争导致部分页面未完成。

此时应检查 stderr、report 与 state，并回退到 `--concurrency 1` 复现。

### 现象四：state.json 字节不一致

state.json 不一致意味着并发与串行不等价。可能原因包括：

- 事件顺序不稳定；
- 并发写入 state 时缺少确定性归并；
- 某个 worker 的结果被替换或丢失；
- 并发下 reserve/settle/release_unknown 顺序异常。

### 现象五：Bearer token 未到达 mock 服务

如果 mock 服务未观察到 `Bearer mock-token`，说明凭据传递路径断裂。可能原因包括：

- `--token-env` 未设置；
- 环境变量未继承；
- worker 未读取 `MOONWIKI_WORKER_AUTH`；
- provider 未携带 Authorization 头；
- 网络代理或中间层修改了请求头。

**本节来源**
- [worker_windows_regression.mbtx:488-597](file://scripts/worker_windows_regression.mbtx#L488-L597)
- [worker_windows_regression.mbtx:600-703](file://scripts/worker_windows_regression.mbtx#L600-L703)
- [worker.mbt:794-827](file://src/api/session/worker.mbt#L794-L827)
- [worker.mbt:919-959](file://src/api/session/worker.mbt#L919-L959)

## 结论

ADR-039 的价值不在于宣布并发已经完美，而在于用一组可重复的断言把并发正确性从“看起来能跑”推进到“可以验证”。

它验证了：

- Windows 上真实 `mw.exe` 父进程与真实 `mw __worker` 子进程能够协同工作；
- `--concurrency 1/2/4` 能够通过同步 HTTP 桥产生真实并发请求；
- 凭据通过继承环境变量到达 worker 与 HTTP 桥；
- report、state、wiki 与串行运行字节一致；
- `run_process_batch` 的 worker 槽等待缺陷已被识别并修复；
- 授权真实模型单样本对照显示 c2、c4 有墙钟下降，但不得推广为统计结论。

同时，它明确保留了未验证边界：多模型、多仓库、更高并发统计、真实外网 timeout/cancel/限流。默认行为也没有因此改变：默认生成器仍为 `llm`，默认并发仍为 `--concurrency 1`，任何回归都可回退到串行。

对于后续工作，建议优先关注：

1. 继续用 `scripts/worker_windows_regression.mbtx` 守护 Windows 实机行为；
2. 扩展真实外网故障矩阵，但需授权、预算与 ledger；
3. 在多模型、多仓库场景下验证并发等价性与失败隔离；
4. 保持 `--concurrency 1` 作为安全默认，直到统计证据充分；
5. 任何并发行为变更都应同时更新 ADR 索引、项目状态、产品规范与系统架构。