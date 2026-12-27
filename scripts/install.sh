#!/bin/sh
# Zk3619/cargo 安装脚本（macOS / Linux）
#
#   sh scripts/install.sh              # 从 GitHub Release 装最新版
#   sh scripts/install.sh --uninstall  # 还原 rustup 代理
#   sh scripts/install.sh --local PATH # 装本地已编译的 cargo（不下载）
#   sh scripts/install.sh --version 0.102.0-1
#   sh scripts/install.sh --dir ~/.cargo/bin --no-guard
#
# 默认装到 $CARGO_HOME/bin/cargo（没有 CARGO_HOME 就是 ~/.cargo/bin/cargo），
# 原来的 cargo（通常是 rustup 代理）备份为 cargo.rustup。
set -eu

version="${CARGO_FORK_VERSION:-latest}"
destination="${CARGO_FORK_INSTALL_DIR:-${CARGO_HOME:-$HOME/.cargo}/bin}"
repo="${CARGO_FORK_REPO:-https://github.com/Zk3619/cargo}"
uninstall=
guard=1
rustup_bits=1
local_bin=
usage() {
  cat <<'EOF'
Usage: install.sh [OPTIONS]
  --version VERSION   安装指定版本（如 0.102.0-1），默认 latest
  --local PATH        不下载，直接安装本地已编译的 cargo 二进制
  --dir DIRECTORY     安装目录，默认 $CARGO_HOME/bin（缺省 ~/.cargo/bin）
  --no-guard          不装守护（launchd / systemd）
  --no-rustup         不碰 rustup 的全局设置（auto-self-update、Cranelift 组件）
  --uninstall         卸载，还原 rustup 代理
  -h, --help          显示本帮助
EOF
}
while [ "$#" -gt 0 ]; do
  case "$1" in
    --version|--dir|--local)
      [ "$#" -ge 2 ] || { usage >&2; exit 2; }
      case "$1" in
        --version) version="$2" ;;
        --dir) destination="$2" ;;
        --local) local_bin="$2" ;;
      esac
      shift 2 ;;
    --uninstall) uninstall=1; shift ;;
    --no-guard) guard=; shift ;;
    --no-rustup) rustup_bits=; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

die() { printf 'cargo installer: %s\n' "$*" >&2; exit 1; }
target="$destination/cargo"
backup="$destination/cargo.rustup"
keep="$destination/.cargo-fork"
label=io.github.zk3619.cargo-guard
plist="$HOME/Library/LaunchAgents/$label.plist"
units="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
is_fork() { grep -aq 'Zk3619/cargo' "$1"; }

backup_target() {
  if [ -L "$target" ]; then ln -sfn "$(readlink "$target")" "$backup"
  else rm -f "$backup"; cp -p "$target" "$backup"; fi
}
remove_guard() {
  if [ -f "$plist" ]; then
    launchctl bootout "gui/$(id -u)/$label" >/dev/null 2>&1 || launchctl unload "$plist" >/dev/null 2>&1 || true
    rm -f "$plist"
  fi
  if [ -f "$units/cargo-fork-guard.path" ]; then
    systemctl --user disable --now cargo-fork-guard.path >/dev/null 2>&1 || true
    rm -f "$units/cargo-fork-guard.path" "$units/cargo-fork-guard.service"
    systemctl --user daemon-reload >/dev/null 2>&1 || true
  fi
}

# ---------------------------------------------------------------- uninstall
if [ -n "$uninstall" ]; then
  [ -e "$backup" ] || [ -L "$backup" ] || die "没有可还原的文件：$backup 不存在。"
  if is_fork "$backup"; then die "$backup 是 Zk3619/cargo，不是原版；请从 https://rustup.rs 重装 rustup。"; fi
  remove_guard
  # 把安装时改的 rustup 全局设置也恢复，回到官方配置：
  # Cranelift 组件只删本脚本加的那种（原本已装的不动），auto-self-update 恢复原值。
  if [ -f "$keep/cranelift-added" ] && command -v rustup >/dev/null; then
    rustup component remove rustc-codegen-cranelift-preview --toolchain nightly >/dev/null 2>&1 || true
  fi
  if [ -f "$keep/auto-self-update" ] && command -v rustup >/dev/null; then
    rustup set auto-self-update "$(cat "$keep/auto-self-update")" >/dev/null 2>&1 || true
  fi
  rm -rf "$keep"
  rm -f "$(dirname "$destination")/.fork-update.log"
  mv -f "$backup" "$target"
  printf '已还原 %s\n' "$target"
  exit 0
fi

