# Making the Airframe tour

[Open the playground](../../docs/index.html) from a checkout. All the illustrations, fonts, simulations, captions and media live under [docs/tour](../../docs/tour). The page works directly from disk or on a static server. It takes no screenshots of your Mac, runs no Airframe commands and needs no local service.

The tour uses the Airframe 0.2.3 build 24 JSON5 bindings. The 13 chapters cover the work you can do with the app, including combinations such as zooming a split, moving a tab group, scrolling beside a pin, opening Companion over a shell, and sending a layout to a workspace and back. The demonstrations use a finite set of sample windows. The [shortcut reference](../../docs/tour/reference.js) also describes configuration, permissions and CLI operations that the simulation cannot perform.

## GitHub Pages

[The public site](https://filipac.github.io/airframe/) serves `/docs` from the `airframe-tour` branch. The `docs/.nojekyll` file keeps the HTML, scripts, transcripts and media intact. Use paths relative to `docs/index.html` for assets so they work from both the project URL and a local checkout. The renderer is only needed when the presentation changes.

## Edit a demonstration

- Start in [chapters.js](../../docs/tour/chapters.js) for the controls and guided examples. [model.js](../../docs/tour/model.js) tracks the desktop. [screen.js](../../docs/tour/screen.js) draws the layout, and [panels.js](../../docs/tour/panels.js) handles Window Deck, Companion and Agent Terminal.
- Update the matching entry in [reference.js](../../docs/tour/reference.js). A row with an action executes it in the simulation. A row without one links to its topic.
- [story.cjs](story.cjs) and [highlights.cjs](highlights.cjs) contain the two scripts. Each shot has a space-separated sequence of actions, a title, narration and optional staging instructions. The `before` field sets a starting state. The `spoken` field can change a pronunciation while preserving the original words in captions.
- Run the checks below. If a change affects a recorded scene, rebuild that film. Regenerate the guide and portable folder last so they pick up the latest stills, chapter times and assets.

## Check the tour

Run these commands from the repository root. The model tests need only Node. Browser checks use Playwright, a browser with H.264 and AAC support, and the checked-in films. The original build used Node 26 and Playwright 1.67.0-alpha-2026-12-17 on macOS.

```sh
node scripts/tour/test-model.cjs
work="$PWD/.build/tour-play"
mkdir -p "$work"
npm install --prefix "$work" --no-save playwright@1.67.0-alpha-2026-12-17
export NODE_PATH="$work/node_modules"
node "$NODE_PATH/playwright/cli.js" install chromium webkit
node scripts/tour/test-site.cjs
node scripts/tour/test-site.cjs --webkit
```

Set `CHROME_PATH` to use a specific Chromium executable. Browser checks block network requests, exercise the controls and reference links, switch films with captions enabled, seek through every chapter and test six viewport sizes. To replay a model failure, use the printed seed or `--replay` command.

## Rebuild the videos

The renderer uses headless Chromium and FFmpeg with libx264, AAC and ffprobe. The audio pipeline uses Python 3.12. Download the [Kokoro ONNX model files](https://github.com/thewh1teagle/kokoro-onnx/releases/tag/model-files-v1.1) once. All speech synthesis then runs locally. The model and voice packs stay under `.build`.

```sh
uv venv --python 3.12 "$work/.venv"
py="$work/.venv/bin/python"
uv pip install --python "$py" kokoro-onnx==0.6.1 soundfile==0.14.0
mkdir -p "$work/voice"
origin=https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1
for file in kokoro-v1.0.onnx voices-v1.0.bin; do
  curl --fail --location "$origin/$file" --output "$work/voice/$file"
done
(cd "$work/voice" && shasum -a 256 -c - <<'SUMS'
beb0d1848dee9a49da392cc3df26958d46cfa35d321edf434f52949153f0df3a  kokoro-v1.0.onnx
bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d  voices-v1.0.bin
SUMS
)
```

[narrate.py](narrate.py) synthesizes a WAV for each shot with the English `af_heart` voice. The measured duration controls the timeline, captions and transitions. [score.mjs](audio/score.mjs) synthesizes the score and interaction sounds. [assemble.py](assemble.py) mixes the narration with the score, adds selectable subtitles and chapter markers, decodes the complete film and checks the timing. The `--publish-files` flag copies the results into `docs/tour` **locally**.

### Full tour

```sh
"$py" scripts/tour/narrate.py
node scripts/tour/render.cjs --preflight
node scripts/tour/render.cjs --workers 4 --preset slow --crf 20
"$py" scripts/tour/assemble.py --publish-files
```

### Overview

```sh
"$py" scripts/tour/narrate.py --story scripts/tour/highlights.cjs \
  --out "$work/short" --speed 1.07 --title 'Airframe · A quick tour'
node scripts/tour/render.cjs --out "$work/short" --preflight
node scripts/tour/render.cjs --out "$work/short" --workers 2 --preset slow --crf 18
"$py" scripts/tour/assemble.py --out "$work/short" --highlights --publish-files
```

Audio and scene caches are keyed by their inputs. Pass `--only 0,1,2` for a few zero-based shots or `--force` to render again. Run the full render for each changed edition before assembling it. The published MP4s are 1920 × 1080 at 24 frames per second. The full tour also provides a [transcript](../../docs/tour/transcript.md). See the [credits](../../docs/tour/CREDITS.md) for asset sources and licenses.

## Pocket guide and portable copy

```sh
node scripts/tour/guide.cjs
node scripts/tour/portable.cjs
node scripts/tour/test-site.cjs --portable
node scripts/tour/test-site.cjs --portable --webkit
```

The guide prints 15 pages with linked contents, a screenshot per topic, five actions per topic and a key legend. Use `--stills-only` on `guide.cjs` to refresh the illustrated HTML fallback without replacing the PDF.

Copy the four files in `.build/tour-play/portable` together. The HTML contains its own simulation, illustrations, fonts, text and credits. The two MP4s and the PDF are separate files so they open in a phone’s native viewers. File previews that disable JavaScript may show only the illustrated guide. Open the HTML in a browser with JavaScript to use the controls.
