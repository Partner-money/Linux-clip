#!/usr/bin/env bash
# Render a narrated explainer project and verify the delivered file.
#
#   bash skills/narrated-explainer/scripts/render.sh <project> [extra hyperframes render flags…]
#
# <project> is a name under videos/ or a path to a project directory. The film is written
# to <project>/renders/<name>.mp4 (or delivery/<name>.mp4 as well, if the project has a
# delivery/ folder). After the render the script checks the file with ffprobe — resolution,
# fps, duration, an audio stream — and measures loudness, so a silent or quiet render is
# caught here instead of by the viewer.
set -euo pipefail

PROJECT="${1:?usage: render.sh <project> [render flags…]}"; shift || true
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

# shellcheck source=/dev/null
[ -n "${HYPERFRAMES_FFMPEG_PATH:-}" ] || source "$ROOT/scripts/setup-env.sh" >/dev/null

case "$PROJECT" in
  /*) DIR="$PROJECT" ;;
  *)  if [ -d "$ROOT/videos/$PROJECT" ]; then DIR="$ROOT/videos/$PROJECT"; else DIR="$ROOT/$PROJECT"; fi ;;
esac
[ -f "$DIR/index.html" ] || { echo "no index.html in $DIR" >&2; exit 1; }
NAME="$(basename "$DIR")"
mkdir -p "$DIR/renders"

echo "== render $NAME"
( cd "$DIR" && npx hyperframes render -o "renders/$NAME.mp4" "$@" )

OUT="$DIR/renders/$NAME.mp4"
[ -f "$OUT" ] || { echo "render produced no $OUT" >&2; exit 1; }

echo
echo "== verify"
eval "$("$HYPERFRAMES_FFPROBE_PATH" -v error -select_streams v:0 \
  -show_entries stream=width,height,r_frame_rate -show_entries format=duration,size \
  -of default=noprint_wrappers=1 "$OUT" | awk -F= '
    $1=="width"{w=$2} $1=="height"{h=$2} $1=="r_frame_rate"{fps=$2}
    $1=="duration"{d=$2} $1=="size"{sz=$2}
    END{printf "W=%s H=%s FPS=%s DUR=%s SIZE=%s\n", w, h, fps, d, sz}')"
AUDIO_STREAMS="$("$HYPERFRAMES_FFPROBE_PATH" -v error -select_streams a -show_entries stream=codec_name,sample_rate,channels \
  -of csv=p=0 "$OUT" | paste -sd' ' -)"
echo "video     ${W}x${H} @ ${FPS} fps, ${DUR}s, $(python3 -c "print(f'{$SIZE/1048576:.1f} MB')")"
echo "audio     ${AUDIO_STREAMS:-NONE}"

if [ -z "$AUDIO_STREAMS" ]; then
  echo "WARNING: no audio stream — narration/music is missing from the mix" >&2
else
  LOUDNESS="$("$HYPERFRAMES_FFMPEG_PATH" -hide_banner -nostats -i "$OUT" \
    -af ebur128=peak=true:framelog=quiet -f null - 2>&1 |
    python3 -c '
import re, sys
text = sys.stdin.read()
integrated = re.findall(r"I:\s+(-?[0-9.]+) LUFS", text)
peak = re.findall(r"Peak:\s+(-?[0-9.]+) dBFS", text)
print("%s LUFS, peak %s dBFS" % (integrated[-1] if integrated else "?", peak[-1] if peak else "?"))')"
  echo "loudness  $LOUDNESS"
fi

if python3 -c "
import sys
w, h, fps = int('$W'), int('$H'), eval('$FPS')
sys.exit(0 if (w, h, round(fps)) == (1920, 1080, 30) else 1)"; then
  echo "== ok: $OUT"
else
  echo "== note: ${W}x${H} @ ${FPS} (not 1920x1080@30) — fine if intended"
  echo "== $OUT"
fi
