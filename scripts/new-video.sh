#!/usr/bin/env bash
# Scaffold a new video project from the repo templates.
#
#   bash scripts/new-video.sh <kebab-name> ["Заголовок"]
#
# Creates videos/<name>/ with index.html (design system + timeline markers),
# compositions/ (empty, one file per scene), assets/fonts (Inter + JetBrains Mono),
# hyperframes.json, BRIEF.md and SCRIPT.md skeletons. Then:
#   source scripts/setup-env.sh
#   cd videos/<name>
#   npx hyperframes preview --foreground --no-open --port 3002
set -euo pipefail

NAME="${1:?usage: new-video.sh <kebab-name> [\"Title\"]}"
TITLE="${2:-$NAME}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIR="$ROOT/videos/$NAME"

[ -e "$DIR" ] && { echo "$DIR already exists" >&2; exit 1; }
[ -f "$ROOT/assets/fonts/fonts.css" ] || bash "$ROOT/scripts/setup-env.sh" >/dev/null

mkdir -p "$DIR"/{compositions,assets/fonts,assets/vo,assets/img,renders}
cp "$ROOT"/assets/fonts/*.woff2 "$ROOT/assets/fonts/fonts.css" "$DIR/assets/fonts/"

sed "s|__TITLE__|$TITLE|; s|__TOTAL__|10|" "$ROOT/skills/narrated-explainer/templates/index.html" > "$DIR/index.html"
cp "$ROOT/videos/smoke/hyperframes.json" "$DIR/hyperframes.json" 2>/dev/null || cat > "$DIR/hyperframes.json" <<'JSON'
{
  "$schema": "https://hyperframes.heygen.com/schema/hyperframes.json",
  "paths": { "blocks": "compositions", "components": "compositions/components", "assets": "assets" },
  "media": { "autoProxy": true }
}
JSON

cat > "$DIR/BRIEF.md" <<MD
# $TITLE — бриф

- Формат: 1920×1080, 30 fps, MP4 (H.264 + AAC).
- Длительность (цель): __ с.
- Аудитория и задача: …
- Что зритель должен понять к концу: …
- Что показываем реального (скриншоты, лого, цифры): …
- Чего не делаем: …
MD

cat > "$DIR/SCRIPT.md" <<MD
# $TITLE — сценарий и озвучка

> Сценарий = то, что звучит. Одна сцена = один TTS-клип = один \`assets/vo/sNN.mp3\`.

## s01 — название
Озвучка: «…»

## Что поправлено и почему
- …
MD

echo "created $DIR"
echo "next: пиши сцены в $DIR/compositions/ по шаблону skills/narrated-explainer/templates/scene.html"
