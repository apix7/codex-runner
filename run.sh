#!/usr/bin/env bash
set -euo pipefail

DMG_PATH=""
WORK_DIR=""
CODEX_CLI_PATH=""
REGISTRY=""
REUSE=0
NO_LAUNCH=0

usage() {
  cat <<'USAGE'
Usage: scripts/run.sh [options]

Options:
  --dmg-path <path>       Path to Codex DMG (default: ./Codex.dmg or first *.dmg in repo root)
  --work-dir <path>       Working directory (default: ./work)
  --codex-cli-path <path> Path to codex CLI binary
  --registry <url>        npm registry mirror for npm/npx downloads
  --reuse                 Reuse existing work artifacts
  --no-launch             Skip launching the app
  -h, --help              Show this help
USAGE
}

die() {
  echo "Error: $*" >&2
  exit 1
}

header() {
  echo -e "\n=== $* ==="
}

have() {
  command -v "$1" >/dev/null 2>&1
}

resolve_path() {
  if have realpath; then
    realpath "$1"
  else
    readlink -f "$1"
  fi
}

copy_tree() {
  local src="$1"
  local dst="$2"
  mkdir -p "$dst"
  if have rsync; then
    rsync -a "$src"/ "$dst"/
  else
    cp -a "$src"/. "$dst"/
  fi
}

resolve_7z() {
  if have 7z; then
    command -v 7z
  else
    die "7z not found. Install p7zip (Arch: sudo pacman -S p7zip)"
  fi
}

patch_preload() {
  local app_dir="$1"
  local preload="$app_dir/.vite/build/preload.js"
  if [ ! -f "$preload" ]; then
    return 0
  fi

  node - "$preload" <<'NODE'
const fs = require('fs');
const file = process.argv[2];
const raw = fs.readFileSync(file, 'utf8');
const processExpose = 'const P={env:process.env,platform:process.platform,versions:process.versions,arch:process.arch,cwd:()=>process.env.PWD,argv:process.argv,pid:process.pid};n.contextBridge.exposeInMainWorld("process",P);';
if (!raw.includes(processExpose)) {
  const re = /n\.contextBridge\.exposeInMainWorld\("codexWindowType",[A-Za-z0-9_$]+\);n\.contextBridge\.exposeInMainWorld\("electronBridge",[A-Za-z0-9_$]+\);/;
  const match = raw.match(re);
  if (!match) {
    console.error('preload patch point not found.');
    process.exit(1);
  }
  const next = raw.replace(re, processExpose + match[0]);
  fs.writeFileSync(file, next);
}
NODE
}

resolve_codex_cli() {
  local explicit="$1"
  if [ -n "$explicit" ]; then
    [ -f "$explicit" ] || die "Codex CLI not found: $explicit"
    resolve_path "$explicit"
    return 0
  fi

  if [ -n "${CODEX_CLI_PATH:-}" ] && [ -f "$CODEX_CLI_PATH" ]; then
    resolve_path "$CODEX_CLI_PATH"
    return 0
  fi

  local candidates=()
  if have codex; then
    candidates+=("$(command -v codex)")
  fi

  if have npm; then
    local npm_root
    npm_root="$(npm root -g 2>/dev/null || true)"
    if [ -n "$npm_root" ]; then
      local target
      target="$(detect_target)"
      candidates+=("$npm_root/@openai/codex/vendor/$target/codex")
      candidates+=("$npm_root/@openai/codex/vendor/linux-x64/codex")
      candidates+=("$npm_root/@openai/codex/vendor/linux-arm64/codex")
    fi
  fi

  local c
  for c in "${candidates[@]}"; do
    if [ -n "$c" ] && [ -e "$c" ]; then
      resolve_path "$c"
      return 0
    fi
  done

  return 1
}