# ---------------------------------------------------------------- install
if [ -n "$local_bin" ]; then
  [ -f "$local_bin" ] || die "本地 cargo 不存在：$local_bin"
  work="$(mktemp -d "${TMPDIR:-/tmp}/cargo-install.XXXXXXXX")"
  trap 'rm -rf "$work"' 0
  cp "$local_bin" "$work/cargo"
  chmod +x "$work/cargo"
else
  for tool in curl tar awk; do command -v "$tool" >/dev/null || die "缺少命令：$tool"; done
  case "$(uname -s)" in
    Darwin) platform=macOS; suffix=apple-darwin ;;
    Linux) platform=Linux; suffix=unknown-linux-gnu ;;
    *) die 'Windows 请用 scripts/install.ps1。本脚本支持 macOS 和 Linux。' ;;
  esac
  case "$(uname -m)" in
    x86_64|amd64) arch=x86_64 ;;
    arm64|aarch64) arch=aarch64 ;;
    *) die '不支持的 CPU 架构（需要 x86_64 或 arm64）。' ;;
  esac
  download() { curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location "$@"; }
  if [ "$version" = latest ]; then
    release_url="$(download --output /dev/null --write-out '%{url_effective}' "$repo/releases/latest")"
    version="${release_url##*/}"
  fi
  version="${version#v}"
  awk -v version="$version" 'BEGIN {exit !(version ~ /^[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.-]+)?$/)}' || die '版本号必须像 0.102.0-1 或 v0.102.0-1。'
  asset="cargo-$version-$arch-$suffix.tar.gz"
  base="$repo/releases/download/v$version"
  work="$(mktemp -d "${TMPDIR:-/tmp}/cargo-install.XXXXXXXX")"
  trap 'rm -rf "$work"' 0
  printf '正在下载 cargo %s（%s %s）…\n' "$version" "$platform" "$arch"
  download "$base/$asset" --output "$work/$asset"
  download "$base/SHA256SUMS" --output "$work/SHA256SUMS"
  expected="$(awk -v name="$asset" '$2 == name || $2 == "*" name { print $1 }' "$work/SHA256SUMS")"
  [ "${#expected}" -eq 64 ] || die "缺少或无效的校验和：$asset"
  case "$expected" in *[!a-fA-F0-9]*) die "缺少或无效的校验和：$asset" ;; esac
  if command -v sha256sum >/dev/null; then
    actual="$(sha256sum "$work/$asset")"
  elif command -v shasum >/dev/null; then
    actual="$(shasum -a 256 "$work/$asset")"
  else die '缺少命令：sha256sum 或 shasum'; fi
  [ "${actual%% *}" = "$expected" ] || die '校验和不匹配，未安装。'
  mkdir "$work/unpacked"
  tar -tzf "$work/$asset" > "$work/entries"
  if awk '/^\// || /(^|\/)\.\.(\/|$)/ {bad=1} END {exit !bad}' "$work/entries"; then
    die '发布包包含不安全的路径。'
  fi
  tar -xzf "$work/$asset" -C "$work/unpacked"
  [ -f "$work/unpacked/cargo" ] || die '发布包里没有 cargo。'
  cp "$work/unpacked/cargo" "$work/cargo"
  chmod +x "$work/cargo"
fi

"$work/cargo" --version >/dev/null 2>&1 || die '这个 cargo 无法在本机运行。'

mkdir -p "$destination"
# 保留原来的 cargo（通常是 rustup 代理），但备份永远不能是 fork 自己。
if [ -e "$backup" ] && is_fork "$backup"; then rm -f "$backup"; fi
if { [ -e "$target" ] || [ -L "$target" ]; } && ! is_fork "$target"; then backup_target; fi
staged="$(mktemp "$destination/.cargo.XXXXXXXX")"
trap 'rm -rf "$work"; rm -f "${staged:-}"' 0
install -m755 "$work/cargo" "$staged"
mv -f "$staged" "$target"
printf '已安装 %s\n' "$target"
[ -e "$backup" ] && printf '原 cargo 已备份为 %s（用 --uninstall 还原）。\n' "$backup"

# ---------------------------------------------------------------- guard
mkdir -p "$keep"
install -m755 "$target" "$keep/cargo"
remove_guard
if [ -n "$guard" ]; then
  cat > "$keep/guard.sh" <<GUARD
#!/bin/sh
bin='$destination'
GUARD
  cat >> "$keep/guard.sh" <<'GUARD'
