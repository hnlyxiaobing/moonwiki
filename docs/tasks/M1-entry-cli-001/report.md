# M1-entry-cli-001 交付报告

- 任务：实现 CLI 命令分发、参数解析与退出码映射（src/cli）
- 分支：`task/M1-entry-cli-001`
- 工作树：`.worktrees/M1-entry-cli-001`
- 里程碑：M2（M1 已提交 `9ee4b1d`；M2 源码提交 `03f968e`）

## 1 上游契约核对

- `requires` 以任务 frontmatter 为准：`api:session@v2`（§3 正文误写 v1，见 §5 偏差）。实现全程按 v2 签名核对。
- `@session` 门面（均接受 `(options, RunControl[P, C])`）：`generate` / `update` / `rebuild_index` / `search` / `validate`，与调用点一致；`Session::open_default(model, provider, language) -> Self`（非 Result）；`RunControl::make(progress, cancel)`。
- `@spi`（v2 边界）：`ProgressSink::emit -> Result[Unit, SpiError]`；`RunEvent::make(kind, run_id, sequence, payload, timestamp_ns)` 与 `RunEventPayload` 枚举（`Text` / `Stage` / `Usage` / `Metric` / `Error`）；L0 注入用 `RecordingProgressSink` / `FakeCancellationToken` / `FakeGitAccess` / `RecordingModelProvider` / `RecordingEmbeddingProvider`，均来自 `@spi`。
- DTO 字段（以实现核对的 `.mbti` 与 `src/app/usecases/dto.mbt` 为准）：
  - `ValidateReport{ run_id, merged, page_results, is_ok, unverified }`（无 `issues`/`warnings`）。
  - `PageValidationResult` 字段为 `is_ok`（非 `success`）。
  - `SearchHit.score` 为 `Double`；`SearchReport{ run_id, query, hits, index_chunk_count, partial }`。
  - `IndexReport{ run_id, snapshot, chunk_count, files_indexed, files_eligible, partial }`。
  - `ValidateOptions{ run_id, pages, snapshot, evidence, allowed_paths }`；`ValidatePageInput{ page_id, markdown, ir_json }` 未被 `@session` 重导出，经 `pages` 字段字面量推断构造（`.map`）。
  - `UpdateReport.no_change` 为 `Bool`（不计入 Int 计数器）。
- 结论：冻结契约一致，未发现缺陷，无需 ICR。`audit_deps` 通过（cli 仅 import `@session` / `@spi` / stdlib）。

## 2 实现内容

M1（提交 `9ee4b1d`）已交付：命令分发骨架、退出码映射表、`generate`/`update`、L0 退出码用例。

M2（本交付，提交 `03f968e`）：

- `args.mbt`：全量命令面 `Version | Help | Generate | Update | Init | Validate | Search | Index | Config | Doctor`；`--json`/`--verbose` 可在子命令前后出现；手写 `parse_int32`（无 stdlib 解析器）。
- `exit_codes.mbt`：新增 `ValidationIssues`（退出码 6）并接入 `exit_code_of`；新增 `classify_validate_outcome(is_ok)`。
- `fs.mbt`：`FileSystem` trait（`read_file` / `write_file` / `list_dir` / `exists` / `mkdir_p`）+ `FsError{ NotFound, IoError, InvalidPath }`；`RealFileSystem`（native 支撑）与 `FakeFileSystem`（内存，返回 backing 数组供 L0 种子/检视）；构造器 `real_file_system()` / `fake_file_system()`。
- `stub.c`：native FFI 文件 IO（跨平台；路径校验 NUL/控制字节）；经 `moon.pkg` 的 `options("native-stub": ["stub.c"])` 注册。
- `json.mbt`：`ndjson_of_event`（5 种 payload）；`run_finished` 摘要构造器（generate / validate / search / index）；`JsonProgressSink`（同步写，失败返回 `Err(Sink)`，事件不丢弃）；公开 `json_object` / `json_string` / `json_bool`。
- `commands.mbt`：`run_init` / `run_validate` / `run_search` / `run_rebuild_index` / `run_config` / `run_doctor`；`config` 内置微型 TOML 读写；`config set` 执行信任域红线（拒绝 `base_url` / `api_key_env` / `proxy` / `pricing` 赋值及 `[model]` 段 → 退出码 2）；`INIT_TOML` / `PRICING_TOML` 不含被禁键赋值；`print_usage` 列全命令。
- 可执行包 impl 可见性适配：可执行包自身的 trait impl（`FakeFileSystem: FileSystem`、`JsonProgressSink: ProgressSink`）对黑盒测试目标不可见 → 在包内新增包装函数 `run_generate_json_capture` / `run_rebuild_index_json_capture` / `run_search_json_capture` / `run_validate_json_capture` / `run_validate_fake` / `run_init_fake` / `run_config_fake` / `run_doctor_fake`，L0 经这些包装调用；同时使 impl 被引用以通过 `-d` 死代码检查。
- `cli_test.mbt`：M2 全量 L0（全命令解析、init/config/doctor/validate e2e、`--json` NDJSON 契约、usage 序列化、退出码映射）。