detect_target() {
  local arch
  arch="$(uname -m)"
  case "$arch" in
    x86_64) echo "linux-x64" ;;
    aarch64|arm64) echo "linux-arm64" ;;
    *) die "Unsupported architecture: $arch" ;;
  esac
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dmg-path)
      [ "$#" -ge 2 ] || die "--dmg-path requires a value"
      DMG_PATH="$2"
      shift 2
      ;;
    --work-dir)
      [ "$#" -ge 2 ] || die "--work-dir requires a value"
      WORK_DIR="$2"
      shift 2
      ;;
    --codex-cli-path)
      [ "$#" -ge 2 ] || die "--codex-cli-path requires a value"
      CODEX_CLI_PATH="$2"
      shift 2
      ;;
    --registry)
      [ "$#" -ge 2 ] || die "--registry requires a value"
      REGISTRY="$2"
      shift 2
      ;;
    --reuse)
      REUSE=1
      shift
      ;;
    --no-launch)
      NO_LAUNCH=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown argument: $1"
      ;;
  esac

done

for k in npm_config_runtime npm_config_target npm_config_disturl npm_config_arch npm_config_build_from_source; do
  unset "$k" 2>/dev/null || true

done

have node || die "node not found"
have npm || die "npm not found"
have npx || die "npx not found"
SEVEN_ZIP="$(resolve_7z)"
if [ -n "$REGISTRY" ]; then
  export NPM_CONFIG_REGISTRY="$REGISTRY"
  export npm_config_registry="$REGISTRY"
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
base_dir="$(cd "$script_dir/.." && pwd)"

if [ -z "$WORK_DIR" ]; then
  WORK_DIR="$base_dir/work"
fi
mkdir -p "$WORK_DIR"
WORK_DIR="$(resolve_path "$WORK_DIR")"

