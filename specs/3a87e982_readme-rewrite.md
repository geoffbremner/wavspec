# Plan: README rewrite — pitch, quickstart, detailed reference

## Request

Edit `README.md` so that:
1. The **first paragraph** sells WavSpec to a human, with a nice image of the built app.
2. A **Quickstart** follows: brief, succinct, runnable step by step by a human or an agent.
3. A **detailed section** follows, aimed mostly at agents but readable by humans.

## Facts to keep (do not invent new ones)

Everything below comes from the current `README.md`, `build.sh` and `product-spec.md`. Use these and nothing more:

- WavSpec is a macOS menu-bar app. Select an audio file in Finder, press **Option-Space**, and a floating panel shows a waveform above a spectrogram (left/right lanes separately for stereo), RMS and peak meters with once-a-second numeric readouts, and a red clip indicator. Playback starts as soon as the panel opens. Zoom in time, scroll and scrub. Space plays or pauses, Esc closes.
- AppKit only, Apple frameworks only (AppKit, AVFoundation, Accelerate, Carbon). No Xcode, no dependencies. Built with Apple's Command Line Tools via `./build.sh`.
- Universal binary (arm64 + x86_64), minimum macOS 15. Ad-hoc signed (no Developer ID, no notarization).
- The first build can take several minutes while the module cache is built.
- The first time, macOS asks whether WavSpec may control Finder (System Settings > Privacy & Security > Automation > WavSpec > Finder). It may ask again after a rebuild.
- `product-spec.md` is the source of truth for behaviour and layout.
- There is no git remote, so **do not write a `git clone` URL**. The Quickstart starts at "in the repo root".

## Files to touch

| File | Change |
| --- | --- |
| `docs/images/wavspec.png` | **New.** Hero screenshot made with the app's own `--check` mode. |
| `README.md` | Rewritten in the three-part structure below. Keep all existing reference content. |

No source, build or spec changes. `build/` is gitignored, so the image must live outside it, in `docs/images/`.

## Step 1 — Make the hero image

`--check` draws the real panel into a 1440×880 PNG (see `build/work/check-x86_64.png` for an example: Glass.aiff, blue/teal spectrogram, meters and readouts). Also writes `<png-without-extension>-zoom.png`.

1. Build if `build/WavSpec.app` is missing: `./build.sh` (exit 0 = built and self-checked).
2. Make the test files: `python3 tests/make_test_audio.py build/test-audio`.
3. Render a few candidates into a scratch folder (still under `build/`, which is ignored):
   ```
   mkdir -p build/hero
   B=build/WavSpec.app/Contents/MacOS/WavSpec
   $B --check /System/Library/Sounds/Glass.aiff build/hero/glass.png
   $B --check build/test-audio/T1.wav build/hero/t1.png
   $B --check build/test-audio/T6.wav build/hero/t6.png
   $B --check /System/Library/Sounds/Submarine.aiff build/hero/submarine.png
   ```
   Judge each run by its exit status (0 = fine).
4. Look at the candidates (Read the PNGs) and pick the one that is most visually striking: busy spectrogram in both lanes, meters showing levels. A good default is **T1.wav** (tone, then a 100 Hz → 10 kHz sweep: the sweep curve is eye-catching) or **Glass.aiff** if T1 looks sparse. T6 shows the red clip indicator; prefer it only if it also looks good overall.
5. Copy only the chosen main image (not the `-zoom` one) to the repo:
   `mkdir -p docs/images && cp build/hero/<chosen>.png docs/images/wavspec.png`
6. Keep it under ~600 KB. If larger, `sips -Z 1200 docs/images/wavspec.png` (resizes in place, keeps aspect).

## Step 2 — Rewrite `README.md`

Structure, in this order. Tone: plain, confident, short sentences, no hype words like "blazing" or "revolutionary", no emoji.

### Title and pitch (human)

```markdown
# WavSpec

**See any audio file the moment you select it.** Click a file in Finder, press Option-Space, and WavSpec
opens a panel with its waveform, spectrogram and level meters, already playing. Stereo files show left and
right separately, faint content shows up against true black, and a red light tells you if it clips. Zoom,
scrub and skip with the keyboard, then press Esc and it's gone. It's a small native Mac app with no
dependencies, built with Apple's free Command Line Tools — no Xcode.

![WavSpec showing <file>: waveform, spectrogram and meters for a stereo file](docs/images/wavspec.png)
```

