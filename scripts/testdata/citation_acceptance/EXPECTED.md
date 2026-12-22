# citation_acceptance 期望输出与离线验收

固定夹具 `repo/`+`replay/overview.json`，无时间戳/网络/随机值；期望页面 `expected/overview.md`（96 行/6,252 字节，checksum `539023231`，正文 `716832083`；本地目录 commit=`local-directory-no-commit`）。

Windows 先设独立 TEMP，再运行：
`moon test -p src/app/usecases -f "*citation acceptance*" --no-parallelize`（期望 11 passed）与 `moon test -p src/cli -f "*citation acceptance*" --no-parallelize`（期望 9 passed）。

覆盖：`ledger.mbt` 固定分块 `#L1-L11`/`#L12-L18`；默认 generate 输出 1 页、证据块有可见来源、正文无裸 id/裸 `#L`；replay 逐字节一致；旧 Markdown 输出 `malformed-json` 扣留；4 类审计负例（label/anchor 错配→citation_mismatch；label 缺行号→citation_line_missing；删引用→citation_missing；裸 id/`#L`/`path:Lx-Ly`→citation_id_leaked）；validate 默认与 strict 篡改 exit 6、恢复 exit 0；`--output-format markdown` generate/update exit 2、0 调用无产物；旧协议 state（`page-json@1`）无人工修改自动重生成，人工修改未 `--force` exit 2 保留，`--force` 覆盖。断言细节见两处 `*_citation_acceptance_test.mbt`。
