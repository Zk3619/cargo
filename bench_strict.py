"""Strict local benchmark matrix: stock cargo -> huacnlee/cargo -> this fork.

Controls:
  * stock cargo, its huacnlee/cargo upstream, and this fork each get their own
    fresh repository, worktrees and CARGO_HOME;
  * the registry cache is downloaded once and copied into each candidate;
  * CARGO_NET_OFFLINE=true and a committed Cargo.lock make runs network-free;
  * candidates run in alternating order per cycle;
  * disk is counted once per inode across project target dirs and every
    candidate's shared build directory, so hard links are never double counted
    and huacnlee's CARGO_HOME/targets storage is included;
  * each scenario starts from an identical warm/cold state for every candidate.

Examples:
  python -I bench_strict.py --stock <stock-cargo> --huacnlee <huacnlee-cargo> \
      --fork <fork-cargo> --workspace-sizes 34 520 --cycles 3 \
      --work-dir D:/bench-strict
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

# 8 local crates + the 26 transitive packages above = 34 packages.
SMALL_LOCAL = 8
LARGE_LOCAL = 520


def workspace_members(size: int) -> list[str]:
    count = SMALL_LOCAL if size <= 34 else LARGE_LOCAL
    return [f"bench_{i}" for i in range(1, count + 1)]


def write_workspace(root: Path, size: int) -> None:
    members = workspace_members(size)
    (root / "Cargo.toml").write_text(
        '[workspace]\nresolver = "2"\nmembers = [%s]\n'
        % ", ".join(f'"{m}"' for m in members)
    )
    for i, member in enumerate(members, start=1):
        d = root / member
        (d / "src").mkdir(parents=True, exist_ok=True)
        if i == 1:
            deps = ROOT_DEPS
        elif size > 34 and i > 12:
            # Keep the 520-crate graph layered instead of one 520-deep chain.
            prev = max(1, i - 12)
            deps = f'bench_{prev} = {{ path = "../bench_{prev}" }}\n'
        else:
            deps = f'bench_{i - 1} = {{ path = "../bench_{i - 1}" }}\n'
        lib = "#![allow(dead_code)]\npub fn value_%d() -> u64 {\n" % i
        if i > 1:
            prev = max(1, i - 12) if size > 34 and i > 12 else i - 1
            lib += "    let _ = bench_%d::value_%d();\n" % (prev, prev)
        lib += "    %d\n}\n" % i
        (d / "Cargo.toml").write_text(
            '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2021"\n\n'
            "[dependencies]\n%s" % (member, "".join(deps))
        )
        (d / "src/lib.rs").write_text(lib)
        if i == len(members):
            (d / "src/main.rs").write_text(
                'fn main() { println!("{}", bench_%d::value_%d()); }\n' % (i, i)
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


def run_parallel(commands):
    start = time.perf_counter()
    procs = [subprocess.Popen(cmd, cwd=cwd, env=env,
                              stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
             for cmd, cwd, env in commands]
    failures = []
    for proc in procs:
        _out, err = proc.communicate()
        if proc.returncode:
            failures.append((proc.returncode, err.decode(errors="replace")[-1000:]))
    if failures:
        raise RuntimeError(f"parallel command failed: {failures}")
    return time.perf_counter() - start


def make_env(cargo_home: Path, shared_home: Path | None) -> dict:
    env = dict(os.environ)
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


def candidate_disk_roots(cargo_home: Path, project_target: Path,
                         shared_home: Path | None):
    """All build storage owned by one candidate, deduplicated by inode."""
    roots = [project_target]
    if shared_home is not None:
        roots.append(shared_home)
    # huacnlee/cargo keeps shared builds under CARGO_HOME/targets.
    roots.append(cargo_home / "targets")
    return roots


def candidate_disk(cargo_home: Path, project_target: Path,
                   shared_home: Path | None) -> int:
    return du(*candidate_disk_roots(cargo_home, project_target, shared_home))


def prepare_repo(work: Path, name: str, size: int, seed_registry: Path,
                 seed_lock: str, cargo_home: Path):
    """Fresh repo + wt2/wt3, and a CARGO_HOME seeded with the registry cache."""
    root = work / name
    repo = root / "repo"
    repo.mkdir(parents=True)
    git(["init", "-q", "-b", "main"], repo)
    git(["config", "user.email", "bench@example.com"], repo)
    git(["config", "user.name", "bench"], repo)
    write_workspace(repo, size)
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


def reset_build_state(wt: Path, cargo_home: Path, shared: Path | None) -> None:
    """Return one candidate to a clean build state without touching sources."""
    cleanup(wt / "target")
    if shared is not None:
        cleanup(shared)
    cleanup(cargo_home / "targets")


def make_second_project(parent: Path, size: int, seed_lock: str) -> Path:
    """Create a second checkout in another directory with identical sources."""
    project = parent / "project2"
    project.mkdir(parents=True)
    write_workspace(project, size)
    (project / "Cargo.lock").write_text(seed_lock)
    return project


def cleanup(root: Path):
    for dirpath, _dirs, files in os.walk(root):
        for f in files:
            try:
                os.chmod(os.path.join(dirpath, f), 0o666)
            except OSError:
                pass
    shutil.rmtree(root, ignore_errors=True)


def candidate_order(names, cycle_idx):
    order = list(names)
    shift = cycle_idx % len(order)
    return order[shift:] + order[:shift]


def scenario_targets(size: int, mode: str):
    members = workspace_members(size)
    if size <= 34:
        picks = [4, 8, 4] if mode == "mixed" else ([4, 4, 4] if mode == "same" else [2, 4, 6])
    else:
        picks = [130, 260, 390] if mode == "mixed" else ([260, 260, 260] if mode == "same" else [130, 260, 390])
    return [members[min(i, len(members)) - 1] for i in picks]


def apply_edits(wt: Path, mode: str, size: int, round_no: int) -> None:
    for index, member in enumerate(scenario_targets(size, mode)):
        lib = wt / member / "src/lib.rs"
        lib.write_text(lib.read_text() + f"// agent {mode} {round_no} {index}\n")


def revert_edits(wt: Path, mode: str, size: int) -> None:
    for member in sorted(set(scenario_targets(size, mode))):
        lib = wt / member / "src/lib.rs"
        text = lib.read_text()
        marker = "\n// agent "
        if marker in text:
            lib.write_text(text.split(marker, 1)[0])


def command_set(tool: str, wt: Path, env: dict):
    return [
        ([tool, "check", "--quiet"], wt, env),
        ([tool, "test", "--no-run", "--quiet"], wt, env),
        ([tool, "build", "--quiet"], wt, env),
    ]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--stock", required=True)
    ap.add_argument("--huacnlee")
    ap.add_argument("--fork", required=True)
    ap.add_argument("--work-dir", default="D:/bench-strict")
    ap.add_argument("--cycles", type=int, default=1)
    ap.add_argument("--workspace-sizes", nargs="+", type=int, default=[34])
    ap.add_argument("--skip-large-edits", action="store_true")
    ap.add_argument("--cross-project", action="store_true")
    ap.add_argument("--seed-home")
    args = ap.parse_args()

    candidates = {"stock": args.stock}
    if args.huacnlee:
        candidates["huacnlee"] = args.huacnlee
    candidates["fork"] = args.fork
    names = list(candidates)
    work = Path(args.work_dir)
    if work.exists():
        for child in work.iterdir():
            if child.is_dir():
                cleanup(child)
            else:
                child.unlink(missing_ok=True)
    work.mkdir(parents=True, exist_ok=True)

    # Seed registry cache once with the stock cargo for the largest workspace.
    seed_size = max(args.workspace_sizes)
    if args.seed_home:
        seed_home = Path(args.seed_home)
        seed_registry = seed_home / "registry"
        seed_lock = (seed_home.parent / "repo" / "Cargo.lock").read_text()
    else:
        seed = work / "seed"
        seed_home = seed / "cargo-home"
        seed_home.mkdir(parents=True)
        seed_repo = seed / "repo"
        seed_repo.mkdir()
        write_workspace(seed_repo, seed_size)
        seed_env = make_env(seed_home, None)
        seed_env.pop("CARGO_NET_OFFLINE", None)
        subprocess.run([args.stock, "fetch"], cwd=seed_repo, env=seed_env, check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run([args.stock, "generate-lockfile"], cwd=seed_repo, env=seed_env, check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        seed_lock = (seed_repo / "Cargo.lock").read_text()
        seed_registry = seed_home / "registry"

    out = {
        "env": {
            "processor_count": os.cpu_count(),
            "workspace_sizes": args.workspace_sizes,
            "cycles": args.cycles,
            "candidates": names,
        },
        "workspaces": {},
    }

    for size in args.workspace_sizes:
        size_key = str(size)
        out["workspaces"][size_key] = {"cycles": [], "edits": {}, "parallel": {}}
        for cycle_idx in range(args.cycles):
            cycle = {"order": candidate_order(names, cycle_idx), "runs": {}}
            for name in cycle["order"]:
                root = work / f"s{size}-c{cycle_idx}-{name}"
                cargo_home = root / "cargo-home"
                shared = root / "shared-targets"
                root, trees = prepare_repo(root, f"repo-{name}", size,
                                           seed_registry, seed_lock, cargo_home)
                shared_for_candidate = shared if name in ("huacnlee", "fork") else None
                env = make_env(cargo_home, shared_for_candidate)
                tool = candidates[name]
                times = []
                disk_after = []
                for wt in trees:
                    times.append(round(run([tool, "build", "--quiet"], wt, env), 3))
                    disk_after.append(candidate_disk(cargo_home, wt / "target", shared_for_candidate))
                targets = [wt / "target" for wt in trees]
                project_bytes = du(*targets)
                total_bytes = candidate_disk(cargo_home, trees[0] / "target", shared_for_candidate)
                shared_bytes = max(0, total_bytes - project_bytes)
                cycle["runs"][name] = {
                    "builds_s": times,
                    "disk_after_each_build_bytes": disk_after,
                    "project_target_bytes": project_bytes,
                    "shared_bytes": shared_bytes,
                    "total_bytes": total_bytes,
                }
            out["workspaces"][size_key]["cycles"].append(cycle)
            print(json.dumps({"size": size, **cycle}), flush=True)

        # Warm edit scenarios: every candidate starts from the same warm state.
        for mode in ("different", "same", "mixed"):
            edits = {}
            for name in candidate_order(names, 0):
                root = work / f"s{size}-c0-{name}"
                wt = root / f"repo-{name}" / "wt2"
                cargo_home = root / "cargo-home"
                shared = root / "shared-targets"
                shared_for_candidate = shared if name in ("huacnlee", "fork") else None
                env = make_env(cargo_home, shared_for_candidate)
                tool = candidates[name]
                # Build once so this scenario always begins warm.
                run([tool, "build", "--quiet"], wt, env)
                times = []
                disk_after = []
                for round_no in range(3):
                    apply_edits(wt, mode, size, round_no)
                    times.append(round(run([tool, "build", "--quiet"], wt, env), 3))
                    disk_after.append(candidate_disk(cargo_home, wt / "target", shared_for_candidate))
                revert_edits(wt, mode, size)
                undo = round(run([tool, "build", "--quiet"], wt, env), 3)
                edits[name] = {
                    "rounds_s": times,
                    "undo_s": undo,
                    "disk_after_rounds_bytes": disk_after,
                    "disk_after_undo_bytes": candidate_disk(cargo_home, wt / "target", shared_for_candidate),
                }
            out["workspaces"][size_key]["edits"][mode] = edits
            print(json.dumps({"size": size, "edits": mode, "runs": edits}), flush=True)

        # Cold and warm parallel check/test/build, with a real source edit.
        parallel = {}
        for name in candidate_order(names, 0):
            root = work / f"s{size}-c0-{name}"
            wt = root / f"repo-{name}" / "wt2"
            cargo_home = root / "cargo-home"
            shared = root / "shared-targets"
            shared_for_candidate = shared if name in ("huacnlee", "fork") else None
            env = make_env(cargo_home, shared_for_candidate)
            tool = candidates[name]
            reset_build_state(wt, cargo_home, shared_for_candidate)
            apply_edits(wt, "mixed", size, 99)
            cmds = command_set(tool, wt, env)
            seq = round(sum(run(cmd, cwd, e) for cmd, cwd, e in cmds), 3)
            seq_disk = candidate_disk(cargo_home, wt / "target", shared_for_candidate)
            reset_build_state(wt, cargo_home, shared_for_candidate)
            apply_edits(wt, "mixed", size, 100)
            par = round(run_parallel(command_set(tool, wt, env)), 3)
            par_disk = candidate_disk(cargo_home, wt / "target", shared_for_candidate)
            revert_edits(wt, "mixed", size)
            parallel[name] = {
                "sequential_s": seq,
                "parallel_s": par,
                "sequential_disk_bytes": seq_disk,
                "parallel_disk_bytes": par_disk,
            }
        out["workspaces"][size_key]["parallel"] = parallel
        print(json.dumps({"size": size, "parallel": parallel}), flush=True)

        if args.cross_project:
            reuse = {}
            for name in candidate_order(names, 0):
                root = work / f"s{size}-c0-{name}"
                wt = root / f"repo-{name}" / "wt2"
                cargo_home = root / "cargo-home"
                shared = root / "shared-targets"
                shared_for_candidate = shared if name in ("huacnlee", "fork") else None
                env = make_env(cargo_home, shared_for_candidate)
                tool = candidates[name]
                second = make_second_project(root, size, seed_lock)
                reset_build_state(wt, cargo_home, shared_for_candidate)
                first_s = round(run([tool, "build", "--quiet"], wt, env), 3)
                first_disk = candidate_disk(cargo_home, wt / "target", shared_for_candidate)
                second_s = round(run([tool, "build", "--quiet"], second, env), 3)
                second_disk = candidate_disk(cargo_home, second / "target", shared_for_candidate)
                reuse[name] = {
                    "first_project_s": first_s,
                    "first_project_disk_bytes": first_disk,
                    "second_project_s": second_s,
                    "second_project_disk_bytes": second_disk,
                    "combined_disk_bytes": du(wt / "target", second / "target",
                                              *candidate_disk_roots(cargo_home, second / "target", shared_for_candidate)),
                }
            out["workspaces"][size_key]["cross_project"] = reuse
            print(json.dumps({"size": size, "cross_project": reuse}), flush=True)

    text = json.dumps(out, indent=2)
    (work / "results.json").write_text(text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
