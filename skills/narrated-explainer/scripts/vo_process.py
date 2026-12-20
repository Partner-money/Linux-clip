#!/usr/bin/env python3
"""Voiceover post-processing for narrated explainers (used by process-vo.sh).

Why not a single ffmpeg chain? `silenceremove=stop_silence` does not keep exactly the
silence you ask for (it keeps stop_duration + stop_silence), which made pause lengths
unpredictable and broke the timing budget. So we do it deterministically:

  1. trim leading/trailing silence, speed up (atempo), write a temp WAV;
  2. detect silence runs with silencedetect;
  3. rebuild the clip from speech spans, clipping every long pause to `--pause`;
  4. one loudnorm pass to -18 LUFS, encode 48 kHz mono MP3;
  5. report duration, speech spans and the pause map.
"""
from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import subprocess
import sys

FFMPEG = os.environ.get("HYPERFRAMES_FFMPEG_PATH") or "ffmpeg"
FFPROBE = os.environ.get("HYPERFRAMES_FFPROBE_PATH") or "ffprobe"


def run(cmd: list[str]) -> str:
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        sys.stderr.write(proc.stderr[-2000:])
        raise SystemExit(f"command failed: {' '.join(cmd[:3])} …")
    return proc.stderr


def duration(path: pathlib.Path) -> float:
    out = subprocess.run(
        [FFPROBE, "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
        capture_output=True, text=True, check=True,
    ).stdout.strip()
    return float(out)


def silences(path: pathlib.Path, threshold: str, min_len: float = 0.12) -> list[tuple[float, float]]:
    err = run([FFMPEG, "-hide_banner", "-nostats", "-i", str(path),
               "-af", f"silencedetect=n={threshold}:d={min_len}", "-f", "null", "-"])
    spans: list[tuple[float, float]] = []
    pending: float | None = None
    for line in err.splitlines():
        m = re.search(r"silence_start: (-?[0-9.]+)", line)
        if m:
            pending = max(0.0, float(m.group(1)))
            continue
        m = re.search(r"silence_end: ([0-9.]+) \| silence_duration: ([0-9.]+)", line)
        if m and pending is not None:
            spans.append((pending, float(m.group(1))))
            pending = None
    if pending is not None:  # clip ends in silence
        spans.append((pending, duration(path)))
    return spans


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("src", type=pathlib.Path)
    ap.add_argument("dst", type=pathlib.Path)
    ap.add_argument("--speed", type=float, default=1.3)
    ap.add_argument("--pause", type=float, default=0.28)
    ap.add_argument("--threshold", default="-42dB")
    ap.add_argument("--lufs", type=float, default=-18.0)
    ap.add_argument("--tmp", type=pathlib.Path, default=None)
    args = ap.parse_args()

    tmp = args.tmp or args.dst.with_suffix(".tmp.wav")
    tmp.parent.mkdir(parents=True, exist_ok=True)
    args.dst.parent.mkdir(parents=True, exist_ok=True)

    trim = (f"silenceremove=start_periods=1:start_duration=0:start_threshold={args.threshold}:detection=peak,"
            f"areverse,"
            f"silenceremove=start_periods=1:start_duration=0:start_threshold={args.threshold}:detection=peak,"
            f"areverse")
    chain = f"{trim},atempo={args.speed}" if args.speed != 1 else trim
    run([FFMPEG, "-v", "error", "-y", "-i", str(args.src), "-af", chain,
         "-ar", "48000", "-ac", "1", "-c:a", "pcm_s16le", str(tmp)])

    total = duration(tmp)
    spans = silences(tmp, args.threshold)
    # Keep every speech span, keep at most `--pause` of each silence, drop the rest.
    keep: list[tuple[float, float]] = []
    cursor = 0.0
    for start, end in spans:
        keep.append((cursor, start))
        keep.append((start, min(end, start + args.pause)))
        cursor = end
    keep.append((cursor, total))
    keep = [(a, b) for a, b in keep if b - a > 0.02]

    parts, labels = [], []
    for i, (a, b) in enumerate(keep):
        parts.append(f"[0:a]atrim=start={a:.4f}:end={b:.4f},asetpts=PTS-STARTPTS[a{i}]")
        labels.append(f"[a{i}]")
    graph = ";".join(parts) + f";{''.join(labels)}concat=n={len(labels)}:v=0:a=1,loudnorm=I={args.lufs}:TP=-2:LRA=7[out]"

    run([FFMPEG, "-v", "error", "-y", "-i", str(tmp), "-filter_complex", graph,
         "-map", "[out]", "-ar", "48000", "-ac", "1", "-c:a", "libmp3lame", "-b:a", "192k", str(args.dst)])
    tmp.unlink(missing_ok=True)

    final = duration(args.dst)
    pauses = silences(args.dst, args.threshold)
    speech = []
    cursor = 0.0
    for s, e in pauses:
        if s - cursor > 0.02:
            speech.append([round(cursor, 2), round(s, 2)])
        cursor = e
    if final - cursor > 0.02:
        speech.append([round(cursor, 2), round(final, 2)])

    print(json.dumps({
        "clip": args.dst.stem,
        "processed": round(final, 3),
        "speed": args.speed,
        "pause": args.pause,
        "speech": speech,
        "pauses": [[round(s, 2), round(e, 2)] for s, e in pauses],
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()