target="$bin/cargo"; keep="$bin/.cargo-fork/cargo"
is_fork() { grep -aq 'Zk3619/cargo' "$1" 2>/dev/null; }
[ -f "$keep" ] && is_fork "$keep" || exit 0
if is_fork "$target"; then
  cmp -s "$target" "$keep" || { cp "$target" "$keep.tmp" && chmod 755 "$keep.tmp" && mv -f "$keep.tmp" "$keep"; }
  exit 0
fi
if [ -L "$target" ]; then ln -sfn "$(readlink "$target")" "$bin/cargo.rustup"
elif [ -e "$target" ]; then rm -f "$bin/cargo.rustup"; cp -p "$target" "$bin/cargo.rustup"; fi
staged="$(mktemp "$bin/.cargo.XXXXXXXX")" || exit 1
cp "$keep" "$staged" && chmod 755 "$staged" && mv -f "$staged" "$target" || { rm -f "$staged"; exit 1; }
printf '%s put Zk3619/cargo back after %s was replaced\n' "$(date +%s)" "$target" >> "$bin/.cargo-fork/guard.log"
GUARD
  chmod 755 "$keep/guard.sh"
  case "$platform" in
    macOS)
      mkdir -p "$(dirname "$plist")"
      cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>/bin/sh</string><string>$keep/guard.sh</string></array>
  <key>WatchPaths</key><array><string>$destination</string></array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
PLIST
      if launchctl bootstrap "gui/$(id -u)" "$plist" >/dev/null 2>&1 || launchctl load -w "$plist" >/dev/null 2>&1; then
        printf '守护已安装：%s 会在 rustup 把代理换回来时自动还原。\n' "$plist"
      else
        rm -f "$plist"; guard=
      fi ;;
    Linux)
      if command -v systemctl >/dev/null && systemctl --user show-environment >/dev/null 2>&1; then
        mkdir -p "$units"
        printf '%s\n' '[Unit]' 'Description=Put Zk3619/cargo back if something replaces it' '' \
          '[Path]' "PathChanged=$destination" '' '[Install]' 'WantedBy=default.target' > "$units/cargo-fork-guard.path"
        printf '%s\n' '[Unit]' 'Description=Put Zk3619/cargo back if something replaces it' '' \
          '[Service]' 'Type=oneshot' "ExecStart=/bin/sh $keep/guard.sh" > "$units/cargo-fork-guard.service"
        if systemctl --user daemon-reload && systemctl --user enable --now cargo-fork-guard.path >/dev/null 2>&1; then
          printf '守护已安装：systemd user unit cargo-fork-guard.path 会在 rustup 把代理换回来时自动还原。\n'
        else
          rm -f "$units/cargo-fork-guard.path" "$units/cargo-fork-guard.service"; guard=
        fi
      else guard=; fi ;;
  esac
  [ -n "$guard" ] || printf '%s\n' '注意：没能安装守护；`rustup self update` 后请重跑本脚本。'
fi

# ---------------------------------------------------------------- rustup bits
if [ -n "$rustup_bits" ] && command -v rustup >/dev/null; then
  if [ ! -f "$keep/auto-self-update" ]; then
    previous="$(sed -n 's/^auto_self_update *= *"\(.*\)"/\1/p' "${RUSTUP_HOME:-$HOME/.rustup}/settings.toml" 2>/dev/null || true)"
    printf '%s\n' "${previous:-enable}" > "$keep/auto-self-update"
  fi
  if rustup set auto-self-update disable >/dev/null 2>&1; then
    printf '%s\n' '已关闭 `rustup update` 里的自动 self-update（它会换回官方 cargo）；`rustup self update` 仍可手动执行。'
  fi
  # 只记录「本脚本加的」组件，卸载时只删它，不碰你原本已装的。
  if rustup toolchain list 2>/dev/null | grep -q '^nightly' &&
    ! rustup component list --toolchain nightly 2>/dev/null | grep -q '^rustc-codegen-cranelift-preview.*(installed)'
  then
    printf '%s\n' '正在给 nightly 加装 Cranelift 后端…'
    if rustup component add rustc-codegen-cranelift-preview --toolchain nightly >/dev/null 2>&1; then
      : > "$keep/cranelift-added"
    else
      printf '%s\n' '这个 nightly 没有 Cranelift 组件；nightly 构建仍用 LLVM。'
    fi
  fi
  [ -n "$guard" ] || printf '%s\n' '注意：`rustup self update` 会重装它的代理；之后重跑本脚本。'
else
  printf '%s\n' '提示：没找到 rustup；cargo 会使用 PATH 上的 rustc。'
fi
case ":$PATH:" in *":$destination:"*) ;; *) printf '把 %s 加进 PATH。\n' "$destination" ;; esac
