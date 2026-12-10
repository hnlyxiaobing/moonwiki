# M1-platform-git-001 自检清单

> 状态：**blocked 已解除**。ICR `M1-contract-spi-002` 将五类 SPI trait 改为 `pub(open) trait`
> （`api:spi@v2`，merge `7acbbd9`）；本包已补 `impl @spi.GitAccess` 并通过全部门禁。
> `platform/git` 只提供 `GitAccess` 一种能力，其余 4 类 trait 属 model / embedding / progress 适配器，
> 不在本包实现（避免无关占位实现）。

## A. 任务书 §5 验收项

- [x] §5.2 `moon test src/platform/git -v` 全部通过，本包 64 个用例（≥ 25），0 失败
- [x] §5.3 `moon check -d` 退出 0；`moon info` 生成 `pkg.generated.mbti`，相对 M1 删除行 = 0
- [x] §5.4 `moon run scripts/audit_deps.mbtx --root .` 退出 0（7 packages, 0 violations），import 仅 spi/model/标准库
- [x] §5.6 本任务差异（`git diff --name-only $(git merge-base main HEAD)..HEAD`）与 `paths_write` 求差集为空
      （字面 `main..HEAD` 含 main 侧后续任务书改动，见 report.md §3 第 6 行）
- [x] §5.1 `moon run scripts/gate.mbtx --task M1-platform-git-001 --base main` → `[GATE] PASS`
- [x] §5.5 `GitAccess` 五个方法均有**实现**与用例：`pub impl @spi.GitAccess for GitCliAccess`
      转发 5 个方法，并有 `spi_trait_test.mbt` 经 trait bound 调用全部 5 个方法
- [x] §5.7 `checklist.md` 全部勾选

## B. 职责边界（任务书 §2）

- [x] 创建 `src/platform/git/moon.pkg`，import 仅 `api/spi`、`core/model`、`encoding/utf8`
- [x] 未 import `app` / `cli` / 根 `api` / `eval`
- [x] `prepare` 仅本地 / bare：`rev-parse` + `ls-tree -r -l -z`；不执行 checkout、hook
- [x] `manifest` 分批（`next_batch`），includes / exclude / max_files / max_bytes 生效，超限报错
- [x] `read` 按字节上限截断，`truncated` 与上限正确；拒绝绝对 / `..` / 反斜杠 / 越界路径
- [x] `compare` 解析 `diff --name-status -z` 为 added / removed / modified（含 rename）
- [x] `churn` 按窗口统计路径与次数，窗口跨调用稳定
- [x] 命令执行器为包内注入类型，L0 全用脚本化假执行器，未依赖开发机 git 状态
- [x] 非零退出 / 输出不可解析 / 对象缺失映射为 `SpiError`，无 `panic` / `try!`
- [x] 每个 plumbing 调用前后检查 `CancellationToken`，取消返回 `Cancelled`
- [x] **取消缺口已声明**：冻结 `api:spi@v2` 的 `read` / `compare` / `churn` 无 token 参数，
      三者不响应取消，已在 report.md §5 第 9 条标注 unverified 并说明需 ICR；未修改 `api/spi`
- [x] manifest 指纹覆盖架构 §5.1 全部字段（path / kind / size / content_hash），仅 kind 变化即改变指纹
- [x] 子进程环境按 `git_environment_policy()` 过滤：丢弃 `GIT_*` 前缀并强制 `GIT_TERMINAL_PROMPT=0`，
      有真实子进程用例证明父进程 `GIT_DIR` 等毒值不可见
- [x] 凭据不出现在 argv / URL / 日志 / 错误；URL userinfo 脱敏有专门用例
- [x] 远程 `Source` 返回明确错误且不执行任何命令（不联网）
- [x] 公开类型与函数均有文档注释

## C. 平台差异夹具（架构 §13-11）

- [x] 符号链接（git mode `120000`）夹具：不跟随、不可读、带 skip_reason
- [x] submodule（git mode `160000`）夹具：不跟随、带 skip_reason
- [x] Windows 路径差异夹具：反斜杠 / 绝对路径 / `..` 均被拒绝
- [x] 大小写敏感夹具：include glob 大小写不匹配即不入选

## D. 构建卫生

- [x] `moon fmt --check` 通过（仅格式化本包）
- [x] 无 TODO / 占位 / 手工编辑 `.mbti`
- [x] 偏差已在 report.md §5 声明
