---
kind: configuration_system
name: MoonWiki 配置系统：分层信任边界与 TOML + CLI + 环境变量三层合并
category: configuration_system
scope:
    - '**'
source_files:
    - src/cli/project_config.mbt
    - src/cli/user_config.mbt
    - src/app/usecases/config.mbt
    - src/cli/args.mbt
    - src/api/session/accessors.mbt
    - src/api/session/assembly_trusted.mbt
    - src/platform/local/network_config.mbt
    - src/platform/git/remote_config.mbt
---

## 1. 采用的方案

MoonWiki 没有引入外部配置库，而是用 MoonBit 自实现了一套轻量级 TOML 子集解析器 + 命令行参数 + 环境变量的三层配置合并机制。核心设计围绕「信任域（trust domain）」展开：仓库内的 `.moonwiki.toml` 被视为不可信输入，用户级配置文件 `~/.moonwiki/config.toml` 是可信来源，CLI 显式参数优先级最高。

- TOML 解析：`src/cli/project_config.mbt` 内嵌一个仅支持 `[section]`、`key = scalar`、`key = ["a","b"]`、行尾 `#` 注释的最小解析器（`pc_*` 系列函数），不依赖第三方 TOML 库。
- CLI 参数：`src/cli/args.mbt` 手工解析 `--flag value` 形式，返回纯数据结构（`GenerateFlags` / `UpdateFlags` / `ConfigFlags` 等），业务规则不在解析层。
- 环境变量：通过 `@env.get_env_var` / `@env.get_env_vars` 读取，主要用于 token 名称推断和平台检测。
- 配置验证：`src/app/usecases/config.mbt` 提供纯函数 `classify_config_key`、`scan_repo_config_keys`、`validate_config_value`、`narrow_inventory_limits`，作为跨模块的安全墙。

## 2. 关键文件

| 文件 | 职责 |
|---|---|
| `src/cli/project_config.mbt` | 仓库级 `.moonwiki.toml` 解析、信任过滤、CLI 优先应用、`config list/get/set/pricing` |
| `src/cli/user_config.mbt` | 用户级 `~/.moonwiki/config.toml` 读写、token env 推断、`mw config --user` |
| `src/app/usecases/config.mbt` | 信任域分类白名单、值域校验、库存限制收窄 |
| `src/cli/args.mbt` | 命令行参数解析，定义 `GenerateFlags` / `UpdateFlags` / `ConfigFlags` 等结构 |
| `src/api/session/accessors.mbt` | 对外暴露 `scan_repo_config_keys` / `config_key_kind` / `config_key_reason` / `validate_config_value` |
| `src/api/session/assembly_trusted.mbt` | 从命名环境变量读取真实 token 值（唯一真正读取凭据的位置） |
| `src/platform/local/network_config.mbt` | 本地平台的网络相关配置（proxy / ca_bundle） |
| `src/platform/git/remote_config.mbt` | Git 远端凭据配置 |
| `src/platform/model_*/config.mbt` | 各模型 provider 的配置结构 |

## 3. 架构与约定

### 3.1 三层合并顺序

```text
CLI 显式参数 > 用户级 trusted config (~/.moonwiki/config.toml) > 仓库级 repo config (.moonwiki.toml) > 内置默认值
```

- `apply_user_config_to_generate_flags` / `apply_user_config_to_update_flags`（`user_config.mbt`）只填充 CLI 为空时的字段；
- `apply_repo_config_to_generate_flags` / `apply_repo_config_to_update_flags`（`project_config.mbt`）同样只在 `lang_set == false` / `out_set == false` / `scope == None` 时回填；
- `--allow-large-repo` 是唯一能放宽默认限制的入口，仓库配置只能收窄。

### 3.2 信任域白名单

`app/usecases/config.mbt` 中维护三类键集合：