if [ -z "$DMG_PATH" ]; then
  if [ -f "$base_dir/Codex.dmg" ]; then
    DMG_PATH="$base_dir/Codex.dmg"
  else
    shopt -s nullglob
    dmgs=("$base_dir"/*.dmg)
    shopt -u nullglob
    if [ "${#dmgs[@]}" -gt 0 ]; then
      DMG_PATH="${dmgs[0]}"
    else
      die "No DMG found. Place Codex.dmg in repo root or pass --dmg-path."
    fi
  fi
fi

[ -f "$DMG_PATH" ] || die "DMG not found: $DMG_PATH"
DMG_PATH="$(resolve_path "$DMG_PATH")"

extracted_dir="$WORK_DIR/extracted"
electron_dir="$WORK_DIR/electron"
app_dir="$WORK_DIR/app"
native_dir="$WORK_DIR/native-builds"
user_data_dir="$WORK_DIR/userdata"
cache_dir="$WORK_DIR/cache"

if [ "$REUSE" -eq 1 ] && [ ! -d "$app_dir" ]; then
  die "--reuse requested but $app_dir does not exist. Run without --reuse first."
fi

if [ "$REUSE" -eq 0 ]; then
  header "Extracting DMG"
  mkdir -p "$extracted_dir"
  if ! "$SEVEN_ZIP" x -y "$DMG_PATH" -o"$extracted_dir" >/dev/null; then
    if have dmg2img; then
      header "Converting DMG to IMG"
      img_path="$WORK_DIR/codex.img"
      dmg2img "$DMG_PATH" "$img_path"
      header "Extracting IMG"
      "$SEVEN_ZIP" x -y "$img_path" -o"$extracted_dir" >/dev/null || die "Unable to extract DMG/IMG"
    else
      die "7z failed to extract DMG and dmg2img not found. Install dmg2img or use a different DMG."
    fi
  fi

  header "Extracting app.asar"
  mkdir -p "$electron_dir"
  if [ -f "$extracted_dir/4.hfs" ]; then
    "$SEVEN_ZIP" x -y "$extracted_dir/4.hfs" \
      "Codex Installer/Codex.app/Contents/Resources/app.asar" \
      "Codex Installer/Codex.app/Contents/Resources/app.asar.unpacked" \
      -o"$electron_dir" >/dev/null
  else
    direct_app="$extracted_dir/Codex Installer/Codex.app/Contents/Resources/app.asar"
    if [ ! -f "$direct_app" ]; then
      die "app.asar not found. DMG extraction may have failed."
    fi
    dest_base="$electron_dir/Codex Installer/Codex.app/Contents/Resources"
    mkdir -p "$dest_base"
    cp -f "$direct_app" "$dest_base/app.asar"
    direct_unpacked="$extracted_dir/Codex Installer/Codex.app/Contents/Resources/app.asar.unpacked"
    if [ -d "$direct_unpacked" ]; then
      copy_tree "$direct_unpacked" "$dest_base/app.asar.unpacked"
    fi
  fi

  header "Unpacking app.asar"
  mkdir -p "$app_dir"
  asar="$electron_dir/Codex Installer/Codex.app/Contents/Resources/app.asar"
  [ -f "$asar" ] || die "app.asar not found."
  npx --yes @electron/asar extract "$asar" "$app_dir"

  header "Syncing app.asar.unpacked"
  unpacked="$electron_dir/Codex Installer/Codex.app/Contents/Resources/app.asar.unpacked"
  if [ -d "$unpacked" ]; then
    copy_tree "$unpacked" "$app_dir"
  fi
fi

header "Patching preload"
patch_preload "$app_dir"

header "Reading app metadata"
pkg_path="$app_dir/package.json"
[ -f "$pkg_path" ] || die "package.json not found."
mapfile -t pkg_vals < <(node - "$pkg_path" <<'NODE'
const fs = require('fs');
const file = process.argv[2];
const pkg = JSON.parse(fs.readFileSync(file, 'utf8'));
const electron = pkg?.devDependencies?.electron || '';
const better = pkg?.dependencies?.['better-sqlite3'] || '';
const pty = pkg?.dependencies?.['node-pty'] || '';
const buildNumber = pkg?.codexBuildNumber || '510';
const buildFlavor = pkg?.codexBuildFlavor || 'prod';
console.log(electron);
console.log(better);
console.log(pty);
console.log(buildNumber);
console.log(buildFlavor);
NODE
)

electron_version="${pkg_vals[0]}"
better_version="${pkg_vals[1]}"
pty_version="${pkg_vals[2]}"
build_number="${pkg_vals[3]}"
build_flavor="${pkg_vals[4]}"

[ -n "$electron_version" ] || die "Electron version not found in package.json"
[ -n "$better_version" ] || die "better-sqlite3 version not found in package.json"
[ -n "$pty_version" ] || die "node-pty version not found in package.json"

header "Preparing native modules"
arch_target="$(detect_target)"
bs_dst="$app_dir/node_modules/better-sqlite3/build/Release/better_sqlite3.node"
pty_dst_pre="$app_dir/node_modules/node-pty/prebuilds/$arch_target"

skip_native=0
if [ "$NO_LAUNCH" -eq 1 ] && [ "$REUSE" -eq 1 ] && [ -f "$bs_dst" ] && [ -f "$pty_dst_pre/pty.node" ]; then
  skip_native=1
fi

if [ "$skip_native" -eq 1 ]; then
  echo "Native modules already present in app. Skipping rebuild."
else
  mkdir -p "$native_dir"
  pushd "$native_dir" >/dev/null

  if [ ! -f "$native_dir/package.json" ]; then
    npm init -y >/dev/null
  fi

  bs_src_probe="$native_dir/node_modules/better-sqlite3/build/Release/better_sqlite3.node"
  pty_src_probe="$native_dir/node_modules/node-pty/prebuilds/$arch_target/pty.node"
  electron_bin="$native_dir/node_modules/electron/dist/electron"
  have_native=0
  if [ -f "$bs_src_probe" ] && [ -f "$pty_src_probe" ] && [ -f "$electron_bin" ]; then
    have_native=1
  fi

  if [ "$have_native" -eq 0 ]; then
    deps=(
      "better-sqlite3@$better_version"
      "node-pty@$pty_version"
      "@electron/rebuild"
      "prebuild-install"
      "electron@$electron_version"
    )
    echo "Installing native dependencies (first run can take several minutes)..."
    NPM_CONFIG_FUND=false \
      NPM_CONFIG_AUDIT=false \
      NPM_CONFIG_UPDATE_NOTIFIER=false \
      NPM_CONFIG_PROGRESS=true \
      npm install --no-save --loglevel=info --foreground-scripts "${deps[@]}"
  else
    echo "Native modules already present. Skipping rebuild."
  fi

  electron_bin="$native_dir/node_modules/electron/dist/electron"
  [ -f "$electron_bin" ] || die "electron binary not found in $native_dir"

  rebuild_ok=1
  if [ "$have_native" -eq 0 ]; then
    if ! node "$native_dir/node_modules/@electron/rebuild/lib/cli.js" -v "$electron_version" -w "better-sqlite3,node-pty" >/dev/null; then
      rebuild_ok=0
      echo "electron-rebuild failed."
    fi
  fi

  if [ "$rebuild_ok" -eq 0 ] && [ "$have_native" -eq 0 ]; then
    echo "Trying prebuilt Electron binaries for better-sqlite3..."
    if [ -d "$native_dir/node_modules/better-sqlite3" ]; then
      pushd "$native_dir/node_modules/better-sqlite3" >/dev/null
      node "$native_dir/node_modules/prebuild-install/bin.js" -r electron -t "$electron_version" --tag-prefix=electron-v >/dev/null
      popd >/dev/null
    fi
  fi

  if ! ELECTRON_RUN_AS_NODE=1 "$electron_bin" -e "try{require('./node_modules/better-sqlite3');process.exit(0)}catch(e){console.error(e);process.exit(1)}" >/dev/null; then
    die "better-sqlite3 failed to load. Ensure build tools are installed (Arch: sudo pacman -S base-devel python)."
  fi

  popd >/dev/null

  bs_src="$native_dir/node_modules/better-sqlite3/build/Release/better_sqlite3.node"
  [ -f "$bs_src" ] || die "better_sqlite3.node not found after build"
  mkdir -p "$(dirname "$bs_dst")"
  cp -f "$bs_src" "$bs_dst"

  pty_src_dir="$native_dir/node_modules/node-pty/prebuilds/$arch_target"
  pty_dst_rel="$app_dir/node_modules/node-pty/build/Release"
  mkdir -p "$pty_dst_pre" "$pty_dst_rel"

  for f in pty.node conpty.node conpty_console_list.node; do
    src="$pty_src_dir/$f"
    if [ -f "$src" ]; then
      cp -f "$src" "$pty_dst_pre/$f"
      cp -f "$src" "$pty_dst_rel/$f"
    fi
  done
fi

if [ "$NO_LAUNCH" -eq 0 ]; then
  header "Resolving Codex CLI"
  if ! cli_path="$(resolve_codex_cli "$CODEX_CLI_PATH" 2>/dev/null)"; then
    die "codex CLI not found. Install with: npm i -g @openai/codex"
  fi

  header "Launching Codex"
  renderer_url="$(node -e "const { pathToFileURL } = require('url'); console.log(pathToFileURL(process.argv[1]).href);" "$app_dir/webview/index.html")"

  export ELECTRON_RENDERER_URL="$renderer_url"
  export ELECTRON_FORCE_IS_PACKAGED=1
  export CODEX_BUILD_NUMBER="$build_number"
  export CODEX_BUILD_FLAVOR="$build_flavor"
  export BUILD_FLAVOR="$build_flavor"
  export NODE_ENV=production
  export CODEX_CLI_PATH="$cli_path"
  export PWD="$app_dir"

  mkdir -p "$user_data_dir" "$cache_dir"

  electron_bin="$native_dir/node_modules/electron/dist/electron"
  [ -f "$electron_bin" ] || die "electron binary not found. Run without --reuse first."

  "$electron_bin" "$app_dir" --enable-logging --user-data-dir "$user_data_dir" --disk-cache-dir "$cache_dir"
fi
