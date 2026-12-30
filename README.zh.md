# 共享构建目录并自动清理的 Cargo 分支

<div align="center">

**不用再删 `target` 了。**

[安装](#安装) · [新增功能](#本-fork-新增了什么) · [配置](#配置) ·
[脚本与-CI](#脚本与-ci) · [实测数据](#实测数据) · [English](README.md)

</div>

---

## 为什么做这个分支

一台机器上同时开几个 git worktree、跑 `cargo run` 循环、再养几个 AI Agent，结果就是一堆
`target` 目录。官方 Cargo 把每个依赖复制进每一份 `target`：同一个项目的 5 个 worktree 等于
5 次全量构建、5 倍的磁盘占用。删 `target` 能救磁盘，但等于把手上的活扔掉，下次构建从零开始。

本分支把这个二选一去掉。你的 crate 编进**每个项目一个共享构建目录**（按仓库 remote 分键，
所以每个 worktree、每个克隆都落进同一处）；registry 和 git 依赖**整机只编一次**；再加上一整套
默认策略，让目录自己就待在预算之内。装上之后不用管，也不用 `cargo clean`。

本仓库 fork 自 [**rust-lang/cargo**](https://github.com/rust-lang/cargo)。上游的行为和参数
全部照常工作，下面这些改动都可以关掉。

## 本 fork 新增了什么

| 方面 | 本 fork 的改动 |
|---|---|
| **位置** | `[build.gc] home` 配置项和 `CARGO_SHARED_HOME` 环境变量，能把「每项目构建目录」和「全局共享依赖目录」从快满的系统盘挪走。默认仍是 `~/.cargo/targets`。 |
| **GC 默认值** | `max-unused` 由 1 天降为 **12 小时**；该窗口与 `keep-incremental` 均可配置；增量缓存按「crate 是否在被编辑」来决定保留份数。 |
| **新命令** | `cargo clean --shared` 一条命令清空整机共享依赖目录；`cargo doctor` 打印产物位置、占用、GC 生效设置，并对磁盘将满、`build.gc.home` 写成相对路径等问题给出警告。 |
| **跨平台** | 安装脚本与文档覆盖 Windows / macOS / Linux，而不只是 Windows；中英双语文档（本文件与 [README.md](README.md)）。 |
| **跟进上游** | 定时合并任务把 rust-lang/cargo 的变更持续合入本分支，同时不丢掉本 fork 自己的提交（见[脚本与 CI](#脚本与-ci)）。 |
| **仓库标识** | 版本输出、自更新与 CI 全部指向 `Zk3619/cargo`；安装脚本分发的就是本 fork 的构建。 |

## 平台支持

| 平台 | 一键安装 | 防止被 `rustup self update` 覆盖 |
|---|---|---|
| macOS | `curl -fsSL https://zk3619.github.io/cargo/install.sh \| sh` | launchd 代理 |
| Linux | `curl -fsSL https://zk3619.github.io/cargo/install.sh \| sh` | systemd user unit |
| Windows | `irm https://zk3619.github.io/cargo/install.ps1 \| iex` | 无 —— `rustup self update` 后重跑安装脚本 |

本地构建安装：`scripts/install.sh` / `scripts/install.ps1`（`--local PATH` / `-Local PATH`）。
所有安装脚本都会把旧二进制备份成 `cargo.rustup`；`--uninstall` / `-Uninstall` 可一键还原。

## 安装

macOS / Linux：

```sh
curl -fsSL https://zk3619.github.io/cargo/install.sh | sh
```

Windows (PowerShell)：

```powershell
irm https://zk3619.github.io/cargo/install.ps1 | iex
```

脚本会把 `$CARGO_HOME/bin/cargo`（通常是 rustup 代理）备份为 `cargo.rustup`，再把本 fork 的
`cargo` 放到同一位置，因此 `cargo +nightly`、`rust-toolchain.toml` 照常工作；如有 nightly
工具链，会补装 `rustc-codegen-cranelift-preview` 组件。

`rustup self update`（`rustup update` 默认会执行）会把代理换回来，之后每个构建都悄悄用回官方
Cargo、重新灌满 `./target`。所以安装脚本会关闭 rustup 的自动 self-update（`rustup self update`
仍可手动执行），并在 macOS 装 launchd 代理、Linux 装 systemd user unit，一旦被替换就立刻还原
（日志在 `~/.cargo/bin/.cargo-fork/guard.log`）。`--no-guard` 跳过守护；Windows 没有等价物，
`rustup self update` 后重跑一次安装脚本即可。

卸载用的是同一个脚本：`--uninstall`（Windows 为 `-Uninstall`）放回 rustup 代理并撤销其余改动——
守护、`auto-self-update` 原值、仅当本次安装加过的 Cranelift 组件，以及 `.cargo-fork/` 记录；
见[脚本与 CI](#脚本与-ci)。

确认当前生效的是哪个 cargo：

```console
$ cargo -V
cargo 1.102.0 (ae70de82f 2026-12-27) (Zk3619/cargo, https://zk3619.github.io/cargo/)
```

本 fork 会自己更新：最多每天一次，在命令结束后于后台检查最新 Release 并安装（校验 checksum、
重命名落位，不打扰正在跑的构建）。最后一次结果在 `~/.cargo/.fork-update.log`；
`CARGO_FORK_AUTO_UPDATE=0` 关闭（设置 `CI` 时也默认关闭）。`cargo self-update` 立即更新并打印结果。

卸载（还原 rustup 代理）：

```sh
curl -fsSL https://zk3619.github.io/cargo/install.sh | sh -s -- --uninstall
```

```powershell
& ([scriptblock]::Create((irm https://zk3619.github.io/cargo/install.ps1))) -Uninstall
```

从源码目录安装本地已编译的版本：

```sh
sh scripts/install.sh --local ../.target-cargo/release/cargo.exe   # 用本地已编译的 cargo
sh scripts/install.sh --version 0.102.0-1                          # 装指定版本
sh scripts/install.sh --dir ~/.cargo/bin                           # 换安装目录
sh scripts/install.sh --no-guard                                   # 不装守护进程
```

同一个脚本负责卸载：`--uninstall` / `-Uninstall` 会还原 rustup 代理、恢复
`rustup` 的 `auto-self-update` 原值，并且只在 Cranelift 组件是本安装脚本加的情况下才
移除它——机器回到官方配置。安装和卸载放在一起，是因为卸载要撤销的正是安装记录下来的东西
（替换前的二进制、守护、改过的 rustup 设置），记录就放在安装目录的 `.cargo-fork/` 里；
拆成两个脚本就要把路径、参数、记录格式重写一遍，还会和安装脚本逐渐不一致。

## 改了什么

- **每个项目一个构建目录。** 你的 crate 编到 `~/.cargo/targets/<name>-<hash>/`；hash 来自仓库的
  `origin` remote（没有就取主 `.git` 目录），所以不管 worktree 建在哪，所有 worktree、同一仓库的
  所有克隆都落到同一处。二进制仍然出现在 `./target`。
- **目录固定。** `./target` 和 `~/.cargo/targets` 不能挪：`--target-dir`、`CARGO_TARGET_DIR`、
  `build.target-dir`、`build.build-dir` 会被忽略并给出警告，免得旗标、环境变量或工具把产物打散到
  别处。（本 fork 新增 `build.gc.home` / `CARGO_SHARED_HOME` 作为「正规的」搬家方式。）
- **依赖全项目共享。** registry 和 git 依赖在 `~/.cargo/targets/shared-deps/` 只编一次，同一版本、
  features 和 profile 的任意项目都能复用——就像 Go 的构建缓存。构建方式不同的项目（别的 linker、
  不同的 `RUSTFLAGS`、build script 监视的变量不同）各留一份，不会互相重建。`cargo check`、
  clippy、rust-analyzer 和 `cargo doc` 共用同一份结果：build 之后再 check，只需要看自己的 crate。
- **你自己的 crate 也跨 worktree 共享。** workspace 里的 crate 按文件内容分键，而不是按 checkout
  位置，所以同一 commit 的新 worktree 能复用别的 worktree 编过的每个 crate，切回原分支也能复用。
  改一个测试或二进制只重建那个 target。build script 也按 `rerun-if-changed` /
  `rerun-if-env-changed` 的内容共享。build script 什么都没打印、提到了 checkout 路径、监视了不存在
  的文件或 git 元数据，以及自己读自身路径（`env!("CARGO_MANIFEST_DIR")`）的 crate，仍然按
  worktree 各编各的。按内容分键的 unit 放在 `~/.cargo/targets/shared-deps/`，所以另一个项目
  目录里相同内容的 workspace crate 也能直接复用。worktree 之间还共享 rustc 的增量缓存，所以新 worktree 的第一次编辑也是增量
  的。为了让这一点成立，rustc 把编译目录记作 `.`（`-Zremap-cwd-prefix=.`；stable 上通过
  `RUSTC_BOOTSTRAP=1`，并且禁止任何 `#![feature]`），所以调试器请从 workspace 根目录启动。
- **自己清理自己。** 每次构建后最多每小时一次：某项目的 unit **12 小时**没用就删；再按 LRU 删到
  不超过「最近 12 小时最大构建的 2 倍」。共享依赖保留 7 天、上限 50 GiB。其它项目同样处理：12 小时
  没构建就删增量缓存（通常是它体积的大头，只是下次编辑慢一点）；7 天没构建就整个删掉；所有项目合计
  不超过 50 GiB，最近 6 小时内构建过的除外。磁盘剩余不足 5%（或不足 20 GiB）时，最久没构建的项目
  无条件删除——磁盘满了什么构建都跑不了。正在被构建锁住的东西不删。
- **增量缓存按活跃程度裁剪。** 某个 crate 在最近 6 小时内被编辑过，就最多保留 **2** 份增量目录
  （来回改保持快）；否则只留最新一份。可用 `build.gc.keep-incremental` 调整。
- **两个新命令。**
  - `cargo clean --shared`（可加 `--dry-run`）一条命令清空 `~/.cargo/targets/shared-deps`
    这个整机依赖缓存，不动你的项目。
  - `cargo doctor` 打印生效的构建目录、共享目录及其大小、GC 设置，并对磁盘将满、`build.gc.home`
    写成相对路径等问题给出警告。
- **macOS 上没有重复的目标文件。** 调试器和 backtrace 读 rlib 里的 object，所以 rustc 留在旁边的
  那些松散副本被删掉。
- **worktree 并发构建。** 开了细粒度锁：两个构建同时需要同一个依赖时，一个编、另一个等
  （显示 `Blocking`）并复用结果。
- **dev 构建少放调试信息。** workspace 成员只留行表，依赖完全不留。profile 里显式设置了 `debug`
  的仍然以你为准。
- **nightly 上元数据只存一份。** rlib 通常还嵌一份 `.rmeta`，nightly rustc 上不再嵌
  （`-Zembed-metadata=no`，与上游 nightly Cargo 一致），共享依赖省约 30%。
- **nightly 上用 Cranelift。** `cargo build` 用 Cranelift 编本地 crate，前端最多 8 线程
  （`-Zthreads`）。测试和 release 构建仍用 LLVM。

## 配置

以上全部是默认值。要改：

```toml
# ~/.cargo/config.toml（Windows：%USERPROFILE%\.cargo\config.toml）
[build.gc]
enabled = true
home = "D:/rust-build/targets"   # 共享构建目录放到这里；相对路径相对当前目录
max-unused = "12 hours"          # 多久没用的 unit 会被删
max-size = "auto"                # 或 "15 GiB"、"none"；默认是最大构建的 2 倍
frequency = "1 hour"             # 或 "always"、"never"
keep-incremental = 2             # 最近 6 小时编辑过的 crate 保留几份增量目录
shared-max-unused = "7 days"     # 共享依赖与空闲项目
shared-max-size = "50 GiB"       # 共享依赖目录上限；或 "none"
projects-max-size = "50 GiB"     # 所有其它项目构建目录合计上限；或 "none"
```

环境变量开关：

| 变量 | 作用 |
|---|---|
| `CARGO_SHARED_HOME` | 等价于 `build.gc.home`，且优先级更高，可只对一次命令生效 |
| `CARGO_SHARED_DEPS=0` | 让依赖留在项目构建目录里 |
| `CARGO_CHECK_SHARED_DEPS=0` | `cargo check` 只检查依赖，不复用 build 结果 |
| `CARGO_SHARE_WORKSPACE_UNITS=0` | workspace crate 按 worktree 各编各的 |
| `CARGO_DEV_CRANELIFT=0` | 在 nightly 上也用 LLVM |
| `CARGO_RUSTC_THREADS=1` | 关掉并行前端 |

## 脚本与 CI

| 脚本 | 作用 |
|---|---|
| `install.sh` / `install.ps1` | 发布用一行命令：下载 Release、替换 `cargo`、备份 `cargo.rustup`、装守护，`--uninstall` 还原 |
| `scripts/install.sh` / `scripts/install.ps1` | 同一套逻辑，另支持 `--local PATH` / `-Local PATH` 装本地构建、`--no-rustup` 跳过 rustup 改动、`--no-guard` |
| `.github/workflows/main.yml` | 上游 Cargo CI（构建、测试、rustfmt、clippy） |
| `.github/workflows/release.yml` | 推 `v*` tag 后为所有平台构建二进制并发布 GitHub Release |
| `.github/workflows/upstream-sync.yml` | 每周（也可手动）把上游 rust-lang/cargo 合入本分支，保留本 fork 提交，并开 PR 供审查 |
| `.github/workflows/release-home.yml`、`website.yml` | 发布 `install.sh` / `install.ps1` 与网站 <https://zk3619.github.io/cargo/> |

## 实测数据

### 本机实测（严格控制变量）

环境：Windows 11（10.0.26300）、Intel Core i9-13980HX（24 核 / 32 线程）、31.6 GB 内存、
Rust 1.99.1 stable（`rustc 1.99.1 (58cf8f9c3 2026-10-13)`）、官方 cargo 1.99.1
（rustup 代理）对比本 fork（`cargo 1.102.0 (b08b06b21 2026-12-28)`，release 构建）、无编译器
缓存。负载是一个合成 workspace：8 个串行 crate，加 `anyhow`、`thiserror`、`serde`（带
`derive`）、`serde_json`、`regex`、`once_cell`、`rand`、`tokio`，共 34 个包；同一 commit 的
3 个全新 git worktree 依次构建。数据来自一次 `bench_strict.py` 运行（三个循环），控制变量：

- 每个候选在每个循环里各有**独立的全新仓库、worktree 和 `CARGO_HOME`**；两者只共享一份
  事先下载好的 registry 缓存副本，所以**都不联网、运行期间都不下载**（`CARGO_NET_OFFLINE=true`，
  提交好的 `Cargo.lock`）。
- 每个循环**交换先后顺序**（官方→fork、fork→官方、…），系统预热不会偏向任何一方。
- 磁盘按 inode 只计一次，项目 `target/` 与共享 `targets/` **合起来**统计：fork 的 `target/`
  里是指向共享构建的硬链接，分开统计会重复计算。

每个循环三个 worktree 的构建耗时（秒）：

| 循环 | 官方（wt1、wt2、wt3） | 本 fork（wt1、wt2、wt3） |
|---|---|---|
| 1（官方先） | 7.48 / 7.26 / 7.23 | 6.48 / 0.64 / 0.69 |
| 2（fork 先） | 7.84 / 7.59 / 7.71 | 6.51 / 0.56 / 0.47 |
| 3（官方先） | 7.71 / 7.74 / 7.51 | 6.59 / 0.52 / 0.67 |

三个 worktree 建完后的磁盘占用（各循环一致）：

| | 官方 | 本 fork |
|---|---:|---:|
| 项目 `target/` 目录 | 582 MiB | 1.4 MiB（硬链接） |
| 共享 `targets/` | — | 151.8 MiB |
| **合计** | **582 MiB** | **151.9 MiB** |

官方 Cargo 在每个 worktree 里把 34 个包全量重编（每次约 7.5 s，共三次）。本 fork 只在
第一个 worktree 编一次（约 6.5 s，与官方单次构建持平——共享不增加首次构建成本），后两个
worktree 只链接各自的二进制（0.47–0.69 s）：单次构建约快 12 倍，磁盘省 3.8 倍。

复现：`python -I bench_strict.py --stock <官方 cargo> --fork <本 fork cargo>
--work-dir <工作目录>`（脚本就在本仓库里）。

在 worktree 2 里编辑串行链中间的 `bench_4` 再重建：5 次真实改内容，最后撤销：

| 步骤 | 官方 | 本 fork |
|---|---:|---:|
| 编辑后重建（5 次耗时范围） | 1.05–1.26 s | 1.02–1.16 s |
| 撤销后重建 | 1.30 s | 0.60 s |

编辑延迟双方基本持平（本 fork 略快一点），撤销后重建本 fork 快约 2 倍——未修改的构建产物
仍在共享目录里，可直接复用。

### 同一内存态下 `check` / `build` / `test` 的并行

在同一套已构建的 worktree 上，把 `check`、`build`、`test --no-run` 依次执行（串行）与三者
同时启动（并行）比较总墙钟时间：

| 命令组合 | 官方 cargo | 本 fork |
|---|---:|---:|
| 串行 `check` → `build` → `test --no-run` | 0.43 s | 1.08 s |
| 并行 `check` + `build` + `test --no-run` | 0.30 s | 0.71 s |

`check` 与 `build`/`test` 的编译单元目录互不重叠，本 fork 允许 `check` 与其并行；官方 cargo
里这批命令都在同一把 build-dir 锁上排队。

在**热态** worktree 上，本 fork 的单条命令仍然更慢（并行那一行也更慢）：无变化的命令还要重算
workspace 各 path crate 的内容哈希（共享单元的 content key）、跑构建目录的记录工作（GC 尺寸统计、
逐单元 last-use 标记），而官方 cargo 直接跳过。热态单条 `build` 官方 0.15 s、本 fork 0.36 s，
本轮之前是 0.46 s：一个 checkout 的 Git 仓库只发现一次而不再每个包一次，GC 也不再为每个单元
拉起线程池、无变化的构建不再重新遍历所有 live 单元去量大小。这是为了让**冷态**的新 worktree
能复用全部产物所付的代价（见上表）；冷构建时差距消失。

### 本机跨项目依赖复用（第二个项目）

两个不同目录、相同依赖和 `Cargo.lock` 的项目先后构建：

| | 官方 | 本 fork |
|---|---:|---:|
| 第一个项目（空目录） | 7.75 s | 7.16 s |
| 第二个项目（空目录） | 7.92 s | 1.26 s |
| 两个项目 `target/` 合计 | 388 MiB | 2.9 MiB + 153.6 MiB 共享 |

官方第二个项目仍要重编全部 34 个包；本 fork 直接从整机 `shared-deps` 缓存复用依赖（只
编译 2 个本地 crate），快约 6 倍。

### 大规模 workspace（520 个 crate）

本机（Windows 11、Intel i9-13980HX、Rust 1.99.1；官方 cargo 1.99.1 对比本 fork 的
release 构建）上合成的 520 个 path crate workspace，同一 commit 的 3 个全新 worktree，各构建一次。
第一个 crate 引入与上面相同的 registry 依赖，其余 crate 按层依赖前面的 crate。

| | 官方 cargo | 本 fork |
|---|---:|---:|
| Worktree 1 | 125.37 s | 132.04 s |
| Worktree 2 | 125.23 s | 10.48 s |
| Worktree 3 | 135.55 s | 10.81 s |
| 三个 worktree 后的磁盘（按 inode 去重） | 946 MiB | 263 MiB |

官方 Cargo 在每个 worktree 里都重新编译全部 520 个 crate。本 fork 只编译一次（首次因共享目录
的记录略慢），从第 2 个 worktree 起直接复用：单次构建快约 12 倍，磁盘省 3.6 倍。

在 worktree 2 里编辑链条中间的 `lc260` 再重建，3 次真实改内容，最后撤销：

| 步骤 | 官方 | 本 fork |
|---|---:|---:|
| 编辑后重建（三次） | 83.80 / 93.00 / 87.09 s | 74.95 / 86.83 / 82.91 s |
| 撤销后重建 | 83.81 s | 12.82 s |

编辑都会重编同样的下游一半；撤销时本 fork 快约 6.5 倍——未修改的构建还在，可直接复用。

在同一热态 worktree 上依次、再同时跑 `check`、`build`、`test --no-run`：

| 命令组合 | 官方 cargo | 本 fork |
|---|---:|---:|
| 串行 `check` → `build` → `test --no-run` | 49.04 s | 42.79 s |
| 并行 `check` + `build` + `test --no-run` | 46.39 s | 31.51 s |

本 fork 允许 `check` 与 `build`/`test` 并行（编译单元不重叠），共享依赖也已编译好，所以两行都更快。

另一个目录里、`Cargo.lock` 相同的第二个 520-crate 项目，从空构建目录开始：

| | 官方 | 本 fork |
|---|---:|---:|
| 第二个项目 | 137.02 s | 3.17 s |
| 磁盘 | 507 MiB | 213 MiB |

本 fork 直接从 `shared-deps` 复用全部 520 个按内容分键的 `lc*` crate，不再重新编译：快约 43 倍，
磁盘也省约 2.4 倍。

### 参考数据（上游 fork，8 核 Apple Silicon Mac，Rust 1.99）

以下数据在 [nsh](https://github.com/longbridge/nsh)（525 个 crate）上测得，此处仅作参考——
**不是本机实测**：

| Worktree（nsh） | Cargo | 磁盘 | 本 fork | 磁盘 |
|---|---:|---:|---:|---:|
| 1 | 111.4 s | 6.7 GB | 77.2 s | 3.7 GB |
| 2 | 106.4 s | 13.4 GB | 5.1 s | 4.0 GB |
| 3 | 108.6 s | 20.1 GB | 4.8 s | 4.4 GB |
| 4 | 93.8 s | 26.9 GB | 4.8 s | 4.8 GB |
| 5 | 87.6 s | 33.6 GB | 4.8 s | 5.1 GB |
| **合计** | **8.5 min** | **33.6 GB** | **1.6 min** | **5.1 GB** |

在 nsh 的两个 worktree 中的第二个里编辑和撤销，三次运行取中位数：

| 步骤 | Cargo | 本 fork | Cargo + nightly | 本 fork + nightly ¹ |
|---|---:|---:|---:|---:|
| 改一个核心 crate | 9.1 s | 9.7 s | 10.4 s | 9.2 s |
| 再改一次 | 8.7 s | 9.8 s | 11.8 s | 9.4 s |
| 撤销改动 | 8.8 s | 3.4 s | 10.4 s | 3.2 s |
| 两个 worktree 的磁盘 | 14 GB | 5.6 GB | 14 GB | 4.3 GB |

¹ 本地 crate 用 Cranelift；Cargo 用 LLVM。

## 仓库结构

```
.
├── src/                           # cargo 二进制与库
│   ├── compiler/build_dir_gc.rs        # 构建目录垃圾回收器
│   ├── bin/cargo/commands/             # clean、doctor、self-update 等子命令
│   └── context/mod.rs                  # shared_targets_dir（build.gc.home / CARGO_SHARED_HOME）
├── crates/cargo-util-config/           # 配置 schema，含 [build.gc] 全部键
├── install.sh / install.ps1            # 发布用一行命令（安装与 --uninstall）
├── scripts/                            # 支持 --local 的安装脚本
├── bench_strict.py                     # 上面实测数据用的控制变量基准
├── docs/OPTIMIZATION-NOTES.zh.md       # 剩余优化分析（中文）
├── README.md / README.zh.md            # 英文 / 中文说明
└── website/                            # https://zk3619.github.io/cargo/
```

## 从源码编译

需要 `cargo`（任意 1.89+ 即可）和 C 编译器，Windows 还需要 VS Build Tools。

```sh
git clone https://github.com/Zk3619/cargo.git
cd cargo
cargo build --release --bin cargo
./target/release/cargo -V
```

正式发布走 `.github/workflows/release.yml`：推一个 `v<cargo 版本>[-N]` 的 tag（如 `v0.102.0-1`）即可。

## 已知限制

- `build.gc.home` / `CARGO_SHARED_HOME`、`cargo clean --shared`、`cargo doctor` 都是本 fork
  新增的。
- Windows 上 `rustup self update` 会把 `cargo.exe` 换回 rustup 代理，且没有 Windows 守护进程，
  重跑一次安装脚本即可。
- 安装脚本会**替换** `$CARGO_HOME/bin/cargo`；原版备份为 `cargo.rustup`，卸载可还原。
- 自动更新（最多一天一次）在 release 构建且已安装时生效，`CARGO_FORK_AUTO_UPDATE=0` 关闭，
  CI 里默认关闭。自更新指向 `Zk3619/cargo` 的 Release。
- `-Zremap-cwd-prefix` 让 rustc 记 `.` 为编译目录，调试器要从 workspace 根目录启动。

## 致谢

本项目建立在以下项目之上：

- **[rust-lang/cargo](https://github.com/rust-lang/cargo)** —— Cargo 团队与
  每一位贡献者：Cargo 本身、它的测试套件，以及本 fork 默认保持不变的全部行为。
  本仓库持续跟进它。
- **[huacnlee/cargo](https://github.com/huacnlee/cargo)** —— 本仓库与网站都从
  它 fork 而来：按项目分键的共享构建目录、整机 `shared-deps` 缓存、按内容分键的
  workspace unit、细粒度锁，以及让 worktree 共享增量缓存的 `-Zremap-cwd-prefix`
  技巧。它发布的 nsh 实测数据保留在上面作为参考。

## 许可

本项目与 Cargo 使用同样的许可：**MIT OR Apache-2.0**。

见 `LICENSE-MIT`、`LICENSE-APACHE`；第三方声明见 `LICENSE-THIRD-PARTY`。

### 第三方软件

本产品包含 OpenSSL 项目为 OpenSSL 工具包开发的软件（<https://www.openssl.org/>）。

以二进制形式分发时，本产品包含受 GNU General Public License v2（带链接例外）许可的软件，
来自其[上游仓库](https://github.com/libgit2/libgit2)。

> [!NOTE]
> 随 Rust 分发的 Cargo 由 Cargo 团队维护。本文件与上述新增功能由 `Zk3619/cargo` 维护；
> 上游 Cargo 的行为与文档仍归 Cargo 团队。

![Disktree treemap of a home directory: ~/.cargo/targets is 41.7 GB of 99.5 GB, with 711.9 GB of the disk free.](website/public/disktree.webp)

连续五天不清理 `target`、磁盘也没满：这台机器上全部 Rust 构建产物共 41.7 GB。

背景：[为什么做这个](https://zk3619.github.io/cargo/why/)（上游作者的文章）。
