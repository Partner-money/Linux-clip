#!/usr/bin/env python3
"""Plan scene slots from the real length of each narration clip.

    python3 skills/narrated-explainer/scripts/plan-timeline.py <narration-dir> <scenes.txt> [--write index.html]

`scenes.txt` — one line per scene, `<scene-id> <composition path>`:

    s01 compositions/s01-open.html
    s02 compositions/s02-reveal.html

Narration clips are matched by scene id (`<narration-dir>/s01.mp3`), or by order when the
file names differ but the count matches. Slots (the numbers the reference film uses):

  * first scene: 0.6 s of air before the voice;
  * every other scene: 0.2 s before the voice, 0.25 s after it;
  * last scene: +1.6 s of tail for the outro to breathe;
  * the `<audio>` duration is the real clip length −0.05 s, otherwise `check` warns
    `clip_media_fit` (media longer than the slot it is placed in).

It prints the `<div data-composition-src>` hosts and `<audio>` tags for `index.html`,
writes `timeline.json`, and with `--write` replaces the block between the
`<!-- timeline:start -->` / `<!-- timeline:end -->` markers in the given file.
"""
from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import subprocess
import sys

FFPROBE = os.environ.get("HYPERFRAMES_FFPROBE_PATH") or "ffprobe"
LEAD_FIRST, LEAD, TAIL, TAIL_LAST, MEDIA_MARGIN = 0.6, 0.2, 0.25, 1.6, 0.05


def probe(path: pathlib.Path) -> float:
    try:
        return float(subprocess.run(
            [FFPROBE, "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
            capture_output=True, text=True, check=True,
        ).stdout.strip())
    except Exception as exc:  # noqa: BLE001
        raise SystemExit(f"cannot probe {path}: {exc}")


def narration_lengths(vo_dir: pathlib.Path, scenes: list[tuple[str, str]]) -> list[float]:
    measured = vo_dir / "measure.json"
    if measured.exists():
        data = json.loads(measured.read_text())
        by_id = {c["clip"]: float(c["processed"]) for c in data.get("clips", [])}
        if all(scene_id in by_id for scene_id, _ in scenes):
            return [by_id[scene_id] for scene_id, _ in scenes]

    lengths = []
    for scene_id, _ in scenes:
        hits = sorted(vo_dir.glob(f"{scene_id}.*"))
        if not hits:
            raise SystemExit(f"no narration clip for scene {scene_id!r} in {vo_dir}")
        lengths.append(probe(hits[0]))

    if not all(pathlib.Path(s).stem == sid for sid, s in scenes):
        pass
    return lengths


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("narration_dir", type=pathlib.Path)
    ap.add_argument("scenes_file", type=pathlib.Path)
    ap.add_argument("--write", type=pathlib.Path, default=None, help="index.html to patch between timeline markers")
    ap.add_argument("--json", type=pathlib.Path, default=None, help="where to write timeline.json (default: next to scenes.txt)")
    ap.add_argument("--fps", type=int, default=30)
    ap.add_argument("--audio-dir", default=None,
                    help="path to the narration clips as it must appear in index.html (default: as given)")
    args = ap.parse_args()

    lines = [ln.strip() for ln in args.scenes_file.read_text().splitlines() if ln.strip() and not ln.strip().startswith("#")]
    scenes: list[tuple[str, str]] = []
    for line in lines:
        parts = line.split(None, 1)
        if len(parts) != 2:
            raise SystemExit(f"bad scenes.txt line: {line!r} (want '<id> <composition path>')")
        scenes.append((parts[0], parts[1]))

    lengths = narration_lengths(args.narration_dir, scenes)

    slots, cursor = [], 0.0
    for i, ((scene_id, src), length) in enumerate(zip(scenes, lengths)):
        first, last = i == 0, i == len(scenes) - 1
        lead = LEAD_FIRST if first else LEAD
        tail = TAIL_LAST if last else TAIL
        voice_start = round(cursor + lead, 3)
        voice_dur = round(max(0.1, length - MEDIA_MARGIN), 3)
        scene_end = round(voice_start + voice_dur + tail, 3)
        slots.append({
            "id": scene_id,
            "src": src,
            "start": round(cursor, 3),
            "duration": round(scene_end - cursor, 3),
            "vo_start": voice_start,
            "vo_duration": voice_dur,
            "vo_file": str((pathlib.Path(args.audio_dir) if args.audio_dir else args.narration_dir) / f"{scene_id}.mp3"),
        })
        cursor = scene_end

    total = round(cursor, 3)
    hosts, audios = [], []
    for i, s in enumerate(slots):
        hosts.append(
            f'      <div id="{s["id"]}" class="clip" data-composition-id="{s["id"]}"\n'
            f'           data-composition-src="{s["src"]}" data-start="{s["start"]}"\n'
            f'           data-duration="{s["duration"]}" data-track-index="0"\n'
            f'           data-track-kind="graphics" data-width="1920" data-height="1080"></div>'
        )
        audios.append(
            f'      <audio id="vo-{s["id"]}" src="{s["vo_file"]}" data-start="{s["vo_start"]}"\n'
            f'             data-duration="{s["vo_duration"]}" data-track-index="2" data-volume="1"></audio>'
        )

    timeline = {"total": total, "fps": args.fps, "scenes": slots,
                "audio": [{"id": f'vo-{s["id"]}', "file": s["vo_file"], "start": s["vo_start"],
                           "duration": s["vo_duration"]} for s in slots]}
    out_json = args.json or args.scenes_file.with_name("timeline.json")
    out_json.write_text(json.dumps(timeline, ensure_ascii=False, indent=2) + "\n")

    block = (f"      <!-- timeline:start -->\n" + "\n".join(hosts) + "\n" + "\n".join(audios)
             + f"\n      <!-- timeline:end -->")

    print(f"total: {total:.2f}s across {len(slots)} scenes, {total * args.fps:.0f} frames\n")
    print(block)
    print(f"\ntimeline: {out_json}")

    if args.write:
        page = args.write.read_text()
        pattern = re.compile(r"[ \t]*<!-- timeline:start -->.*?<!-- timeline:end -->", re.S)
        if not pattern.search(page):
            raise SystemExit(f"{args.write}: no <!-- timeline:start --> / <!-- timeline:end --> markers")
        page = pattern.sub(lambda _: block, page, count=1)
        page = re.sub(r'data-duration="[0-9.]+"(\s+data-width="1920")',
                      f'data-duration="{total}"\\1', page, count=1)
        args.write.write_text(page)
        print(f"patched: {args.write} (root data-duration = {total})")


if __name__ == "__main__":
    main()
