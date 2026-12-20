#!/usr/bin/env bash
# Setup the video toolchain for this repo (Linux, no root, no apt).
#
#   source scripts/setup-env.sh   # prepare + export env into the current shell
#   bash   scripts/setup-env.sh   # prepare only (env vars are printed as a summary)
#
# What it does, and why (see docs/HYPERFRAMES.md for the long version):
#   * Node   — HyperFrames needs >= 22.19.
#   * npm deps — `hyperframes` CLI (dev), ffmpeg/ffprobe static builds.
#   * ffmpeg/ffprobe — taken from npm packages (@ffmpeg-installer / @ffprobe-installer),
#     because this sandbox cannot reach deb.debian.org. Wired via HYPERFRAMES_FFMPEG_PATH
#     / HYPERFRAMES_FFPROBE_PATH and prepended to PATH.
#   * Chrome — chrome-headless-shell is normally downloaded from storage.googleapis.com,
#     which is blocked here. We use the Chromium binary bundled in the @sparticuz/chromium
#     npm tarball + its bundled shared libraries (libnss3, libnspr4, ...) via LD_LIBRARY_PATH.
#   * Fonts — Inter + JetBrains Mono (latin/cyrillic woff2 subsets from @fontsource) copied
#     into assets/fonts, so compositions never depend on system fonts.
#   * TMPDIR — moved off /tmp onto the repo disk (renders need tens of GB of scratch space
#     on big timelines, and /tmp is often a small tmpfs).
# Idempotent: safe to run in every new shell/session.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

log() { printf '\033[2m[setup]\033[0m %s\n' "$*"; }
die() { printf '\033[31m[setup] %s\033[0m\n' "$*" >&2; return 1 2>/dev/null || exit 1; }

# ---------------------------------------------------------------- node ----
NODE_MAJOR_MIN="22.19.0"
have_node="$(node -v 2>/dev/null || true)"
[ -n "$have_node" ] || die "node not found; install Node >= $NODE_MAJOR_MIN"
node -e '
const need=[22,19,0], cur=process.versions.node.split(".").map(Number);
const ok = cur[0]>need[0] || (cur[0]===need[0] && (cur[1]>need[1] || (cur[1]===need[1] && cur[2]>=need[2])));
process.exit(ok?0:1)' || die "node $have_node is too old for HyperFrames (needs >= $NODE_MAJOR_MIN)"

# ----------------------------------------------------------------- deps ----
if [ ! -x node_modules/hyperframes/bin/hyperframes.mjs ]; then
  log "installing npm dependencies (hyperframes + ffmpeg/ffprobe + chromium + fonts)"
  npm install --no-audit --no-fund
else
  log "npm dependencies present"
fi

# --------------------------------------------------------------- ffmpeg ----
# Two builds are available here: a 2018-era static build from npm (always present)
# and ffmpeg 9 from the imageio-ffmpeg wheel (used when PyPI is reachable, because
# HyperFrames' loudness/dynamics measurements expect a modern ffmpeg).
FFMPEG_BIN="$ROOT/node_modules/@ffmpeg-installer/linux-x64/ffmpeg"
FFPROBE_BIN="$ROOT/node_modules/@ffprobe-installer/linux-x64/ffprobe"
FFMPEG_MODERN="$ROOT/.cache/ffmpeg/ffmpeg"
if [ ! -x "$FFMPEG_MODERN" ]; then
  log "fetching ffmpeg 9 (imageio-ffmpeg wheel) into .cache/ffmpeg"
  mkdir -p "$ROOT/.cache/ffmpeg" "$ROOT/.cache/pipdl"
  python3 -m pip download imageio-ffmpeg==0.8.2 --only-binary=:all: \
      --platform manylinux_2_28_x86_64 --python-version 3.11 --implementation py \
      -d "$ROOT/.cache/pipdl" >/dev/null 2>&1 &&
  python3 - "$ROOT" <<'PY' >/dev/null 2>&1 || log "could not fetch modern ffmpeg; falling back to the npm build"
import sys, zipfile, pathlib
root = pathlib.Path(sys.argv[1])
whl = next((root / ".cache/pipdl").glob("imageio_ffmpeg-*.whl"))
with zipfile.ZipFile(whl) as z:
    name = next(n for n in z.namelist() if n.startswith("imageio_ffmpeg/binaries/ffmpeg-linux"))
    out = root / ".cache/ffmpeg/ffmpeg"
    out.write_bytes(z.read(name))
    out.chmod(0o755)
PY
fi
[ -x "$FFMPEG_MODERN" ] && FFMPEG_BIN="$FFMPEG_MODERN"
chmod +x "$FFMPEG_BIN" "$FFPROBE_BIN" 2>/dev/null || true
[ -x "$FFMPEG_BIN" ] || die "ffmpeg binary missing at $FFMPEG_BIN (npm install failed?)"
[ -x "$FFPROBE_BIN" ] || die "ffprobe binary missing at $FFPROBE_BIN (npm install failed?)"

