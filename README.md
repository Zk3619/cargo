# A Cargo fork that shares and self-cleans its build directory

<div align="center">

**Stop deleting `target`.**

[Install](#install) · [What changes](#what-changes) · [Configuration](#configuration) ·
[Scripts & CI](#scripts-and-ci) · [Benchmarks](#benchmarks) · [中文文档](README.zh.md)

</div>

---

## Why this fork exists

Git worktrees, `cargo run` loops and a dozen AI agents on one machine all want
the same thing: *another* `target` folder. Stock Cargo copies every dependency
into each one, so five worktrees of one project mean five full builds and five
times the RAM-crashing disk usage. Cleaning `target` fixes the disk but throws
away the work, and the next build starts from zero.

This fork removes the choice. Your crates build in **one shared directory per
project** (keyed by the repository's remote, so every worktree and clone lands
there), registry and git dependencies build **once for the whole machine**,
and a battery of defaults keeps the directory from ever outgrowing its budget
on its own. You install it and you are done: no configuration, no `cargo clean`.

It is a fork of [**rust-lang/cargo**](https://github.com/rust-lang/cargo) with
the additions below. All upstream behaviour and flags keep working; the
changes are defaults you can turn off.

## What this fork adds

| Area | Additions in this fork |
|---|---|
| **Location** | `[build.gc] home` in `config.toml` and `CARGO_SHARED_HOME` move the per-project and shared dependency build directories off a full system drive. Default stays `~/.cargo/targets`. |
| **GC defaults** | `max-unused` lowered from 1 day to **12 hours**; the window and `keep-incremental` are configurable; incremental caches are kept per crate only while it is actively edited. |
| **Commands** | `cargo clean --shared` empties the machine-wide dependency build dir in one shot; `cargo doctor` prints where artifacts live, how much space they use, what the GC will do, and warns about a nearly full disk or a relative `build.gc.home`. |
| **Cross-platform** | Installers and docs cover Windows / macOS / Linux, not Windows alone. Both languages documented: this README and [README.zh.md](README.zh.md). |
| **Upstream tracking** | A scheduled merge job keeps rust-lang/cargo changes flowing into this branch without dropping the fork's own commits (see [Scripts & CI](#scripts-and-ci)). |
| **Repository identity** | Version output, self-update and CI point at `Zk3619/cargo`; the fork's binary build is what the installers ship. |

## Platform support

| Platform | Install one-liner | Guard against `rustup self update` replacing it |
|---|---|---|
| macOS | `curl -fsSL https://zk3619.github.io/cargo/install.sh \| sh` | launchd agent |
| Linux | `curl -fsSL https://zk3619.github.io/cargo/install.sh \| sh` | systemd user unit |
| Windows | `irm https://zk3619.github.io/cargo/install.ps1 \| iex` | none — rerun the installer after `rustup self update` |

Local build and release: `scripts/install.sh` / `scripts/install.ps1`
(`--local PATH` / `-Local PATH`). All installers keep the old binary as
`cargo.rustup`; `--uninstall` / `-Uninstall` restores it.

## Install

macOS / Linux:

```sh
curl -fsSL https://zk3619.github.io/cargo/install.sh | sh
```

Windows (PowerShell):

```powershell
irm https://zk3619.github.io/cargo/install.ps1 | iex
```

This replaces `~/.cargo/bin/cargo` and keeps the rustup proxy as
`cargo.rustup`, so `cargo +nightly` and `rust-toolchain.toml` keep working. If
you have a nightly toolchain, the installer adds its Cranelift component.

`rustup self update` (which `rustup update` runs by default) would put the
rustup proxy back and quietly rebuild every `./target` again. The installer
turns off rustup's automatic self-update (`rustup self update` still works),
and on macOS and Linux installs a guard — a launchd agent or a systemd user
unit — that restores this cargo as soon as anything replaces it (log:
`~/.cargo/bin/.cargo-fork/guard.log`). `--no-guard` skips it; on Windows,
rerun the installer after `rustup self update`.

Uninstall is the same script: `--uninstall` (`-Uninstall` on Windows) puts the
rustup proxy back and undoes the rest — the guard, the `auto-self-update`
value, the Cranelift component only if this installer added it, and the
`.cargo-fork/` records; see [Scripts and CI](#scripts-and-ci).

Check which cargo is active:

```console
$ cargo -V
cargo 1.102.0 (ae70de82f 2026-12-27) (Zk3619/cargo, https://zk3619.github.io/cargo/)
```

The fork keeps itself up to date: at most once a day, after a command, cargo
checks the latest release in the background and installs it (checksum
verified, renamed into place, so running builds are not disturbed). The last
result is in `~/.cargo/.fork-update.log`; `CARGO_FORK_AUTO_UPDATE=0` turns it
off (it is also off when `CI` is set). `cargo self-update` updates immediately
and prints the result.

To uninstall and restore the rustup proxy:

```sh
curl -fsSL https://zk3619.github.io/cargo/install.sh | sh -s -- --uninstall
```

```powershell
& ([scriptblock]::Create((irm https://zk3619.github.io/cargo/install.ps1))) -Uninstall
```

## What changes

- **One build directory per project.** Your crates build in
  `<shared-root>/<name>-<hash>/`; the shared root defaults to
  `~/.cargo/targets`, can be changed with `[build.gc] home` or
  `CARGO_SHARED_HOME`, and the hash comes from the repository's
  `origin` remote (or, without one, its main `.git` directory), so every
  worktree and every clone of the same repository lands there wherever it is
  created. Binaries still appear in `./target`.
- **Configurable shared storage.** The shared roots are not tied to the
  system drive: set `[build.gc] home = "D:/cargo/targets"` in
  `config.toml`, or set `CARGO_SHARED_HOME` to override the TOML value for one
  command. An absolute path can point to another drive; a relative path
  resolves against the working directory. `cargo doctor` shows which source
  won. `./target` is still the binary output directory:
  `--target-dir`, `CARGO_TARGET_DIR`, `build.target-dir` and `build.build-dir`
  are ignored with a warning for intermediate build storage.
- **Dependencies are shared by every project.** Registry and git dependencies
  build once in `<shared-root>/shared-deps/` and are reused by any project
  that needs the same version, features and profile — the way Go's build cache
  works. Projects that build them differently (another linker or `RUSTFLAGS`,
  other values of the variables a build script watches) keep a copy each
  instead of rebuilding each other's. `cargo check`, clippy, rust-analyzer and
  `cargo doc` reuse the same builds instead of checking each dependency again:
  after a build, a check only looks at your own crates.
- **Your own crates are shared by worktrees too.** A workspace crate is keyed
  by the content of its files instead of the checkout it is in, so a new
  worktree of the same commit reuses every crate another worktree built, and
  switching back to a branch reuses what it built before. Editing a test or a
  binary rebuilds only that target. A build script's run is shared too, by the
  content of what its `rerun-if-changed` and `rerun-if-env-changed` name.
  The same content-keyed units live in `<shared-root>/shared-deps/`, so
  another project directory with the same workspace crates reuses them too.
  Worktrees also share rustc's incremental caches, so the first edit in a new
  worktree is incremental too. For this rustc records `.` as the compile
  directory (`-Zremap-cwd-prefix=.`; on stable through `RUSTC_BOOTSTRAP=1`
  with no `#![feature]` allowed), so start a debugger from the workspace root.
- **It cleans itself.** After a build, at most once an hour, units unused for
  **12 hours** are removed, then the least recently used ones until the
  directory fits twice its largest build of the last 12 hours. Shared
  dependencies are kept for 7 days and fit 50 GiB. Other projects are collected
  in the same pass: one not built for 12 hours loses its incremental caches
  (often most of its size, and only the next edit is slower); one not built for
  7 days is removed whole; all projects together fit 50 GiB, the least recently
  built going first, except those built in the last 6 hours. When the disk has
  less than 5% free (at most 20 GiB), the least recently built projects go
  whatever their age. Nothing a running build has locked is removed.
- **Incremental caches are trimmed by activity.** Per crate, you keep up to
  **2** incremental directories while the crate has been edited in the last
  6 hours (so editing back and forth stays fast), and only the newest otherwise.
  Configurable with `build.gc.keep-incremental`.
- **New commands.**
  - `cargo clean --shared` (or `--dry-run`) empties
    `<shared-root>/shared-deps` — the machine-wide dependency cache — in one
    command, without touching your projects.
  - `cargo doctor` prints the active build dir, the shared dirs and their sizes,
    the GC settings in effect, and warns about a nearly full disk or a relative
    `build.gc.home`.
- **No duplicate object files on macOS.** Debuggers and backtraces read the
  objects inside each rlib, so the loose copies rustc leaves beside it are
  removed.
- **Worktrees build at the same time.** Fine-grained locking is on. When two
  builds need the same dependency at once, one compiles it and the other reuses
  the result, showing `Blocking` while it waits.
- **Less debug info in dev builds.** Line tables for workspace members, none for
  dependencies. A `debug` setting in your profile still wins.
- **Metadata stored once on nightly.** An rlib no longer carries its own copy of
  the `.rmeta` (`-Zembed-metadata=no`), about 30% off the shared dependencies.
- **Cranelift on nightly.** `cargo build` compiles local crates with Cranelift
  and runs the front end on up to 8 threads (`-Zthreads`). Tests and release
  builds keep LLVM.

## Configuration

Every behaviour above is a default. To change one:

```toml
# ~/.cargo/config.toml
[build.gc]
enabled = true
home = "D:/cargo/targets"        # shared build root; default ~/.cargo/targets.
                                 # Absolute paths can cross drives; relative
                                 # paths resolve against the working directory
max-unused = "12 hours"          # unused build units
max-size = "auto"                # or "15 GiB", "none"; twice the largest build
frequency = "1 hour"             # or "always", "never"
keep-incremental = 2             # incremental dirs per crate edited in the last 6h
shared-max-unused = "7 days"     # shared dependencies and idle projects
shared-max-size = "50 GiB"       # shared dependency cache; or "none"
projects-max-size = "50 GiB"     # all other projects together; or "none"
```

Environment switches:

| Variable | Effect |
|---|---|
| `CARGO_SHARED_HOME` | Shared build root; overrides `build.gc.home` for one command (empty value falls back to TOML) |
| `CARGO_SHARED_DEPS=0` | Keep dependencies in the project's build directory |
| `CARGO_CHECK_SHARED_DEPS=0` | Only check dependencies inside `cargo check` |
| `CARGO_SHARE_WORKSPACE_UNITS=0` | Build your crates per worktree instead of shared |
| `CARGO_DEV_CRANELIFT=0` | Keep LLVM on nightly |
| `CARGO_RUSTC_THREADS=1` | Single-threaded front end |

## Scripts and CI

| Script | What it does |
|---|---|
| `install.sh` / `install.ps1` | Published one-liners: download a release, replace `cargo`, keep `cargo.rustup`, install the guard, `--uninstall` to restore |
| `scripts/install.sh` / `scripts/install.ps1` | Same logic plus `--local PATH` / `-Local PATH` to install a locally built binary, `--no-rustup` to skip rustup changes, `--no-guard` |
| `.github/workflows/main.yml` | Upstream Cargo CI (build, tests, rustfmt, clippy) |
| `.github/workflows/release.yml` | Builds binaries for all platforms on a `v*` tag and publishes the GitHub release |
| `.github/workflows/upstream-sync.yml` | Weekly (and on demand) merge of upstream rust-lang/cargo into this branch, keeping the fork's commits; opens a PR for review |
| `.github/workflows/release-home.yml`, `website.yml` | Publish `install.sh` / `install.ps1` and the website at <https://zk3619.github.io/cargo/> |

Build this fork locally:

```sh
git clone https://github.com/Zk3619/cargo.git
cd cargo
cargo build --release   # target/release/cargo
scripts/install.sh --local target/release/cargo      # macOS/Linux
scripts/install.ps1 -Local target\release\cargo.exe  # Windows
```

The same script removes what it installed: `--uninstall` / `-Uninstall`
restores the rustup proxy, the original `rustup` `auto-self-update` setting,
and removes the Cranelift component only if the installer was the one that
added it — the machine is back to the official setup. It is one script because
uninstall has to undo exactly what install recorded (the binary it replaced,
the guard, which rustup settings it touched), and that record lives next to
the install in `.cargo-fork/`. A separate uninstaller would have to duplicate
every one of those paths and flags and drift from the installer.

## Benchmarks

### Measured on this machine (strictly controlled)

Environment: Windows 11 (10.0.26300), Intel Core i9-13980HX (24 cores / 32
threads), 31.6 GB RAM, Rust 1.99.1 stable (`rustc 1.99.1 (58cf8f9c3
2026-10-13)`). Each run compares three candidates: stock cargo 1.99.1, the
upstream `huacnlee/cargo` 1.102.0 release build, and this fork's 1.102.0
release build; no compiler cache. The workload is a synthetic workspace with 8
locally chained crates plus `anyhow`, `thiserror`, `serde` (with `derive`),
`serde_json`, `regex`, `once_cell`, `rand` and `tokio` — 34 packages in total —
and a 520 path-crate workspace with the same registry dependencies. All numbers
below come from `bench_strict.py`; the control variables:

- Each candidate gets its **own fresh repository, worktrees and `CARGO_HOME`**
  per cycle; nothing is shared between them except a copy of the registry
  cache, downloaded once beforehand, so **neither touches the network** and
  neither downloads during the run (`CARGO_NET_OFFLINE=true`, a committed
  `Cargo.lock`).
- The order **rotates per cycle** (stock→huacnlee→fork, then
  huacnlee→fork→stock, …), so system warm-up favours no candidate.
- Disk is counted **once per inode** across each candidate's project
  `target/` directories and its shared build directory together. This includes
  `huacnlee/cargo`'s `CARGO_HOME/targets` storage as well as this fork's
  `shared-targets/`; counting only project `target/` would under-report both
  forks.

Per cycle, seconds for the three worktree builds (wt1, wt2, wt3):

| Cycle | Stock | huacnlee/cargo | This fork |
|---|---|---|---|
| 1 (stock first) | 7.19 / 7.53 / 7.15 | 6.40 / 0.50 / 0.48 | 6.48 / 0.32 / 0.35 |
| 2 (huacnlee first) | 7.78 / 7.70 / 7.67 | 6.66 / 0.45 / 0.46 | 6.33 / 0.30 / 0.29 |
| 3 (fork first) | 7.87 / 7.81 / 7.91 | 6.84 / 0.50 / 0.49 | 7.08 / 0.35 / 0.39 |

Disk after all three worktrees, per cycle (identical across cycles):

| | Stock | huacnlee/cargo | This fork |
|---|---:|---:|---:|
| Project `target/` dirs | 581.4 MiB | 1.4 MiB | 1.4 MiB |
| Shared build storage | — | 150.3 MiB (`CARGO_HOME/targets`) | 150.3 MiB (`shared-targets`) |
| **Total** | **193.8 MiB on disk** | **151.7 MiB** | **151.7 MiB** |

Stock Cargo recompiles all 34 packages in every worktree (about 7.7 s each).
`huacnlee/cargo` and this fork compile once and reuse the result in later
worktrees; this fork's reused worktrees are about 0.29–0.39 s against
huacnlee's 0.45–0.55 s, and both use about 152 MiB rather than stock's 194 MiB
(inode-deduplicated actual disk usage).

Reproduce a matrix:

```text
python -I bench_strict.py --stock <stock-cargo> \
  --huacnlee <huacnlee-cargo> --fork <fork-cargo> \
  --workspace-sizes 34 520 --cycles 3 --cross-project --work-dir <dir>
```

After worktree 2 is warmed, three simulated agent modes edit and rebuild (three
rounds, then undo). The table is the median of the three rounds; disk is the
inode-deduplicated total after the edited build:

| Edit mode | Stock | huacnlee/cargo | This fork |
|---|---:|---:|---:|
| Different files | 1.50 s / 194.1 MiB | 1.24 s / 153.5 MiB | **1.08 s / 153.5 MiB** |
| Same file (three agents) | 1.31 s / 194.1 MiB | 1.09 s / 153.5 MiB | **0.95 s / 153.5 MiB** |
| Mixed (same + different files) | 1.35 s / 194.1 MiB | 1.12 s / 153.5 MiB | **0.99 s / 153.5 MiB** |
| Undo after edits | 1.33–1.65 s | 1.11–1.27 s | **0.92–1.07 s** |

The three modes are not equivalent workloads: editing one file invalidates one
chain unit, while editing three files invalidates more downstream work. All
three were run on the same warmed worktree per candidate, with real source
content changes and an undo round.

### Parallel `check` / `build` / `test` on this machine

On a cold worktree with a mixed multi-agent edit applied, running `check`,
`build` and `test --no-run` one after another, then all three at once:

| Command set | Stock cargo | huacnlee/cargo | This fork |
|---|---:|---:|---:|
| Sequential `check` → `build` → `test --no-run` | 13.78 s / 260.9 MiB | 9.32 s / 185.1 MiB | **8.64 s / 185.1 MiB** |
| Parallel `check` + `build` + `test --no-run` | 13.42 s / 260.9 MiB | 8.89 s / 185.1 MiB | **7.36 s / 184.8 MiB** |

`check` and `build`/`test` write to different build units, so this fork allows
`check` to run beside them; stock Cargo queues all three on one build-dir lock.
The parallel run is faster than the sequential run for the two shared caches;
the improvement is modest because all three commands share the same workspace
and CPU here.

### Cross-project reuse on this machine

Two projects in different directories with identical sources, dependencies and
`Cargo.lock`, built one after the other with a clean build state:

| | Stock | huacnlee/cargo | This fork |
|---|---:|---:|---:|
| First project (empty build dir) | 8.26 s | 7.11 s | 6.91 s |
| Second project (empty build dir) | 7.90 s | 1.28 s | **1.07 s** |
| Combined disk after both projects | 387.6 MiB | 153.5 MiB | **153.5 MiB** |

Stock rebuilds all 34 packages in the second project. Both shared caches reuse
the first project's artifacts; this fork's content-keyed reuse is slightly
faster than huacnlee's, and both keep one deduplicated shared cache.

### Large workspace (520 crates)

A synthetic workspace of 520 path crates on this machine (same environment,
stock cargo 1.99.1 vs huacnlee/cargo 1.102.0 and this fork 1.102.0 release
builds), three fresh worktrees of the same commit, each built once. The first
crate pulls in the same registry dependencies as above; the rest form a layered
graph over earlier crates.

| | Stock cargo | huacnlee/cargo | This fork |
|---|---:|---:|---:|
| Worktree 1 | 33.44 s | 37.24 s | **23.02 s** |
| Worktree 2 | 33.66 s | 23.05 s | **4.33 s** |
| Worktree 3 | 33.82 s | 23.65 s | **4.78 s** |
| Disk after all three (inodes once) | 219.3 MiB | 176.1 MiB | **176.5 MiB** |

Stock Cargo recompiles all 520 crates in every worktree. `huacnlee/cargo` and
this fork compile once and reuse later worktrees; this fork's content-keyed
workspace units make the later worktrees about five times faster than
huacnlee's here, with nearly identical deduplicated disk use.

On worktree 2, the same three multi-agent edit modes (three rounds, then undo).
The table is the median round; disk is the deduplicated total after the edited
build:

| Edit mode | Stock | huacnlee/cargo | This fork |
|---|---:|---:|---:|
| Different files | 8.18 s / 222.1 MiB | 27.27 s / 179.4 MiB | **7.88 s / 179.8 MiB** |
| Same file (three agents) | 6.16 s / 222.1 MiB | 25.17 s / 179.4 MiB | **6.49 s / 179.7 MiB** |
| Mixed (same + different files) | 8.20 s / 222.1 MiB | 27.59 s / 179.4 MiB | **7.93 s / 179.7 MiB** |
| Undo | 6.23–8.20 s | 26.70–27.74 s | **6.58–8.19 s** |

Editing recompiles the affected downstream graph. On this 520-crate synthetic
graph this fork is close to stock on edited rounds and much faster than
huacnlee, while retaining the deduplicated shared-cache disk advantage.

`check`, `build` and `test --no-run` on a cold worktree with a mixed edit, one
after another, then all three at once:

| Command set | Stock cargo | huacnlee/cargo | This fork |
|---|---:|---:|---:|
| Sequential `check` → `build` → `test --no-run` | 98.52 s / 2214.1 MiB | 140.38 s / 2130.5 MiB | **70.14 s / 2130.6 MiB** |
| Parallel `check` + `build` + `test --no-run` | 94.02 s / 2214.1 MiB | 126.20 s / 2130.5 MiB | **53.41 s / 2130.4 MiB** |

The fork lets `check` run beside `build`/`test` (different build units), and
its shared dependencies are already available, so both rows are faster here.

A second 520-crate project in another directory with the same `Cargo.lock`,
built from an empty build directory:

| | Stock | huacnlee/cargo | This fork |
|---|---:|---:|---:|
| First project | 35.03 s | 38.72 s | **19.07 s** |
| Second project | 35.27 s | 25.22 s | **5.81 s** |
| Combined disk after both | 438.5 MiB | 202.3 MiB | **179.9 MiB** |

This fork reuses the content-keyed `bench_*` crates from its shared cache and
only relinks the local binary; huacnlee reuses its shared cache too but is
slower on this graph, and stock recompiles everything.

### Reference numbers (from the upstream fork, 8-core Apple Silicon Mac, Rust 1.99)

Published earlier on [nsh](https://github.com/longbridge/nsh) (525 crates),
reproduced here for reference — not measured on this machine:

| Worktree (nsh) | Cargo | Disk | This fork | Disk |
|---|---:|---:|---:|---:|
| 1 | 111.4 s | 6.7 GB | 77.2 s | 3.7 GB |
| 2 | 106.4 s | 13.4 GB | 5.1 s | 4.0 GB |
| 3 | 108.6 s | 20.1 GB | 4.8 s | 4.4 GB |
| 4 | 93.8 s | 26.9 GB | 4.8 s | 4.8 GB |
| 5 | 87.6 s | 33.6 GB | 4.8 s | 5.1 GB |
| **Total** | **8.5 min** | **33.6 GB** | **1.6 min** | **5.1 GB** |

Editing and undoing in the second of two worktrees of nsh, median of three
runs:

| Step | Cargo | This fork | Cargo, nightly | This fork, nightly ¹ |
|---|---:|---:|---:|---:|
| Edit a core crate | 9.1 s | 9.7 s | 10.4 s | 9.2 s |
| Edit it again | 8.7 s | 9.8 s | 11.8 s | 9.4 s |
| Undo the edit | 8.8 s | 3.4 s | 10.4 s | 3.2 s |
| Disk, both worktrees | 14 GB | 5.6 GB | 14 GB | 4.3 GB |

¹ Cranelift for your crates; Cargo uses LLVM.

## Repository layout

```
.
├── src/                      # cargo binary and library
│   ├── compiler/build_dir_gc.rs   # the build-dir garbage collector
│   ├── bin/cargo/commands/        # clean, doctor, self-update, …
│   └── context/mod.rs            # shared_targets_dir (build.gc.home / CARGO_SHARED_HOME)
├── crates/cargo-util-config/      # config schema, incl. [build.gc] keys
├── install.sh / install.ps1       # published one-liners (install and --uninstall)
├── scripts/                      # installers with --local support
├── bench_strict.py               # the controlled benchmark behind the numbers above
├── docs/OPTIMIZATION-NOTES.zh.md # remaining optimization analysis (中文)
├── README.md / README.zh.md      # this file / 中文说明
└── website/                      # https://zk3619.github.io/cargo/
```

## Acknowledgements

This fork builds on:

- **[rust-lang/cargo](https://github.com/rust-lang/cargo)** — the Cargo team
  and every contributor: Cargo itself, its test suite, and the behaviour this
  fork keeps unchanged by default. This repository tracks it.
- **[huacnlee/cargo](https://github.com/huacnlee/cargo)** — the fork this
  repository and its website are forked from: the one-shared-build-dir-per-
  project idea, the machine-wide `shared-deps` cache, content-keyed workspace
  units, fine-grained locking, and the `-Zremap-cwd-prefix` trick that lets
  worktrees share incremental caches. Its published nsh measurements are kept
  above as reference numbers.

## License

This fork is distributed under the same terms as Cargo: **MIT OR Apache-2.0**.
See [LICENSE-MIT](LICENSE-MIT) and [LICENSE-APACHE](LICENSE-APACHE). Third-party
notices are in [LICENSE-THIRD-PARTY](LICENSE-THIRD-PARTY).

> [!NOTE]
> Cargo as distributed with Rust is maintained by the Cargo team. This document
> and the additions described above are maintained here, in `Zk3619/cargo`;
> upstream Cargo behaviour and documentation remain those of the Cargo team.

## Screenshot

![Disktree treemap of a home directory: ~/.cargo/targets is 41.7 GB of 99.5 GB, with 711.9 GB of the disk free.](website/public/disktree.webp)

Five days straight on a Linux and a macOS machine, with no `target` cleaned and no full disk.
All Rust build output on that machine is 41.7 GB.

Background: [why this exists](https://zk3619.github.io/cargo/why/) (upstream author's write-up).


---

# Upstream Cargo

The rest of this file is the upstream Cargo README, kept for reference.

Cargo downloads your Rust project's dependencies and compiles your project.

**To start using Cargo**, learn more at [The Cargo Book](https://doc.rust-lang.org/cargo/).

**To start developing Cargo itself**, read the [Cargo Contributor Guide](https://rust-lang.github.io/cargo/contrib/).

## Compiling from source

### Requirements

* `cargo` and `rustc`
* A C compiler [for your platform](https://github.com/rust-lang/cc-rs#compile-time-requirements)
* `git` (to clone this repository)

**Optional system libraries** (vendored versions are used automatically when
the system does not provide them):

* [`libcurl`](https://curl.se/libcurl/) — network transfers.
* [`libgit2`](https://libgit2.org/) — fetching git dependencies.
* [`libssh2`](https://libssh2.org/) — SSH access to git repositories.
* [`libz`](https://zlib.net/) (zlib) — used by the above C libraries.
  (Rust code uses [`zlib-rs`](https://github.com/trifectatechfoundation/zlib-rs).)

On macOS the common installation directories from Homebrew, MacPorts or pkgsrc
are checked; otherwise `pkg-config` is used. On Windows, Schannel is used.

### Compiling

```sh
git clone https://github.com/Zk3619/cargo.git
cd cargo
cargo build --release
```

## Adding new subcommands to Cargo

Cargo is designed to be extensible with new subcommands without having to
modify Cargo itself. See [Custom subcommands](https://doc.rust-lang.org/cargo/reference/external-tools.html#custom-subcommands)
and the [Cargo Plugins category](https://crates.io/categories/development-tools::cargo-plugins)
on crates.io.

## Releases

Cargo releases coincide with Rust releases. High-level release notes are part
of [Rust's release notes](https://github.com/rust-lang/rust/blob/master/RELEASES.md);
detailed notes are in the [changelog](https://doc.rust-lang.org/nightly/cargo/CHANGELOG.html).

## Reporting issues

Upstream Cargo issues go to the [rust-lang/cargo issue tracker](https://github.com/rust-lang/cargo/issues).
Issues specific to this fork's additions go to [Zk3619/cargo issues](https://github.com/Zk3619/cargo/issues).

## Contributing

See the **[Cargo Contributor Guide](https://rust-lang.github.io/cargo/contrib/)**.
Code documentation: <https://doc.rust-lang.org/nightly/nightly-rustc/cargo/>.

### Third party software

This product includes software developed by the OpenSSL Project for use in the
OpenSSL Toolkit (<https://www.openssl.org/>). In binary form, this product
includes software licensed under the terms of the GNU General Public License,
version 2, with a linking exception, obtainable from the
[upstream repository](https://github.com/libgit2/libgit2).
See [LICENSE-THIRD-PARTY](LICENSE-THIRD-PARTY) for details.
