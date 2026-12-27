# Zk3619/cargo

**不用再删 `target` 了。**

一个可以直接替换官方 Cargo 的分支，为同时跑大量 git worktree 和 AI Agent 的电脑而做：
所有 worktree 共用一个构建目录，它会自动控制在大小限制之内，所以不用清理，也不会再从头编译。
装好即可，没有要配的东西。

本仓库是 [huacnlee/cargo](https://github.com/huacnlee/cargo) 的 fork（后者又 fork 自
[rust-lang/cargo](https://github.com/rust-lang/cargo)），在它的基础上增加了：

- **可搬走的共享构建目录**：`[build.gc] home` 配置项和 `CARGO_SHARED_HOME` 环境变量，
  能把「每项目构建目录」和「全局共享依赖目录」从系统盘（`~/.cargo/targets`）移到任意
  位置。系统盘快满时这是唯一不动 `CARGO_HOME` 的办法；不设置时行为与原版完全一致。
- **跨平台一键脚本**：安装/卸载、打本地包、打 GitHub Release，Windows / macOS / Linux 通用。
- **中文文档**（本文件）。

上游的原版文档在 [README.md](README.md)。

## 快速开始

### 安装（覆盖 rustup 的 `cargo` 代理，可一键还原）

macOS / Linux：

```sh
curl -fsSL https://zk3619.github.io/cargo/install.sh | sh
```

Windows (PowerShell)：

```powershell
irm https://zk3619.github.io/cargo/install.ps1 | iex
```

也可以从本仓库直接装（不依赖 Pages）：

```sh
git clone https://github.com/Zk3619/cargo
cd cargo
sh scripts/install.sh          # macOS / Linux
```

```powershell
git clone https://github.com/Zk3619/cargo
cd cargo
pwsh scripts/install.ps1       # Windows
```

安装脚本会：

- 把现有的 `$CARGO_HOME/bin/cargo`（通常是 rustup 代理）备份为 `cargo.rustup`；
- 把本 fork 的 `cargo` 放到同一位置（`cargo +nightly`、`rust-toolchain.toml` 照常工作）；
- 如有 nightly 工具链，补装 `rustc-codegen-cranelift-preview` 组件（nightly 构建会用它编本地 crate）；
- 在 macOS 装 launchd 代理、Linux 装 systemd user unit，监视 `$CARGO_HOME/bin`，
  一旦 rustup 把代理换回来就自动还原；并关闭 `rustup update` 的自动 self-update
  （`rustup self update` 仍可手动执行）；
- 在 Windows 上（没有守护进程的等价物）不做监视，`rustup self update` 后重跑一次安装脚本即可。

卸载（还原 rustup 代理）：

```sh
curl -fsSL https://zk3619.github.io/cargo/install.sh | sh -s -- --uninstall
```

```powershell
& ([scriptblock]::Create((irm https://zk3619.github.io/cargo/install.ps1))) -Uninstall
```

### 用自带的脚本安装

`scripts/install.sh` 和 `scripts/install.ps1` 和上面是同一套逻辑，但默认从**本仓库的
Release** 拉取二进制，也能直接在源码目录里装本地已编译的版本：

```sh
sh scripts/install.sh --local ../.target-cargo/release/cargo.exe   # 用本地已编译的 cargo
sh scripts/install.sh --version 0.102.0-1                          # 装指定版本
sh scripts/install.sh --dir ~/.cargo/bin                           # 换安装目录
sh scripts/install.sh --no-guard                                   # 不装守护进程
```

### 配置

安装脚本只是放二进制，**不会改你的 Cargo 配置**。需要把共享构建目录挪出系统盘时，
在 `~/.cargo/config.toml`（Windows：`%USERPROFILE%\.cargo\config.toml`）里加：

```toml
[build.gc]
home = "D:/rust-build/targets"   # 或任意有空间的盘；相对路径相对当前目录
```

也可以只对一次命令生效：

```sh
CARGO_SHARED_HOME=/mnt/rust-build/targets cargo build
```

其余 `[build.gc]` 选项：

```toml
[build.gc]
max-size = "auto"            # 或 "15 GiB"、"none"；默认是最近一天最大构建的 2 倍
shared-max-size = "50 GiB"   # 全局共享依赖目录的上限；或 "none"
projects-max-size = "50 GiB" # 所有其它项目构建目录合计上限；或 "none"
max-unused = "1 day"
shared-max-unused = "7 days"
frequency = "1 hour"         # 或 "always"、"never"
enabled = true
```

## 为什么值得换

[nsh](https://github.com/longbridge/nsh)，一个 525 个 crate 的 workspace，8 核 Apple
Silicon Mac、Rust 1.99 stable、无编译器缓存，同一个 commit 的 5 个全新 git worktree 依次
构建：

| Worktree | Cargo | 磁盘（所有 worktree） | 本 fork | 磁盘（所有 worktree） |
|---|---:|---:|---:|---:|
| 1 | 111.4 s | 6.7 GB | 77.2 s | 3.7 GB |
| 2 | 106.4 s | 13.4 GB | 5.1 s | 4.0 GB |
| 3 | 108.6 s | 20.1 GB | 4.8 s | 4.4 GB |
| 4 | 93.8 s | 26.9 GB | 4.8 s | 4.8 GB |
| 5 | 87.6 s | 33.6 GB | 4.8 s | 5.1 GB |
| **合计** | **8.5 min** | **33.6 GB** | **1.6 min** | **5.1 GB** |

Cargo 在每个 worktree 里把一切都重编一遍；本 fork 只编一次：依赖是共享的，你自己那些
文件没变的 crate 也是共享的，所以后面的 worktree 只链接自己的二进制。共享构建目录会
自己维持在大小上限之内（最近一天最大构建的 2 倍）。

在两 worktree 之间编辑和撤销（三次运行取中位数）：

| 步骤 | Cargo | 本 fork | Cargo + nightly | 本 fork + nightly ¹ |
|---|---:|---:|---:|---:|
| 改一个核心 crate | 9.1 s | 9.7 s | 10.4 s | 9.2 s |
| 再改一次 | 8.7 s | 9.8 s | 11.8 s | 9.4 s |
| 撤销改动 | 8.8 s | 3.4 s | 10.4 s | 3.2 s |
| 两个 worktree 的磁盘 | 14 GB | 5.6 GB | 14 GB | 4.3 GB |

¹ 本地 crate 用 Cranelift；Cargo 用 LLVM。

编辑后的重建耗时和官方 Cargo 基本持平（最多慢约 1 秒），包括「从一个 worktree 拿了
全部构建、在另一个 worktree 里首次编辑」的情况。撤销改动、切回原分支，会复用之前编好的
结果。

### 跨项目

同一台机器上依次 release 构建 Cargo 1.99.0 和本 fork：先 nsh，再
[mado](https://github.com/longbridge/mado)（330 个 crate 的独立仓库），然后从空构建目录
再编一次 mado（相当于新开 worktree 或 `cargo clean` 之后）：

| 构建 | Cargo | 本 fork |
|---|---:|---:|
| nsh 首次 | 207.9 s | 206.7 s |
| nsh 之后编 mado | 513.8 s | 379.2 s |
| 空构建目录再编 mado | 513.8 s ¹ | 16.2 s |
| nsh + mado 之后的磁盘 | 10.3 GB | 4.9 GB |

¹ Cargo 把 330 个 crate 全量重编；本 fork 只编 2 个，其余从
`~/.cargo/targets/shared-deps/` 取。

mado 的依赖用 `opt-level = 3`，nsh 用 0，所以两者几乎不共享（330 个 crate 里只有 1 个）；
本 fork 在 mado 首次构建上更快，是因为依赖不带调试信息。4.9 GB 是两项目录（2.3 GB 和
0.4 GB）加共享依赖（2.2 GB）。

### 本机实测（Windows 11、8 核、31 GB 内存）

同一 workspace、同一 commit 的 3 个 worktree：

| | 标准 cargo | 本 fork |
|---|---:|---:|
| 第 2 个 worktree 构建 | 全量重编（约 3.4 s 量级） | **约 1 s** |
| 项目 `target/` | 每个 139 MB | 首个 6.8 MB，其余几乎为 0 |
| 共享依赖目录 | 无 | 91 MB（91 MB 里 82 MB 是 shared-deps） |

大 crate（cargo 自身）真实编辑 + 重建：

| 工具链 | 耗时 |
|---|---:|
| 官方 cargo + stable LLVM | 3.42–3.55 s |
| 本 fork + stable LLVM | 3.60–3.62 s |
| 本 fork + nightly（自动 Cranelift） | **3.27–3.29 s** |

前端（类型检查 + 借用检查）的固定成本约 2.3 s，`-Zthreads` 对它的影响在 0–2% 以内——这也是
为什么没有去 fork rustc 的原因。

> 注意：本 fork 按**文件内容**判断变更，`touch` 一下不算改动。

## 改了什么

- **每个项目一个构建目录。** 你的 crate 编到 `~/.cargo/targets/<name>-<hash>/`；hash 来自
  仓库的 `origin` remote（没有就取主 `.git` 目录），所以不管 worktree 建在哪，所有 worktree、
  同一仓库的所有克隆都落到同一处。二进制仍然出现在 `./target`。
- **目录固定。** `./target` 和 `~/.cargo/targets` 不能挪：`--target-dir`、
  `CARGO_TARGET_DIR`、`build.target-dir`、`build.build-dir` 会被忽略并给出警告，免得旗标、
  环境变量或工具把产物打散到别处。
- **依赖全项目共享。** registry 和 git 依赖在 `~/.cargo/targets/shared-deps/` 只编一次，
  同一版本、features 和 profile 的任意项目都能复用。构建方式不同的项目（别的 linker、
  不同的 `RUSTFLAGS`、build script 监视的变量不同）各留一份，不会互相重建。
  `cargo check`、clippy、rust-analyzer 和 `cargo doc` 共用同一份结果：build 之后再 check，
  只需要看自己的 crate。
- **你自己的 crate 也跨 worktree 共享。** workspace 里的 crate 按文件内容分键，而不是按
  checkout 位置，所以同一 commit 的新 worktree 能复用别的 worktree 编过的每个 crate，
  切回原分支也能复用。改一个测试或二进制只重建那个 target。build script 也按
  `rerun-if-changed` / `rerun-if-env-changed` 的内容共享。build script 什么都没打印、
  提到了 checkout 路径、监视了不存在的文件或 git 元数据，以及自己读自身路径
  （`env!("CARGO_MANIFEST_DIR")`）的 crate，仍然按 worktree 各编各的。worktree 之间还共享
  rustc 的增量缓存，所以新 worktree 的第一次编辑也是增量的。为了让这一点成立，rustc 把
  编译目录记作 `.`（`-Zremap-cwd-prefix=.`；stable 上通过 `RUSTC_BOOTSTRAP=1`，并且禁止
  任何 `#![feature]`），所以调试器请从 workspace 根目录启动。
- **自己清理自己。** 每次构建后最多每小时一次：某项目的 unit 一天没用就删；再按 LRU 删到
  不超过「最近一天最大构建的 2 倍」。共享依赖保留 7 天、上限 50 GiB。其它项目同样处理：
  一天没构建就删增量缓存（通常是它体积的大头），7 天没构建就整个删掉；所有项目合计不超过
  50 GiB，最近 6 小时内构建过的除外。磁盘剩余不足 5%（或不足 20 GiB）时，最久没构建的
  项目无条件删除——磁盘满了什么构建都跑不了。编辑后被替换掉的 unit 立即删除，除非还有
  其它 worktree 在用。共享依赖因为下层变了而重建（`cargo update`、别的项目的 lockfile、
  git 依赖的新快照）时，只留最新一份到一周结束；旧的一天后删。`CARGO_TARGET_TMPDIR` 里
  一天没人写过的目录也删；`./target` 里对应 unit 已删的二进制也删；官方 Cargo 才会写的
  `deps/`、`incremental/`、`build/`、`.fingerprint/`，一小时没人写就删。正在被构建锁住的
  东西不删。
- **macOS 上没有重复的目标文件。** 调试器和 backtrace 读 rlib 里的 object，所以 rustc
  留在旁边的那些松散副本被删掉。
- **worktree 并发构建。** 开了细粒度锁：两个构建同时需要同一个依赖时，一个编、另一个等
  （显示 `Blocking`）并复用结果。
- **dev 构建少放调试信息。** workspace 成员只留行表，依赖完全不留。profile 里显式设置了
  `debug` 的仍然以你为准。
- **nightly 上元数据只存一份。** rlib 通常还嵌一份 `.rmeta`，nightly rustc 上不再嵌
  （`-Zembed-metadata=no`，与上游 nightly Cargo 一致），共享依赖省约 30%。
- **nightly 上用 Cranelift。** `cargo build` 用 Cranelift 编本地 crate，前端最多 8 线程
  （`-Zthreads`）。测试和 release 构建仍用 LLVM。

以上全部是默认值。要改：

```toml
# ~/.cargo/config.toml
[build.gc]
home = "D:/rust-build/targets"  # 本 fork 新增：共享构建目录放到这里
max-size = "auto"     # 或 "15 GiB"、"none"
shared-max-size = "50 GiB"  # 或 "none"
projects-max-size = "50 GiB"  # 或 "none"
max-unused = "1 day"
shared-max-unused = "7 days"
frequency = "1 hour"  # 或 "always"、"never"
enabled = true
```

`CARGO_SHARED_DEPS=0` 让依赖留在项目构建目录里；`CARGO_SHARED_HOME` 优先级高于
`[build.gc] home`；`CARGO_CHECK_SHARED_DEPS=0` 让 `cargo check` 只检查依赖；
`CARGO_SHARE_WORKSPACE_UNITS=0` 让 workspace crate 按 worktree 各编各的；
`CARGO_DEV_CRANELIFT=0` 在 nightly 上也用 LLVM；`CARGO_RUSTC_THREADS=1` 关掉并行前端。

## 脚本

| 脚本 | 作用 |
|---|---|
| `scripts/install.sh` | macOS / Linux 一键安装（覆盖 rustup 代理，装守护，可 `--uninstall`） |
| `scripts/install.ps1` | Windows 一键安装（同上，Windows 无守护） |
| `scripts/package.sh` | 一键打包：在本地按当前平台编 release 二进制，产出 `dist/cargo-<版本>-<目标>.tar.gz`（Windows 为 `.zip`）+ `SHA256SUMS` |
| `scripts/package.ps1` | 同上（Windows PowerShell） |
| `scripts/release.sh` | 一键发布：校验/打 tag/推 tag，触发 `.github/workflows/release.yml` 在 GitHub 上多平台构建并创建 Release，或直接用 `gh` 上传本地已打的包 |
| `scripts/release.ps1` | 同上（Windows PowerShell） |

示例：

```sh
# 打本地包（默认 release 构建当前平台）
sh scripts/package.sh

# 打全部平台（本机工具链能交叉编译到的；其它平台交给 CI）
sh scripts/package.sh --all

# 发布：打 tag 并推送到 GitHub（触发 GitHub Actions 出多平台包）
sh scripts/release.sh 0.102.0-1
```

## 从源码编译

需要 `cargo`（任意 1.89+ 即可）和 C 编译器，Windows 还需要 VS Build Tools。

```sh
cargo build --release --bin cargo
./target/release/cargo -V
```

GitHub 上的正式发布走 `.github/workflows/release.yml`：推一个
`v<cargo 版本>[-N]` 的 tag（如 `v0.102.0-1`）即可。`publish.py` 是上游的打包脚本。

## 已知限制

- `build.gc.home` / `CARGO_SHARED_HOME` 是本 fork 新增的；上游 huacnlee/cargo 没有。
- Windows 上 `rustup self update` 会把 `cargo.exe` 换回 rustup 代理，且本 fork 没有
  Windows 守护进程——重跑一次安装脚本即可。
- 安装脚本会**替换** `$CARGO_HOME/bin/cargo`；原版会被备份成 `cargo.rustup`，卸载可还原。
- 自动更新（最多一天一次）在 release 构建且已安装时生效，`CARGO_FORK_AUTO_UPDATE=0`
  关闭，CI 里默认关闭。自更新指向 `Zk3619/cargo` 的 Release。

## 许可

Cargo 主要按 MIT 和 Apache-2.0 双许可发布。

见 `LICENSE-APACHE`、`LICENSE-MIT`。

### 第三方软件

本产品包含 OpenSSL 项目为 OpenSSL 工具包开发的软件（见 `LICENSE-APACHE` 等）。

以二进制形式分发时，本产品包含受 GNU General Public License v2（带链接例外）许可的软件，
来自其[上游仓库](https://github.com/rust-lang/cargo)。

见 `LICENSE-THIRD-PARTY`。
