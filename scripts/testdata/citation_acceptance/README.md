# citation_acceptance 离线引用验收夹具

ADR-010 固定夹具，也是 README 30 秒 demo 输入；完全确定性（无时间戳/网络/随机/绝对路径）。目录：`EXPECTED.md`（命令/期望）、`repo/`（8 eligible 文件+清单）、`replay/overview.json`、`expected/overview.md`（96 行/6,252 字节逐字节期望；checksum `539023231`/正文 `716832083`）。

分块：默认 200 行/8,000 字节+ATX 标题切分；`src/ledger.mbt` 第 1–11 行 7,980 字节后第 12 行起新块，引用固定 `src/ledger.mbt:L12-L18`；其余源文件各单块；`README.md` 三章节 `#L1-L6/#L7-L16/#L17-L20`；`moon.mod` 仅根清单。测试：app 内嵌镜像断言（11 tests）+cli 磁盘夹具（9 tests），覆盖逐字节一致、strict validate、6 类篡改 exit 6、markdown 退役 exit 2、旧协议/`--force` 门。改夹具须同步 replay、expected、两处测试镜像/常量与本目录文档，不得改行数/字节边界；校验和 `h=(h*131+(code+128)) mod 1_000_000_007`，`generated_at` 固定 `1970-01-01T00:00:00Z`。
