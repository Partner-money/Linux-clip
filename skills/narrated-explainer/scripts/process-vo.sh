#!/usr/bin/env bash
# Turn raw TTS clips into narration ready for timeline planning.
#
#   bash skills/narrated-explainer/scripts/process-vo.sh <raw-dir> <out-dir> [speed] [pause]
#   e.g. bash .../process-vo.sh assets/vo assets/narration 1.3
#
# Per clip: trim edge silence → speed up ×speed → squeeze pauses to `pause` seconds →
# normalise to −18 LUFS → 48 kHz mono MP3. Prints one row per clip (raw → processed
# duration, speech spans, pause map) and writes <out-dir>/measure.json, which the
# timeline planner reads to place scenes on the real phrase boundaries.
#
# Env: HYPERFRAMES_FFMPEG_PATH / HYPERFRAMES_FFPROBE_PATH (fall back to PATH),
#      VO_SILENCE_THRESHOLD (default -42dB).
set -euo pipefail

RAW_DIR="${1:?usage: process-vo.sh <raw-dir> <out-dir> [speed] [pause]}"
OUT_DIR="${2:?usage: process-vo.sh <raw-dir> <out-dir> [speed] [pause]}"
SPEED="${3:-1.3}"
PAUSE="${4:-0.28}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "$OUT_DIR"
shopt -s nullglob nocaseglob
inputs=("$RAW_DIR"/*.mp3 "$RAW_DIR"/*.wav "$RAW_DIR"/*.m4a "$RAW_DIR"/*.ogg)
shopt -u nullglob nocaseglob
[ "${#inputs[@]}" -gt 0 ] || { echo "no audio clips in $RAW_DIR" >&2; exit 1; }

rows=()
for src in "${inputs[@]}"; do
  name="$(basename "$src")"
  name="${name%.*}"
  row="$(python3 "$HERE/vo_process.py" "$src" "$OUT_DIR/$name.mp3" \
      --speed "$SPEED" --pause "$PAUSE" \
      ${VO_SILENCE_THRESHOLD:+--threshold "$VO_SILENCE_THRESHOLD"} \
      --tmp "$OUT_DIR/.$name.tmp.wav")"
  rows+=("$row")
  printf '%s\n' "$row" | python3 -c '
import json, sys
d = json.load(sys.stdin)
pauses = " ".join("%.2f-%.2f" % (a, b) for a, b in d["pauses"]) or "-"
print("%-10s %7.2fs   pauses: %s" % (d["clip"], d["processed"], pauses))'
done

python3 - "$OUT_DIR/measure.json" "$SPEED" "$PAUSE" "${rows[@]}" <<'PY'
import json, sys
path, speed, pause = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
clips = [json.loads(r) for r in sys.argv[4:]]
total = round(sum(c["processed"] for c in clips), 3)
json.dump({"speed": speed, "pause": pause, "total": total, "clips": clips},
          open(path, "w"), ensure_ascii=False, indent=2)
print()
print(f"total narration: {total:.2f}s after ×{speed}, pauses ≤ {pause}s")
print(f"written: {path}")
PY
