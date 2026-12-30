# 进一步优化清单（本地 fork 评估）

基于本仓库 fork（huacnlee/cargo + 本地 `local/optimized` 改动）的代码与实测。
按「收益 / 成本」排序，每条都标了证据与风险。

## A. 落地就能做、收益确定

### A1. 共享依赖目录里大量重复变体（最大一块）

实测 `F:/rust-build/targets/shared-deps/debug/build`：**295 个 crate、1506 个变体目录**，
2.9 GB。例如 `serde` 有 18 个变体（每个 ~1.9 MB），`windows-sys` 有 4 个（每个 57 MB）。

原因：共享键含 `RUSTFLAGS`、`CARGO_PROFILE_*`、target、rustc 版本等；任何一项不同就是一个
新变体。同机多次 `build`/`check`/`doc`、不同 `CARGO_INCREMENTAL`、不同 `--features` 都会
累加。GC 现在只会在「一天没被使用」或「被更新变体取代」时才清。

可做：

- **变体去重**：对同 crate 同 target 的变体，先比「变体文件」（`.cargo-variant`）签名，
  再把真正内容（rlib 里除时间戳/路径外的元数据）做一次摘要；摘要相同就共用一份。
  风险：rlib 内嵌绝对路径，直接哈希不行，需要差量比较，收益中等。
  **实测后放弃**：1506 个变体里同签名重复的只有 12 个（0.8%，31 MB），而且同签名的两份在
  fingerprint 里记录的 `local`/`deps` 路径不同，并非字节级相同——共用一份要改 unit 目录
  布局，收益抵不上风险。
- **更便宜**：直接把 `max-unused` 从 1 天调到 12 小时——**已做**，现在是默认值
  （`[build.gc] max-unused = "12 hours"`）。
- **更直接**：`build.gc.frequency = "always"` 只在需要时开；默认 hourly 意味着「一口气跑
  20 次 build」期间不会回收。实测 1506 个变体里大多数是重复的 `cargo build` × 不同
  `RUSTFLAGS`/profile 组合。

### A2. `cargo clean` 对共享目录几乎是 no-op（容易让人误判）

`cargo clean -p foo` 删的是 `./target` 下的硬链接和 `build_dir` 里当前 unit；
共享依赖目录 `shared-deps/` 里的 295 个 crate 至今没有专门的清理入口（只能靠 GC 的
7 天 / 50 GiB 上限）。用户以为 `cargo clean` 清干净了，实际 `~/.cargo/targets` 还是满的。

**已做**：`cargo clean --shared`（可 `--dry-run`）一条命令清空 `shared-deps/`，
`cargo clean -p <crate>` 同时删项目构建目录和 `shared-deps` 里对应的 path crate unit，
并有 `cargo doctor` 打印各目录占用与 GC 设置——把「你不知道磁盘为什么还满」变成显式操作。

### A3. 项目 build 目录里的增量缓存是最大头

实测 `targets/cargo-51818639/debug`：1.1 GB 是 `incremental/`，488 MB 是 `build/`。
`KEEP_INCREMENTAL = 2`（每个 crate 保留最近 2 个增量目录，`build_dir_gc.rs:132`）。
一个 500 crate 的 workspace，每个 crate 2 个增量目录是最保守的设置；对「只在 IDE 里
偶尔改」的 crate 收益很低。

**已做**：`build.gc.keep-incremental`（默认 2），并改为「最近 6 小时内编辑过的 crate
保留配置份数，其余只留最新 1 份」；`max-unused` 默认也由 1 天降为 12 小时。

### A4. Windows 上 `rustup self update` 会静默换回官方 cargo

现状：Windows 没有 launchd/systemd 的等价物，安装脚本只能关闭 `auto-self-update`
（`rustup set auto-self-update disable`），但 `rustup self update` 是手动命令，它会重新
写回 `cargo.exe` 代理。用户跑完一次 `rustup update` 后，所有构建又悄悄回到
`./target` 里——直到磁盘满才发现。

可做（按成本递增）：

1. 在 `cargo --version` 里检测 `is_fork()` 的字符串已足够，问题是没人看；
2. 加一个 `cargo doctor` 子命令：检查共享目录是否在用、占用多大、GC 设置如何、
   磁盘是否将满——**已做**；
3. Windows 上装一个计划任务（`schtasks` / Task Scheduler）做 guard，等价于 macOS 的
   launchd agent；成本中等，且需要用户同意。

## B. 需要改更多代码、收益待测

### B1. `cargo check` 也吃共享构建目录的 `build/` 部分

`cargo check` 目前复用共享依赖的 `.rmeta`（`cargo check` 不会 codegen），但实测
`check` 的冷启动仍需 2.6 s（小项目）。如果项目里大量依赖具 `build.rs`，`build/` 的执行
结果（`OUT_DIR`）是共享的、已经最快。这一项建议先做 profile 再决定。

### B2. 字符串层面的 `sync_tree` 共享（已实测，收益可忽略）

`shared_units.rs` 按内容哈希 workspace crate；但每个 crate 的 unit 目录里仍有
`deps/*.d`、`.cargo-variant`、`output` 这些元数据文件。同一份源码在两个 worktree 里
各有一份不同路径的 `.d`。可以考虑让 `.d` 也重映射为相对路径（同 `-Zremap-cwd-prefix`
的思路），让两个 worktree 的 unit 目录能**硬链接**。收益：磁盘和 I/O；风险：调试器路径。

### B3. 更激进的并行

`-Zthreads` 对 cargo 自身 lib 的 `check` 只带来 0–2%（实测 2.37 s → 2.31 s），说明
frontend 已经并行得不错，瓶颈在别处（宏展开 / trait 解析）。不值得为它 fork rustc。
唯一还值得做的是 `cargo build` 时的 **codegen 并行**：`--jobs` 已覆盖 crate 级并行，
但单 crate 内 LLVM 的 module 级并行是不可配置的。

## C. 不建议做

- **fork rustc**：实测前端 2.3 s 的 `-Zthreads` 收益 0–2%；链接 132 ms；cranelift 只值
  -9%。代价（每晚 rebase、断 clippy/rust-analyzer/miri）远超收益。
- **再叠 sccache**：与 fork 的共享 unit 缓存语义重叠，键更多、命中更难。
- **给 `build.gc.frequency` 设 `always`**：每次 build 都扫 1506 个变体，成本可能高过收益；
  按需单次 `cargo clean` 更划算。

## D. 这次已经做的

- `build.gc.home` / `CARGO_SHARED_HOME`：把共享构建目录搬出系统盘（C: 只剩 11 GB 时必需）。
- 身份迁移到 `Zk3619/cargo`（`cargo -V`、self-update、安装脚本、测试断言）。
- 跨平台安装脚本：`install.{sh,ps1}`、`scripts/install.{sh,ps1}`（打包/发布脚本已移除，
  发布交给 `.github/workflows/release.yml`）。
- 中英双语文档：`README.md`、`README.zh.md`。
- `cargo clean --shared`、`cargo doctor`。
- GC 默认值：`max-unused = 12 hours`、`build.gc.keep-incremental`（最近 6 小时的 crate 保留）。
- 上游跟进：`.github/workflows/upstream-sync.yml` 每周把 rust-lang/cargo（按 release tag）
  与 huacnlee/cargo 合入并开 PR。
- cwd 相对化（B2）经实测放弃：`shared-deps` 3.1 GB 里绝对路径合计约 0.5 MB。