Wording can be tuned, but keep it to **one paragraph** of 3–5 sentences plus the image, every claim matching the facts above. The alt text must name the file actually shown.

### `## Quickstart`

Numbered, copy-pasteable, at most ~8 lines of content. Something like:

```markdown
## Quickstart

Needs macOS 15 or later and Apple's Command Line Tools (`xcode-select --install`).

1. Build, from the repo root: `./build.sh` — makes `build/WavSpec.app` and checks it. The first build can take a few minutes.
2. Open it: `open build/WavSpec.app` — a menu-bar item appears.
3. Select an audio file in Finder and press **Option-Space**. Allow WavSpec to control Finder when asked.
4. Space plays or pauses, Up/Down zoom, Esc closes.

Headless check (no UI, for scripts and agents):
`build/WavSpec.app/Contents/MacOS/WavSpec --check /System/Library/Sounds/Glass.aiff /tmp/wavspec.png` — exit 0 means it read, played and drew the file.
```

### `## Details` (agent-oriented, human-readable)

Short intro line: "Reference for working on WavSpec. Written to be followed exactly by people and coding agents." Then these `###` subsections, reusing the existing README text nearly verbatim where it exists:

1. **`### Source of truth`** — `product-spec.md` defines behaviour, layout, numbers, colours and the build; change it alongside the code. `specs/` holds the plan for each change; `app_docs/` documents each change as built. Keep sections 4–7 of the spec exact.
2. **`### Constraints`** — bullets: AppKit only (no SwiftUI: its `@State` needs a compiler plugin only Xcode ships); Apple frameworks only (AppKit, AVFoundation, Accelerate, Carbon), no packages; no Xcode, build only through `build.sh`; code must compile with Swift 5.3.2 / macOS 11.1 SDK on an Intel Mac, so avoid newer Swift features; universal arm64 + x86_64, minimum macOS 15; ad-hoc signing.
3. **`### Build`** — existing Build section unchanged (the three `./build.sh` variants, first-build time, unrunnable slice note, Swift 5.3.2 note may move to Constraints — don't duplicate it).
4. **`### Verify a change`** — numbered: (a) `./build.sh` exits 0 — it compiles every slice, signs, and runs `--check` on each runnable slice; on failure it prints `build: failed at: <step>` and leaves the previous app untouched. (b) `python3 tests/make_test_audio.py build/test-audio` makes T1–T6; run `--check` on them and inspect the PNGs. (c) Pass criteria are in section 10 of `product-spec.md`. (d) Judge commands by exit status. Hand checks (hotkey, playback, Automation prompt) need a person at the Mac.
5. **`### First run`** — existing text unchanged.
6. **`### Keys`** — existing table and the zoom paragraph unchanged.
7. **`### Command-line modes`** — existing text unchanged, plus one line on what `--check` prints (read details, per-lane slices/spectrogram stats, meter readings, play result) and that it exits non-zero with a `FAIL` line on a read or play failure.
8. **`### Layout`** — existing file table unchanged; add rows for `product-spec.md`, `tests/make_test_audio.py`, `docs/images/`, and one row `justfile`, `adws/` — "Agent workflow tooling (plan, build, test runs); not part of the app."

Remove the old top-level `## Build`, `## First run`, etc. — they now live under `## Details` as `###`. No content from the old README may be lost; only moved.

## Verification

1. `test -f docs/images/wavspec.png && sips -g pixelWidth -g pixelHeight docs/images/wavspec.png` exits 0; Read the image to confirm it is the full panel and looks good.
2. `grep -c '](docs/images/wavspec.png)' README.md` prints 1.
3. Heading order: `grep -n '^##' README.md` shows `## Quickstart`, then `## Details` with the `###` subsections above, and nothing above Quickstart except the title, pitch paragraph and image.
4. Every key in the old Keys table, every `./build.sh` variant, both command-line modes and every `Sources/*.swift` file still appear in the README (`for f in Sources/*.swift; do grep -q "$f" README.md || echo missing $f; done` prints nothing).
5. Run the Quickstart's headless check command exactly as written; it exits 0.
6. `git status` shows only `README.md` and `docs/images/wavspec.png` changed/added (plus this spec). Nothing under `build/` is staged.