# -------------------------------------------------------------- chrome ----
BROWSER_DIR="$ROOT/node_modules/.browser"
CHROMIUM="$BROWSER_DIR/chromium"
CHROME_LIBS="$BROWSER_DIR/lib"
if [ ! -x "$CHROMIUM" ] || [ ! -f "$CHROME_LIBS/libnss3.so" ]; then
  log "unpacking bundled Chromium (@sparticuz/chromium) + its shared libraries"
  mkdir -p "$BROWSER_DIR"
  node --input-type=module -e "
import fs from 'node:fs';
import zlib from 'node:zlib';
const base = 'node_modules/@sparticuz/chromium/bin/';
fs.writeFileSync('$BROWSER_DIR/chromium', zlib.brotliDecompressSync(fs.readFileSync(base + 'chromium.br')));
fs.chmodSync('$BROWSER_DIR/chromium', 0o755);
for (const name of ['al2023', 'swiftshader', 'fonts']) {
  fs.writeFileSync('$BROWSER_DIR/' + name + '.tar', zlib.brotliDecompressSync(fs.readFileSync(base + name + '.tar.br')));
}
"
  tar -xf "$BROWSER_DIR/al2023.tar" -C "$BROWSER_DIR"
  tar -xf "$BROWSER_DIR/swiftshader.tar" -C "$BROWSER_DIR"
  tar -xf "$BROWSER_DIR/fonts.tar" -C "$BROWSER_DIR"
  rm -f "$BROWSER_DIR"/*.tar
fi
CHROME_VERSION="$(LD_LIBRARY_PATH="$CHROME_LIBS" "$CHROMIUM" --version 2>/dev/null || echo 'unavailable')"

# --------------------------------------------------------------- fonts ----
FONT_OUT="$ROOT/assets/fonts"
if [ ! -f "$FONT_OUT/fonts.css" ]; then
  log "collecting Inter + JetBrains Mono web fonts into assets/fonts"
  mkdir -p "$FONT_OUT"
  node --input-type=module -e "
import fs from 'node:fs';
const jobs = [
  ['@fontsource/inter', 'Inter', [400, 500, 600, 700, 800, 900], ['latin', 'latin-ext', 'cyrillic', 'cyrillic-ext']],
  ['@fontsource/jetbrains-mono', 'JetBrains Mono', [400, 500, 700], ['latin', 'latin-ext', 'cyrillic', 'cyrillic-ext']],
];
let css = '/* Generated by scripts/setup-env.sh — do not edit by hand. */\n';
for (const [pkg, family, weights, subsets] of jobs) {
  const p = 'node_modules/' + pkg;
  if (!fs.existsSync(p)) continue;
  for (const w of weights) {
    for (const subset of subsets) {
      for (const [style, suffix] of [['normal', 'normal']]) {
        const base = pkg.split('/')[1] + '-' + subset + '-' + w + '-' + suffix;
        const src = p + '/files/' + base + '.woff2';
        if (!fs.existsSync(src)) continue;
        fs.copyFileSync(src, '$FONT_OUT/' + base + '.woff2');
        css += \`@font-face{font-family:'\${family}';font-style:\${style};font-weight:\${w};font-display:block;src:url('./\${base}.woff2') format('woff2');}\n\`;
      }
    }
  }
}
fs.writeFileSync('$FONT_OUT/fonts.css', css);
"
fi

# --------------------------------------------------------------- export ----
mkdir -p "$ROOT/.cache/tmp" "$ROOT/renders" "$ROOT/videos"
export PATH="$ROOT/node_modules/.bin:$PATH"
export HYPERFRAMES_FFMPEG_PATH="$FFMPEG_BIN"
export HYPERFRAMES_FFPROBE_PATH="$FFPROBE_BIN"
export HYPERFRAMES_BROWSER_PATH="$CHROMIUM"
export HYPERFRAMES_NO_TELEMETRY=1
export HYPERFRAMES_NO_UPDATE_CHECK=1
export LD_LIBRARY_PATH="$CHROME_LIBS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export TMPDIR="$ROOT/.cache/tmp"
export LINUX_CLIP_ROOT="$ROOT"

# Make the tools visible even to code that ignores the HYPERFRAMES_* paths.
mkdir -p "$ROOT/.cache/bin"
ln -sf "$FFMPEG_BIN" "$ROOT/.cache/bin/ffmpeg"
ln -sf "$FFPROBE_BIN" "$ROOT/.cache/bin/ffprobe"
export PATH="$ROOT/.cache/bin:$PATH"

log "node     $(node -v)"
log "ffmpeg   $("$FFMPEG_BIN" -version | head -1 | cut -d' ' -f1-3)"
log "ffprobe  $("$FFPROBE_BIN" -version | head -1 | cut -d' ' -f1-3)"
log "browser  $CHROME_VERSION"
log "hyperframes $(node_modules/.bin/hyperframes --version 2>/dev/null | tail -1)"
log "fonts    $(ls "$FONT_OUT" | grep -c woff2 || true) woff2 files in assets/fonts"
log "env ready (HYPERFRAMES_BROWSER_PATH, HYPERFRAMES_FFMPEG_PATH, TMPDIR=$TMPDIR)"
