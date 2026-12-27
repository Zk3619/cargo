#!/bin/sh
# Zk3619/cargo 一键发布：打 tag → 推 tag 触发 GitHub Actions 多平台构建 → 创建 Release
# （macOS / Linux）
#
#   sh scripts/release.sh                  # 用 Cargo.toml 的版本，如 0.103.0 → v0.103.0
#   sh scripts/release.sh 0.102.0-1        # 指定版本
#   sh scripts/release.sh --dry-run 0.102.0-1
#   sh scripts/release.sh --local          # 不推 tag：只把本地 dist/ 的包传成 Release
#
# 前提：gh 已登录（gh auth login）或 GITHUB_TOKEN 可用；仓库 remote 指向 Zk3619/cargo。
set -eu

here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"

repo="${CARGO_FORK_REPO:-https://github.com/Zk3619/cargo}"
repo_slug="${repo#https://github.com/}"
version=""
dry_run=
local_only=
usage() {
  cat <<'USAGE'
Usage: release.sh [OPTIONS] [VERSION]
  VERSION        版本号，如 0.102.0-1（默认取 Cargo.toml 的版本）
  --dry-run      只打印将执行的步骤
  --local        不推 tag：检查/创建 GitHub Release 并上传本地 dist/ 的包
  -h, --help     显示本帮助

不带 --local 时：推 v<VERSION> tag，由 .github/workflows/release.yml 在 GitHub 上
多平台构建并创建 Release。tag 必须匹配 Cargo.toml 的版本（如 0.103.0 或 0.103.0-N）。
USAGE
}
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1; shift ;;
    --local) local_only=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) usage >&2; exit 2 ;;
    *) version="$1"; shift ;;
  esac
done

cargo_version="$(awk '/^version = "/ && !done { gsub(/"/, "", $3); print $3; done=1 }' Cargo.toml)"
[ -n "$version" ] || version="$cargo_version"
version="${version#v}"
case "$version" in
  "$cargo_version"|"$cargo_version"-*) ;;
  *) echo "版本 $version 与 Cargo.toml 的 $cargo_version 不一致（只接受 $cargo_version 或 $cargo_version-N）。" >&2; exit 1 ;;
esac
tag="v$version"

run() {
  if [ -n "$dry_run" ]; then printf '[dry-run] %s\n' "$*"; else "$@"; fi
}

remote_ok() {
  git remote get-url "$1" >/dev/null 2>&1
}
remote_name=origin
if ! remote_ok "$remote_name"; then
  remote_name=upstream
fi

if [ -n "$local_only" ]; then
  command -v gh >/dev/null || { echo '需要 gh（GitHub CLI）。' >&2; exit 1; }
  ls "$here"/dist/*.tar.gz "$here"/dist/*.zip >/dev/null 2>&1 || { echo 'dist/ 里没有包，先跑 scripts/package.sh。' >&2; exit 1; }
  if gh release view "$tag" --repo "$repo_slug" >/dev/null 2>&1; then
    run gh release upload "$tag" "$here"/dist/* --repo "$repo_slug" --clobber
  else
    run gh release create "$tag" "$here"/dist/* --repo "$repo_slug" --title "cargo $version" --generate-notes
  fi
  exit 0
fi

# 完整发布：推 tag，Actions 会构建并发布。
run git tag -a "$tag" -m "cargo $version"
run git push "$remote_name" "$tag"
printf '\n已推 %s；GitHub Actions 的 Release 工作流会构建 5 个平台并创建 Release：\n  %s/actions\n' "$tag" "$repo"
printf '本地查看进度： gh run watch --repo %s\n' "$repo_slug"
