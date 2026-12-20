# HyperFrames — как это работает (конспект + проверено на этом стенде)

Источник: `npx hyperframes docs <topic>`, встроенные скиллы пакета
(`node_modules/hyperframes/dist/skills/hyperframes/`), доки `hyperframes.heygen.com`.
Всё ниже проверено локально на HyperFrames **0.10.57** (см. «Проверки» в конце).

## 1. Модель рендера

HyperFrames не записывает экран в реальном времени. Он **сикает paused-таймлайн GSAP
покадрово**: для каждого кадра выставляется время `t = frame / fps`, страница
перерисовывается, снимается кадр, кадры складываются в видео через ffmpeg. Отсюда два
следствия, на которых держится весь контракт:

- рендер **детерминирован** — один и тот же HTML даёт один и тот же MP4;
- всё видимое обязано быть **функцией времени таймлайна**: никаких `Date.now()`,
  `Math.random()` без seed, `setTimeout`, `fetch`, `repeat: -1`.

Есть два пути съёмки кадра:

| режим | что нужно | скорость |
|---|---|---|
| `BeginFrame` (быстрый) | `chrome-headless-shell` и рендер без `--resolution`-upscale | быстрее, меньше CPU |
| screenshot (медленный) | любой Chrome/Chromium | ~50–60 кадров/с на 1080p, 2 vCPU |

На этом стенде быстрый путь недоступен (см. §7), поэтому идёт screenshot-съёмка, и в
выводе рендера честно стоит предупреждение `BeginFrame did not run`.

## 2. Структура проекта

```
project/
  index.html            # корневая композиция: переменные, монтаж сцен, аудио
  compositions/sNN-*.html  # по сцене на файл
  assets/fonts|vo|img|sfx
  hyperframes.json      # registry/paths/media.autoProxy
  renders/              # выход
```

`index.html` — обычный документ: `<div id="root" data-composition-id="main"
data-width="1920" data-height="1080" data-duration="98.8" data-fps="30">` и внутри только
хосты сцен, фоновые слои и `<audio>`. Сцена целиком живёт в `<template>`: `<style>`,
разметка, `<script>`; корень сцены стилизуется как `#root` с `inset: 0`.

Ключевые правила (нарушение = либо ошибка lint, либо «45 с ожидания на сцену»):

1. `id` хоста = `data-composition-id` сцены = ключ `window.__timelines[...]`.
   Разъедутся — рендер будет ждать таймлайн 45 с на каждую сцену и покажет статику.
2. Сцена не может трогать элементы вне своего файла; id глобально уникальны → префикс сцены.
3. В сценах `fromTo`, не `from`: `from` запоминает стартовое состояние один раз и «плывёт»
   при повторном seek.
4. Таймлайн сцены нельзя `add()`-ить в таймлайн корня — runtime сам сикает каждую сцену.
5. Каждый timed-элемент: `class="clip"`, `data-start`, `data-duration` (секунды, локальные
   для файла), `data-track-index` — только дорожка в Studio, порядок отрисовки — `z-index`.
6. Длина фильма = `data-duration` корня: перебор обрезается, недобор держит последний кадр.

## 3. Атрибуты, которые реально нужны

| атрибут | смысл |
|---|---|
| `data-start`, `data-duration` | когда клип виден/звучит и сколько |
| `data-media-start` | точка входа в файл (трим) |
| `data-volume` | гейн: 1 = 0 dB, 0 = тишина, до 3.98 = +12 dB |
| `data-fade-in`, `data-fade-out` | линейные фейды по краям клипа, секунды |
| `data-has-audio="true"` | оставить звук у `<video>` (иначе обязательно `muted`) |
| `data-composition-src`, `data-variable-values` | вложенная сцена и её переменные |
| `data-playback-rate` | 0.1–10 (речь — 0.85–1.15) |
| `data-no-timeline` | на корне статичной композиции |
| `data-layout-allow-overflow` / `-overlap` | намеренный выход за рамку / наложение |
| `data-var-text`, `data-var-src`, `var(--id)` | биндинг переменных без скрипта |

Переменные: `data-composition-variables` (массив `{id,type,label,default}`) на `<html>`
файла; на хосте — `data-variable-values` (объект). В скрипте —
`window.__hyperframes.getVariables()`. Приоритет: default → значения хоста → `render --variables`.

## 4. GSAP

Таймлайн всегда `{ paused: true }`, регистрируется **после** твинов:
`window.__timelines["sNN"] = tl`. Методы `set/to/fromTo`. Анимируем только
transform/opacity-свойства: x/y/scale/rotation/opacity (+ кратко width/height/visibility).
`left/top/letterSpacing` — lint `gsap_non_transform_motion`. Твин `visibility/autoAlpha` на
`.clip` запрещён — прячем дочерние слои `autoAlpha`, а `.clip` гасим `opacity`.
Позиция в таймлайне — 3-м аргументом в секундах: `tl.to(el, vars, 1.5)`.

Motion по траектории (орбиты, веера): прокси-объект + `onUpdate: () => gsap.set(el, {x, y})`.
Удары/хиты — `tl.set(..., t)` без ease; ease на «хите» его убивает.

## 5. Звук

Звук идёт из `<audio>`/`<video>`, тайминг — обычными атрибутами. `play()/pause()/seek` не
вызывать никогда. У каждого `<audio>` обязателен `id`, иначе он не попадёт в микс.
Музыка, голос, SFX — отдельные элементы на своих дорожках; голос — своя дорожка.
Для замера фактических событий есть `npx hyperframes audio <file> --json`: onsets, silence,
LUFS (`lufsIntegrated`, true-peak, клиппинг), огибающая. Это же — источник «карты пауз»
для синхронизации визуала с озвучкой. `npx hyperframes beats` — биты для музыкального монтажа.

