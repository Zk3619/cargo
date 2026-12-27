#!/bin/sh
# Zk3619/cargo 一键打包（macOS / Linux）
#
#   sh scripts/package.sh                # 构建当前平台的 release 二进制并打包
#   sh scripts/package.sh --version 0.102.0-1
#   sh scripts/package.sh --target x86_64-unknown-linux-gnu
#   sh scripts/package.sh --out dist
#
# 产物：dist/cargo-<版本>-<目标>.tar.gz（Windows 为 .zip）与 dist/SHA256SUMS，
# 与 .github/workflows/release.yml 的命名一致，install.sh/install.ps1 直接可用。
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"

version="${CARGO_FORK_VERSION:-}"
target="${CARGO_FORK_TARGET:-}"
out="${CARGO_FORK_DIST:-dist}"
usage() {
  cat <<'USAGE'
Usage: package.sh [OPTIONS]
  --version VERSION   覆盖包名里的版本（默认取 Cargo.toml 的版本）
  --target TRIPLE     交叉编译目标（默认本机 toolchain 的 host）
  --out DIR           输出目录（默认 dist）
  -h, --help          显示本帮助
USAGE
}
while [ "$#" -gt 0 ]; do
  case "$1" in
    --version|--target|--out)
      [ "$#" -ge 2 ] || { usage >&2; exit 2; }
      case "$1" in --version) version="$2" ;; --target) target="$2" ;; --out) out="$2" ;; esac
      shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

cargo_bin="${CARGO:-cargo}"
[ -n "$version" ] || version="$(awk '/^version = "/ && !done { gsub(/"/, "", $3); print $3; done=1 }' Cargo.toml)"
[ -n "$target" ] || target="$(rustc -vV | awk '/^host:/ {print $2}')"
version="${version#v}"

exe=""
case "$target" in *windows*) exe=".exe" ;; esac

mkdir -p "$out"
stage="$(mktemp -d "${TMPDIR:-/tmp}/cargo-package.XXXXXXXX")"
trap 'rm -rf "$stage"' 0

echo "构建 cargo $version（$target）…"
"$cargo_bin" build --locked --release --bin cargo --target "$target"
target_dir="${CARGO_TARGET_DIR:-$here/target}"
built="$target_dir/$target/release/cargo$exe"
cp "$built" "$stage/cargo$exe"
chmod +x "$stage/cargo$exe"

name="cargo-$version-$target"
case "$target" in
  *windows*)
    (cd "$stage" && zip -q "$here/$out/$name.zip" "cargo$exe")
    asset="$name.zip" ;;
  *)
    tar -czf "$out/$name.tar.gz" -C "$stage" "cargo$exe"
    asset="$name.tar.gz" ;;
esac
(cd "$out" && sha256sum "$asset" > "$asset.sha256")
printf '已生成 %s/%s（%s）\n' "$out" "$asset" "$(du -h "$out/$asset" | cut -f1)"
