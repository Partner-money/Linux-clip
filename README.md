# Linux-clip

Видео «кодом»: HTML-композиции → MP4 через [HyperFrames](https://github.com/heygen-com/hyperframes) + ffmpeg,
с русской TTS-озвучкой. Репозиторий содержит рабочий скилл, шаблоны, скрипты пайплайна и
подготовленное окружение (без root и без apt).

## Быстрый старт

```bash
source scripts/setup-env.sh          # окружение: Node, ffmpeg, Chromium, шрифты, TMPDIR
bash scripts/new-video.sh my-clip "Заголовок"
cd videos/my-clip
npx hyperframes preview --foreground --no-open --port 3002   # Studio на 127.0.0.1:3002
```

Проверка и рендер:

```bash
cd videos/my-clip
npx hyperframes lint      # секунды
npx hyperframes check     # lint + runtime + layout + motion + contrast + craft + audio
bash ../../skills/narrated-explainer/scripts/render.sh my-clip
```

## Что где лежит

| путь | что это |
|---|---|
| `skills/narrated-explainer/SKILL.md` | скилл: как делать озвученный explainer (процесс, дизайн-система, подводные камни) |
| `skills/narrated-explainer/templates/` | `index.html` (дизайн-система + маркеры таймлайна) и `scene.html` (каркас сцены) |
| `skills/narrated-explainer/scripts/process-vo.sh` | сырые TTS-клипы → обрезка краёв, паузы 0.28 с, ускорение ×1.3, −18 LUFS, карта пауз |
| `skills/narrated-explainer/scripts/plan-timeline.py` | тайминг сцен по фактической длине озвучки → `timeline.json` + вставка в `index.html` |
| `skills/narrated-explainer/scripts/render.sh` | рендер + проверка файла (1920×1080, fps, аудиопоток, LUFS) |
| `scripts/setup-env.sh` | ставит и связывает ffmpeg/ffprobe/Chromium/шрифты, экспортирует `HYPERFRAMES_*` |
| `scripts/new-video.sh` | каркас проекта в `videos/<name>/` (`BRIEF.md`, `SCRIPT.md`, шрифты, композиции) |
| `scripts/expose.mjs` | прокси `0.0.0.0:8080 → 127.0.0.1:3002`, чтобы Studio открывалась извне песочницы |
| `docs/HYPERFRAMES.md` | конспект по HyperFrames: модель рендера, контракт, атрибуты, CLI, ограничения стенда |
| `videos/pipeline-test/` | проверочный проект: 2 сцены, русский текст, локальные шрифты, mp3-дорожка |

## Пайплайн озвученного ролика

1. `BRIEF.md` (что за ролик) + `SCRIPT.md` (сценарий = то, что звучит), сцена = один TTS-клип.
2. Озвучка: по клипу на сцену в `assets/vo/sNN.mp3` (≤10 клипов за один заход).
3. `process-vo.sh assets/vo assets/narration 1.3` → нормализованные клипы + `measure.json`.
4. `plan-timeline.py assets/narration scenes.txt --audio-dir assets/narration --write index.html`
   — слоты, `data-composition-src` и `<audio>` с реальными длительностями.
5. Сцены в `compositions/sNN-*.html` по `templates/scene.html`; визуал появляется тогда, когда
   фраза это называет.
6. `npx hyperframes lint` → `check` → `snapshot` (контакт-лист глазами) → `render.sh`.
7. Превью: `preview` + `node scripts/expose.mjs 8080 3002` (Studio доступна снаружи песочницы).

## Окружение стенда (важно)

Песочница не имеет доступа к `deb.debian.org`, `storage.googleapis.com` и CDN, поэтому
`setup-env.sh` собирает инструменты из npm/PyPI: ffmpeg 9 из wheel `imageio-ffmpeg`, ffprobe из
`@ffprobe-installer/linux-x64`, Chromium 158 из `@sparticuz/chromium` (плюс его `.so` через
`LD_LIBRARY_PATH`), шрифты Inter / JetBrains Mono из `@fontsource`. Подробности, цифры скорости и
подводные камни — в `docs/HYPERFRAMES.md`.

Требуется Node ≥ 22.19. Скрипты идемпотентны, запускать в каждой новой сессии:

```bash
source scripts/setup-env.sh
```

## Проверка, что всё живо

```bash
source scripts/setup-env.sh && npx hyperframes doctor
bash skills/narrated-explainer/scripts/render.sh pipeline-test   # ~15 с, даёт 6-секундный MP4
```