## 3 验收命令与实测结果

| # | 命令 | 结果 |
|---|---|---|
| 1 | `moon check -d` | 通过，0 错误；仅 `src/eval` 与 `src/cli` 两条既有的 blackbox-test-input 提示（非错误，M1 基线即存在，不晋升为错误） |
| 2 | `moon test` | `Total tests: 956, passed: 956, failed: 0.`（M1 基线 934，M2 新增 22） |
| 3 | `moon fmt src/cli` 后 `moon fmt --check`（全仓） | 通过，exit 0，无 diff |
| 4 | `moon run scripts/audit_deps.mbtx --root .` | 随 gate 执行通过 |
| 5 | `moon run scripts/gate.mbtx --task M1-entry-cli-001 --base main` | 末行 `[GATE] PASS`（原文见下） |

Gate 原文（worktree 绝对路径内运行，含隔离信息）：

```
[INFO] isolation: worktree (git-dir `D:/MoonBit/moonwiki/.git/worktrees/M1-entry-cli-001`)
[PASS] fmt --check
[PASS] check --deny-warn
[PASS] test
[PASS] dependency audit
[INFO] whitelist diff base: merge-base(main, HEAD) = e647c38f553d9f2de6393b127e020dd8ef7710fa
[PASS] whitelist audit (10 changed files, all within paths_write)
[SKIP] coverage ratchet (no --coverage-max given)
[GATE] PASS
```

## 4 关键决策

- native `stub.c`：`moonbitlang/core/fs` 在本工具链不可用（E4192），改用 C FFI + `options("native-stub")` 实现 `RealFileSystem`；路径写入前校验 NUL/控制字节。
- `FileSystem` trait：使 `init`/`config`/`doctor`/`validate` 的文件访问可注入，L0 用内存 `FakeFileSystem` 做确定性测试。
- 可执行包 trait impl 不可见 → 包内包装函数模式（详见 §2），既解决黑盒测试构造问题，又消除 `-d` 未用 impl 警告。
- `UInt16.to_string()` 渲染十进制码点而非字形：`json_escape` / `hex2` / `sub` / `drop_prefix` / `first_segment` 统一改用 `for c in s`（`Char`）+ `c.to_string()` 构造字符串；纯数值比较仍可直接用 `s.at(i)`（`UInt16` 与 Char 字面量比较）。
- JSON 数值字段不加引号（如 `committed_tokens:0`），保持合法 JSON 数值。

## 5 偏差声明

- `GenerateOptions` 的 `budget` / `scope` / `source_link_mode` / `snapshot` 为 core/app 类型且无原始 setter：CLI 解析 `--max-tokens` / `--max-cost` / `--scope` / `--source-links` / `--snapshot` 仅作前向兼容保留，当前取默认值（契约未提供构造入口）。
- `update` 基线快照：冻结 v2 契约未提供 previous-state 加载器，`update` 经零模型 `rebuild_index` 获取基线快照；真正基于持久化状态的增量更新待契约新增。
- `validate` `evidence = []`：引用校验跳过（契约未暴露 evidence 构造/加载）；快照经 `rebuild_index` 获取，页面经 fs 从 wiki 目录读取。
- `doctor` 离线：cli 不能 import platform，且无进程派生 SPI；`doctor` 仅用 `fs.exists(".git")` + `@env.get_env_var`。
- 任务书 §3 正文 `requires` 写 `v1`、frontmatter 写 `v2` —— 以 v2 为准（实现与 handoff 均按 v2）。
- `--json` 为同步直写（无有界队列/背压）：架构 §5.5 提及慢消费者用有界队列与背压；当前 `JsonProgressSink` 同步写，写失败返回 `Err` 使调用方可见，未实现有界队列（L0 单线程消费，无背压需求）—— 记录为已知简化。
- 上游当前不构造 `RunEventPayload::Usage`（`src` 内无构造点），故 `generate` 不产出 usage 事件；CLI 的 `ndjson_of_event` 已正确实现 Usage 序列化（经合成事件 L0 验证），上游一旦发出即被转发，不丢弃。

## 6 结论

M2 完成：全命令面、`--json` NDJSON、退出码映射、L0 契约测试均交付；`moon check -d` 零错误，`moon test` 956/956 通过，`gate --task` 末行 `[GATE] PASS` 且隔离为 worktree。无未解决 blocker。