- `safe_config_keys`：`project.language`、`project.output`、`project.max_pages`、`monorepo.scope`、`monorepo.allow_partial`、`monorepo.max_deep_packages`、`quality.require_citations`、`quality.require_mermaid_check`、`quality.coverage_warn_below`；
- `narrowing_config_keys`：`repository.include`、`repository.exclude`、`repository.max_files`、`repository.max_size_mib`；
- `forbidden_config_sections`：`model`、`network`、`pricing`、`providers`；
- `forbidden_config_key_names`：`base_url`、`api_key_env`、`api_key`、`token_env`、`proxy`、`no_proxy`、`ca_bundle`、`auth`、`pricing`、`model`、`models`、`provider`、`endpoint`、`headers`、`timeout_ms`、`insecure`、`verify_tls`。

任何仓库配置中的 forbidden 键被丢弃并记录 warning，其值永不进入日志或报告。

### 3.3 用户级配置安全约束

`user_config.mbt` 明确声明：用户级配置只存非敏感设置 + token 的环境变量名，绝不存储 token 值本身。写入时对 `model.token_env` 做前缀检查——若以 `sk-` 开头或包含空格则拒绝，提示必须传变量名而非令牌值。

### 3.4 路径与位置约定

- 仓库配置：`.moonwiki.toml`（常量 `PROJECT_CONFIG_PATH`）；
- 价格表：`.moonwiki/pricing.toml`（常量 `PRICING_CONFIG_PATH`）；
- 用户配置：`~/.moonwiki/config.toml`（常量 `USER_CONFIG_RELATIVE`）；
- 用户目录通过 `USERPROFILE`（Windows）→ `HOME`（POSIX）推断，统一为 `/` 结尾的正斜杠路径。

### 3.5 I/O 注入与可测试性

所有文件读取都通过泛型 `FS : FileSystem` trait 注入（`load_project_config`、`load_user_config`、`run_config`、`run_config_user`），L0 测试使用 `FakeFileSystem` 保持离线确定性。环境变量仅在 `doctor_platform()`、`infer_token_env()` 等少量入口读取。

## 4. 观察到的约定与约束

- 仓库配置不可信：`.moonwiki.toml` 会被 clone、commit、review，因此 provider / base_url / proxy / credential 类键在仓库配置中被刻意拒绝（`project_config.mbt` 头部注释与 `app/usecases/config.mbt` 的 `forbidden_*` 列表共同保证）。
- CLI 优先：`lang_set` / `out_set` / `scope` 标志位确保 CLI 显式值永远覆盖仓库配置（`project_config.mbt` 的 `apply_*_flags` 函数体）。
- 只收窄不放宽：`narrow_inventory_limits` 强制仓库配置的 `max_files` / `max_size_mib` 不能超过内置默认值（`DEFAULT_MAX_FILES = 50000`、`DEFAULT_MAX_BYTES = 1 GiB`），超限则回退默认并告警。
- token 值永不持久化：`user_config.mbt` 的 `write_user_config_value` 只写 `model.provider` / `model.model` / `model.base_url` / `model.token_env`，且对 `token_env` 做 `sk-` 前缀与空格检查。
- 警告不含敏感值：`parse_project_config` 的注释明确要求 line content is never echoed (a mis-parsed line could otherwise leak a credential value into a log)；forbidden key 只报告 key 名。
- `monorepo.scope=all` 与 `quality.require_citations=false` / `require_mermaid_check=false` 在仓库配置中被忽略：这些操作只能通过 CLI 或用户级配置完成（`project_config.mbt` 的 `pc_apply_value` 分支）。
- `config get/set` 走 `toml_get` / `toml_set` 工具函数：`project_config.mbt` 与 `user_config.mbt` 共用 TOML 读写辅助，`get` 要求 `section.key` 格式，`set` 要求 key 在 `config_key_order` 白名单内。
- 错误退出码：配置相关参数错误统一映射为 exit code 2（`args.mbt` 头部注释说明）。