## 6. Цикл работы с CLI

| команда | зачем |
|---|---|
| `hyperframes init <dir> --example=blank --non-interactive --skip-skills` | каркас проекта |
| `hyperframes doctor` | проверка Node/ffmpeg/ffprobe/Chrome/шрифтов; `--json` для агента |
| `hyperframes lint` | быстрая статическая проверка (секунды) |
| `hyperframes check` | lint + runtime + layout + motion + contrast + craft + audio; `--json` даёт `Fix:` |
| `hyperframes snapshot --at 1.2 --at 4.6 --no-end -o <dir>` | PNG-кадры + `contact-sheet.jpg` для глазной проверки |
| `hyperframes preview --foreground --no-open --port 3002` | Studio на 127.0.0.1 |
| `hyperframes timeline` / `compositions` | что когда играет |
| `hyperframes render` | MP4/WebM/MOV/GIF/png-sequence/hls |
| `hyperframes audio` / `normalize-audio` | звуковые измерения, выравнивание LUFS |
| `hyperframes docs <topic>` | встроенная документация: data-attributes, compositions, audio, rendering, gsap, transcribe, motion-blur, troubleshooting, examples |

Полезные флаги `render`: `-q draft|looks|delivery` (по умолчанию `looks`), `--crf`,
`--chroma-subsampling 444` (тонкий цветной текст/UI), `-w/--workers` (4 — обычно оптимум),
`--browser-gpu/--no-browser-gpu`, `--format webm|mov` (прозрачность), `--variables '{...}'`.

## 7. Ограничения этого стенда и обходы

Стенд ходит только в `github.com`, `codeload.github.com`, `api.github.com`,
`registry.npmjs.org`, `pypi.org`, `files.pythonhosted.org`. Отсюда:

| проблема | решение (в `scripts/setup-env.sh`) |
|---|---|
| нет `ffmpeg`/`ffprobe`, `apt` не работает (deb.debian.org недоступен) | ffmpeg 9.0.2 из wheel `imageio-ffmpeg` (PyPI) в `.cache/ffmpeg`; запасной — статический билд из npm `@ffmpeg-installer`; ffprobe — из `@ffprobe-installer/linux-x64` |
| `hyperframes browser ensure` качает `chrome-headless-shell` с storage.googleapis.com — заблокировано | Chromium 158 из npm-тарбола `@sparticuz/chromium` + его `.so` (`al2023.tar.br`, `swiftshader`, `fonts`) в `node_modules/.browser`, путь — в `HYPERFRAMES_BROWSER_PATH`, либы — в `LD_LIBRARY_PATH` |
| GSAP c CDN `cdn.jsdelivr.net` | не проблема: CLI подменяет jsdelivr на встроенный `dist/vendor/npm/gsap@3.15.0` (офлайн). Локальный `gsap.min.js` тоже можно, но не обязателен |
| нет `fc-list`, мало системных шрифтов | Inter + JetBrains Mono (latin/latin-ext/cyrillic/cyrillic-ext, woff2 из `@fontsource`) копируются в `assets/fonts` + генерируется `fonts.css`; в проекте подключаем `<link href="assets/fonts/fonts.css">`. Кириллица проверена кадром |
| нет `whisper-cpp`, Kokoro TTS, MusicGen, Docker | не нужны для пайплайна: озвучка делается инструментом речи агента, музыка — отдельно; `doctor` показывает их как optional `!` |

`doctor` на этом стенде: `FFmpeg ✓ FFprobe ✓ Chrome ✓` (env), `Fonts !` (нет `fc-list`,
Chrome шрифты всё равно видит), `Docker !`, `whisper/TTS/MusicGen !` — все необязательные.

## 8. Что проверено локально

- `npx hyperframes init` + `lint` + `check` + `render` + `snapshot`: работают.
- `videos/pipeline-test`: 2 сцены + русский текст + локальные шрифты + mp3-дорожка →
  `check`: 0 ошибок, runtime/layout/contrast зелёные; `render` → MP4
  **1920×1080, 30 fps, h264 + AAC 48 kHz стерео, 6.00 с**; `snapshot` → PNG + contact sheet.
- Studio `preview` + прокси `scripts/expose.mjs` на `0.0.0.0:8080`: страница, JS-бандл и
  `/api/projects/<id>/files/<path>` отдаются через прокси (200) с чужим Host/Origin.
- Скорость на 2 vCPU (screenshot-съёмка): 6 с видео ≈ 15 с, 10 с ≈ 17 с рендера.
  Для 100-секундного фильма закладывать **5–8 минут** и `TMPDIR` на диске, не в tmpfs.

## 9. Подводные камни из практики

- Корневой `.clip` не должен иметь детей (иначе `nested_structure_needs_subcomposition`):
  фон/затемнение — плоский `div`, анимируется `opacity`.
- Layout `content_overlap`: орбиты и плавающие элементы не должны заезжать в текстовую зону.
- Плоский flex-центрируемый ряд с `opacity: 0` элементами центрируется вместе с невидимыми —
  одиночный заголовок «уезжает». Для поочерёдных слов это норм, для одного — нет.
- Инфо-находки (курсор поверх текста, намеренный выход тега) допустимы, но требуют
  `data-layout-allow-overflow`/`-overlap`, иначе это warning.
- Тип-флор 28 px на 1080p: мелкий текст-«текстура» помечать `data-layout-ignore`.
- `first_frame_empty`: кадр 0 — обложка в соцсетях, на нём уже должно что-то быть.
- `line_unread`: последняя реплика держится ≥ 2 с (0.5 с + 0.3 с на слово).
