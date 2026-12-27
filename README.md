# Zk3619/cargo — a Cargo fork for fast, self-cleaning, cross-platform builds

<div align="center">

**Stop deleting `target`.**

A drop-in Cargo fork that shares one build directory across every git worktree,
every clone and every project on your machine, keeps it under a size limit on
its own, and never makes you sit through a full rebuild.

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

It is a fork of [**huacnlee/cargo**](https://github.com/huacnlee/cargo), itself
a fork of [**rust-lang/cargo**](https://github.com/rust-lang/cargo), with the
additions below. All upstream behaviour and flags keep working; the changes
are defaults you can turn off.

## What this fork adds on top of huacnlee/cargo

| Area | Additions in this fork |
|---|---|
| **Location** | `[build.gc] home` in `config.toml` and `CARGO_SHARED_HOME` move the per-project and shared dependency build directories off a full system drive. Default stays `~/.cargo/targets`. |
| **GC defaults** | `max-unused` lowered from 1 day to **12 hours**; the window and `keep-incremental` are configurable; incremental caches are kept per crate only while it is actively edited. |
| **Commands** | `cargo clean --shared` empties the machine-wide dependency build dir in one shot; `cargo doctor` prints where artifacts live, how much space they use, what the GC will do, and warns about a nearly full disk or a relative `build.gc.home`. |
| **Cross-platform** | Installers and docs cover Windows / macOS / Linux, not Windows alone. Both languages documented: this README and [README.zh.md](README.zh.md). |
| **Upstream tracking** | A scheduled merge job keeps rust-lang/cargo and huacnlee/cargo changes flowing into this branch without dropping the fork's own commits (see [Scripts & CI](#scripts-and-ci)). |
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
  `~/.cargo/targets/<name>-<hash>/`; the hash comes from the repository's
  `origin` remote (or, without one, its main `.git` directory), so every
  worktree and every clone of the same repository lands there wherever it is
  created. Binaries still appear in `./target`.
- **Fixed directories.** `./target` and `~/.cargo/targets` cannot be moved:
  `--target-dir`, `CARGO_TARGET_DIR`, `build.target-dir` and `build.build-dir`
  are ignored with a warning, so no flag, env var or tool can scatter build
  output elsewhere. (This fork adds `build.gc.home` / `CARGO_SHARED_HOME` as the
  supported way to relocate the shared roots.)
- **Dependencies are shared by every project.** Registry and git dependencies
  build once in `~/.cargo/targets/shared-deps/` and are reused by any project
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
    `~/.cargo/targets/shared-deps` — the machine-wide dependency cache — in one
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
home = "D:/rust-build/targets"   # move the shared roots; relative paths resolve
                                 # against the working directory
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
| `CARGO_SHARED_HOME` | Alternative to `build.gc.home`; overrides it for one command |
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
| `.github/workflows/upstream-sync.yml` | Weekly (and on demand) merge of upstream rust-lang/cargo and huacnlee/cargo into this branch, keeping the fork's commits; opens a PR for review |
| `.github/workflows/release-home.yml`, `website.yml` | Publish `install.sh` / `install.ps1` and the website at <https://zk3619.github.io/cargo/> |

Build this fork locally:

```sh
git clone https://github.com/Zk3619/cargo.git
cd cargo
cargo build --release   # target/release/cargo
scripts/install.sh --local target/release/cargo   # macOS/Linux
scripts/install.ps1 -Local target\release\cargo.exe  # Windows
```

## Benchmarks

[nsh](https://github.com/longbridge/nsh), a 525-crate workspace, dev build of
one binary on an 8-core Apple Silicon Mac, Rust 1.99 stable, no compiler cache.
Five fresh git worktrees of the same commit, built one after another:

| Worktree | Cargo | Disk, all worktrees | This fork | Disk, all worktrees |
|---|---:|---:|---:|---:|
| 1 | 111.4 s | 6.7 GB | 77.2 s | 3.7 GB |
| 2 | 106.4 s | 13.4 GB | 5.1 s | 4.0 GB |
| 3 | 108.6 s | 20.1 GB | 4.8 s | 4.4 GB |
| 4 | 93.8 s | 26.9 GB | 4.8 s | 4.8 GB |
| 5 | 87.6 s | 33.6 GB | 4.8 s | 5.1 GB |
| **Total** | **8.5 min** | **33.6 GB** | **1.6 min** | **5.1 GB** |

Cargo compiles everything again in each worktree. The fork compiles it once:
dependencies are shared, and so are your crates when their files are the same,
so each later worktree only links its binary.

Editing and undoing in the second of two worktrees, median of three runs:

| Step | Cargo | This fork | Cargo, nightly | This fork, nightly ¹ |
|---|---:|---:|---:|---:|
| Edit a core crate | 9.1 s | 9.7 s | 10.4 s | 9.2 s |
| Edit it again | 8.7 s | 9.8 s | 11.8 s | 9.4 s |
| Undo the edit | 8.8 s | 3.4 s | 10.4 s | 3.2 s |
| Disk, both worktrees | 14 GB | 5.6 GB | 14 GB | 4.3 GB |

¹ Cranelift for your crates; Cargo uses LLVM.

### Across projects

Release builds of Cargo 1.99.0 and this fork, run one after another on the same
machine: nsh, then [mado](https://github.com/longbridge/mado) (a 330-crate app
in its own repository), then mado again from an empty build directory:

| Build | Cargo | This fork |
|---|---:|---:|
| nsh, first build | 207.9 s | 206.7 s |
| mado, first build after nsh | 513.8 s | 379.2 s |
| mado again, empty build directory | 513.8 s ¹ | 16.2 s |
| Disk after nsh and mado | 10.3 GB | 4.9 GB |

¹ Cargo compiles all 330 crates again, as in its first build; the fork compiles
2 and takes the rest from `~/.cargo/targets/shared-deps/`.

The fork's 4.9 GB is both project directories (2.3 GB and 0.4 GB) plus the
shared dependencies (2.2 GB).

## Repository layout

```
.
├── src/                      # cargo binary and library
│   ├── compiler/build_dir_gc.rs   # the build-dir garbage collector
│   ├── bin/cargo/commands/        # clean, doctor, self-update, …
│   └── context/mod.rs            # shared_targets_dir (build.gc.home / CARGO_SHARED_HOME)
├── crates/cargo-util-config/      # config schema, incl. [build.gc] keys
├── install.sh / install.ps1       # published one-liners
├── scripts/                      # installers with --local support
├── docs/OPTIMIZATION-NOTES.zh.md # remaining optimization analysis (中文)
├── README.md / README.zh.md      # this file / 中文说明
└── website/                      # https://zk3619.github.io/cargo/
```

## Acknowledgements

This fork stands entirely on the work of others:

- [**rust-lang/cargo**](https://github.com/rust-lang/cargo) — the Cargo team
  and every contributor, for Cargo itself and its extensive test suite. This
  repository tracks it and carries all of its behaviour unchanged by default.
- [**huacnlee/cargo**](https://github.com/huacnlee/cargo) — the shared, self-GC-ing
  build directory this fork builds on: one build dir per project keyed by the
  repository remote, the machine-wide `shared-deps` cache, content-keyed
  workspace units, fine-grained locking and the `-Zremap-cwd-prefix` trick for
  worktree-shared incremental caches.
- [**longbridge**](https://github.com/longbridge) — for [nsh](https://github.com/longbridge/nsh)
  and [mado](https://github.com/longbridge/mado), the benchmarks above, and the
  real-world workloads that motivated this work.
- [**Disktree**](https://huacnlee.github.io/disktree/) — the disk-space
  visualisation in the screenshot below.
- The wider Rust build-tools ecosystem: `clap`, `walkdir`, `filetime`,
  `windows-sys` and the many crates Cargo depends on.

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

Background: [why this exists](https://zk3619.github.io/cargo/why/) · posts on X.

**If this helps you, please [sponsor the upstream author](https://github.com/sponsors/huacnlee).**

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
