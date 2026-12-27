"""Strict local benchmark: stock cargo vs Zk3619/cargo on this machine.

Controls:
  * each candidate gets its own fresh git repository + 2 worktrees + its own
    CARGO_HOME, all identical, on the same drive;
  * a registry seed (downloaded once by the stock cargo) is copied into each
    candidate's CARGO_HOME, so both start warm and no run touches the network;
  * each candidate builds its 3 worktrees in sequence, 3 cycles, alternating
    which candidate runs first;
  * disk is counted once per inode over project target dirs AND the shared
    targets dir together, so hard links are never double counted;
  * edit latency: 5 real content edits to bench_4 in worktree 2 + undo, each
    measured on both candidates.

    python -I bench_strict.py --stock <cargo.exe> --fork <cargo.exe> [--work-dir F:/bench]
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT_DEPS = """
anyhow = "1"
thiserror = "2"
serde = { version = "1", features = ["derive"] }
serde_json = "1"
regex = "1"
once_cell = "1"
rand = "0.8"
tokio = { version = "1", features = ["rt", "macros", "time", "io-util"] }
"""


def write_workspace(root: Path) -> None:
    members = [f"bench_{i}" for i in range(1, 9)]
    (root / "Cargo.toml").write_text(
        '[workspace]\nresolver = "2"\nmembers = [%s]\n'
        % ", ".join(f'"{m}"' for m in members)
    )
    for i, member in enumerate(members, start=1):
        d = root / member
        (d / "src").mkdir(parents=True, exist_ok=True)
        deps = [ROOT_DEPS] if i == 1 else [f'bench_{i - 1} = {{ path = "../bench_{i - 1}" }}\n']
        lib = "#![allow(dead_code)]\npub fn value_%d() -> u64 {\n" % i
        if i > 1:
            lib += "    let _ = bench_%d::value_%d();\n" % (i - 1, i - 1)
        lib += "    %d\n}\n" % i
        (d / "Cargo.toml").write_text(
            '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2021"\n\n'
            "[dependencies]\n%s" % (member, "".join(deps))
        )
        (d / "src/lib.rs").write_text(lib)
        if i == len(members):
            (d / "src/main.rs").write_text(
                'fn main() { println!("{}", bench_8::value_8()); }\n'
            )


def git(args, cwd):
    subprocess.run(["git"] + args, cwd=cwd, check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def du(*paths: Path):
    """Bytes on disk, each inode counted once across all given paths."""
    seen = set()
    total = 0
    for path in paths:
        if not path.exists():
            continue
        for dirpath, _dirs, files in os.walk(path):
            for f in files:
                try:
                    st = os.stat(os.path.join(dirpath, f))
                except OSError:
                    continue
                key = (st.st_dev, st.st_ino)
                if key in seen:
                    continue
                seen.add(key)
                total += getattr(st, "st_blocks", 0) * 512 or st.st_size
    return total


def run(cmd, cwd, env):
    start = time.perf_counter()
    subprocess.run(cmd, cwd=cwd, env=env, check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    return time.perf_counter() - start


def make_env(cargo_home: Path, shared_home: Path | None) -> dict:
    env = dict(os.environ)
    env["CARGO_HOME"] = str(cargo_home)
    for k in ("CARGO_TARGET_DIR", "CARGO_SHARED_HOME", "RUSTFLAGS",
              "CARGO_INCREMENTAL", "CARGO_BUILD_GC_FREQUENCY",
              "CARGO_SHARE_WORKSPACE_UNITS", "CARGO_SHARED_DEPS",
              "CARGO_CHECK_SHARED_DEPS", "CARGO_DEV_CRANELIFT",
              "CARGO_RUSTC_THREADS", "CARGO_HOME"):
        env.pop(k, None)
    env["CARGO_HOME"] = str(cargo_home)
    env["CARGO_NET_OFFLINE"] = "true"
    if shared_home is not None:
        env["CARGO_SHARED_HOME"] = str(shared_home)
    return env


def prepare_repo(work: Path, name: str, seed_registry: Path, seed_lock: str, cargo_home: Path):
    """Fresh repo + wt2/wt3, and a CARGO_HOME seeded with the registry cache."""
    root = work / name
    repo = root / "repo"
    repo.mkdir(parents=True)
    git(["init", "-q", "-b", "main"], repo)
    git(["config", "user.email", "bench@example.com"], repo)
    git(["config", "user.name", "bench"], repo)
    write_workspace(repo)
    (repo / "Cargo.lock").write_text(seed_lock)
    git(["add", "-A"], repo)
    git(["commit", "-qm", "bench"], repo)
    trees = [repo]
    for i in (2, 3):
        wt = root / f"wt{i}"
        git(["worktree", "add", "-q", str(wt), "-b", f"wt{i}"], repo)
        trees.append(wt)
    cargo_home.mkdir(parents=True, exist_ok=True)
    shutil.copytree(seed_registry, cargo_home / "registry", dirs_exist_ok=True)
    return root, trees


def cleanup(root: Path):
    # Git's .git objects are read-only on Windows.
    for dirpath, _dirs, files in os.walk(root):
        for f in files:
            try:
                os.chmod(os.path.join(dirpath, f), 0o666)
            except OSError:
                pass
    shutil.rmtree(root, ignore_errors=True)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--stock", required=True)
    ap.add_argument("--fork", required=True)
    ap.add_argument("--work-dir", default="F:/bench-strict")
    ap.add_argument("--cycles", type=int, default=3)
    args = ap.parse_args()

    work = Path(args.work_dir)
    if work.exists():
        for child in work.iterdir():
            if child.is_dir():
                cleanup(child)
            else:
                child.unlink(missing_ok=True)
    work.mkdir(parents=True, exist_ok=True)

    # Seed registry cache once with the stock cargo.
    seed = work / "seed"
    seed_home = seed / "cargo-home"
    seed_home.mkdir(parents=True)
    seed_repo = seed / "repo"
    seed_repo.mkdir()
    write_workspace(seed_repo)
    seed_env = make_env(seed_home, None)
    seed_env.pop("CARGO_NET_OFFLINE", None)
    subprocess.run([args.stock, "fetch"], cwd=seed_repo, env=seed_env, check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run([args.stock, "generate-lockfile"], cwd=seed_repo, env=seed_env, check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    seed_lock = (seed_repo / "Cargo.lock").read_text()
    seed_registry = seed_home / "registry"

    candidates = {
        "stock": args.stock,
        "fork": args.fork,
    }
    out = {"env": {k: os.environ.get(k) for k in ("PROCESSOR_ARCHITECTURE",)},
           "cycles": []}

    def one_cycle(cycle_idx: int, order):
        cycle = {"order": order, "runs": {}}
        for name in order:
            root = work / f"c{cycle_idx}-{name}"
            cargo_home = root / "cargo-home"
            shared = root / "shared-targets"
            root, trees = prepare_repo(root, f"repo-{name}", seed_registry, seed_lock, cargo_home)
            env = make_env(cargo_home, shared if name == "fork" else None)
            tool = candidates[name]
            times = []
            for wt in trees:
                times.append(round(run([tool, "build", "--quiet"], wt, env), 3))
            targets = [wt / "target" for wt in trees]
            project_bytes = du(*targets)
            shared_bytes = du(shared) if shared.exists() else 0
            total_bytes = du(*targets, shared) if shared.exists() else project_bytes
            cycle["runs"][name] = {
                "builds_s": times,
                "project_target_bytes": project_bytes,
                "shared_bytes": shared_bytes,
                "total_bytes": total_bytes,
            }
        cycle["order"] = order
        out["cycles"].append(cycle)
        print(json.dumps(cycle), flush=True)

    for c in range(args.cycles):
        order = ["stock", "fork"] if c % 2 == 0 else ["fork", "stock"]
        one_cycle(c, order)

    # Edit latency on a fresh pair, warm from the builds above: reuse c0 dirs.
    edits_out = {}
    for name in ["stock", "fork"]:
        root = work / f"c0-{name}"
        wt = root / f"repo-{name}" / "wt2"
        cargo_home = root / "cargo-home"
        shared = root / "shared-targets"
        env = make_env(cargo_home, shared if name == "fork" else None)
        tool = candidates[name]
        lib = wt / "bench_4/src/lib.rs"
        base = lib.read_text()
        times = []
        for i in range(5):
            lib.write_text(base + f"// edit {i}\n")
            times.append(round(run([tool, "build", "--quiet"], wt, env), 3))
        lib.write_text(base)
        undo = round(run([tool, "build", "--quiet"], wt, env), 3)
        edits_out[name] = {"edits_s": times, "undo_s": undo}
    out["edits"] = edits_out

    text = json.dumps(out, indent=2)
    (work / "results.json").write_text(text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
