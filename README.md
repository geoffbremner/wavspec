# WavSpec

**Click a file in Finder, press Option-Space**, and a floating panel shows its waveform, spectrogram and level meters while it plays. A small box beside them gives the whole file's integrated loudness (BS.1770, LUFS) and loudness range (LRA, LU). Stereo files show left and right separately, faint content stands out against true black, and a red light tells you if it clips. Zoom, scrub and skip, then press Esc to close it. WavSpec is a small Mac menu-bar app with no dependencies, which you build yourself with Apple's free Command Line Tools.

![WavSpec showing T1.wav, a stereo test file: left and right waveforms, spectrograms with two tones and a rising sweep, level meters and the loudness box](docs/images/wavspec.png)

## Quickstart

Needs macOS 15 or later and Apple's Command Line Tools (`xcode-select --install`). Run from the repo root.

1. Build and check: `./build.sh` makes `build/WavSpec.app`. The first build can take several minutes.
2. Check without the panel (for scripts and agents). Exit 0 means the file was read, played silently and drawn:
   `build/WavSpec.app/Contents/MacOS/WavSpec --check /System/Library/Sounds/Glass.aiff /tmp/wavspec.png`
3. To use it, run `open build/WavSpec.app`. It appears in the menu bar.
4. Select an audio file in Finder, press **Option-Space**, and allow WavSpec to control Finder when asked.
5. Space plays or pauses, Up and Down zoom, Esc closes.

## Details

Reference for working on WavSpec, written for coding agents and readable by people.

### Loading

The panel appears and playback starts as soon as the file is open. The waveform, spectrogram and meters
follow in a fraction of a second. The loudness values (`…` until then) and the full zoom detail (a view
zoomed before then is softer) arrive later, about a second later for a four-minute file.

### Source of truth

`product-spec.md` defines behaviour and layout, including the numbers, colours and build. Change it
along with the code. `specs/` holds the plans for changes, and `app_docs/` describes changes as built.

### Constraints

- AppKit only. No SwiftUI: its `@State` needs a compiler plugin that only Xcode ships.
- Apple frameworks only (AppKit, AVFoundation, Accelerate, Carbon). No dependencies.
- No Xcode. Build with Apple's Command Line Tools through `./build.sh`.
- Built here with Swift 5.3.2 and the macOS 11.1 SDK on an Intel Mac, so the code avoids newer
  Swift features.
- Universal binary (arm64 + x86_64), minimum macOS 15.
- Ad-hoc signed. No Developer ID, no notarization.

### Build

    ./build.sh                          # universal build/WavSpec.app (arm64 + x86_64), macOS 15+
    ARCHS=x86_64 ./build.sh             # one architecture
    CHECK_AUDIO=<file> ./build.sh       # file used by the self-check (default: Glass.aiff)

The first build can take several minutes while the module cache is made. A slice this Mac can't
run is compiled but not run-checked (arm64 on an Intel Mac).

### Verify a change

Judge each command by its exit status.

1. Run `./build.sh`. It compiles each requested architecture, signs the app and runs `--check` on each
   one this Mac can run. If a step fails, it reports `build: failed at: <step>` and leaves
   `build/WavSpec.app` unchanged.
2. Make the test files with `python3 tests/make_test_audio.py build/test-audio`. Run `--check` on the
   ones that cover your change and look at the PNGs.
3. Compare the results with the pass criteria in section 10 of `product-spec.md`.
4. The hand checks, such as the hotkey, audible playback and the Finder permission prompt, need a
   person at the Mac. Report any that were not run.

### First run

Open `build/WavSpec.app`, select an audio file in Finder and press Option-Space. macOS asks once
whether WavSpec may control Finder. If refused, turn it on in System Settings > Privacy &
Security > Automation > WavSpec > Finder. It may ask again after a rebuild.

### Keys

| Input | Does |
| --- | --- |
| Option-Space | Show the Finder selection; press again to close |
| Space | Play or pause |
| Left, Right | Skip 5 seconds back or forward |
| = or +, − | Spectrogram more or less sensitive (floor -140 to -80 dB) |
| L | Logarithmic or linear frequency scale |
| Click or drag | Move the playhead |
| Up, Down | Zoom in or out ×2, around the playhead |
| 0 | Zoom back to 1× |
| Pinch, or Command-scroll | Zoom at the pointer |
| Scroll | Pan, when zoomed |
| Esc | Close |

Zoom is in time only, for the waveform and spectrogram together. While zoomed and playing, the view
follows the playhead. Scrolling stops the following until you press Space, Left or Right, or click.

### Command-line modes

The binary is `build/WavSpec.app/Contents/MacOS/WavSpec`.

    WavSpec --check <audio> <png> [linear]    # read, play 0.5 s silently, draw the panel
    WavSpec --icon <folder>                   # write the ten .iconset PNGs

`--check` also draws the panel zoomed to 8× (less for very short files) into `<png>-zoom.png`,
named without the first file's extension. Two more PNGs, named the same way, show the panel while it
loads: `<png>-opening.png` (just after the file opens) and `<png>-pending-zoom.png` (zoomed, before the
zoom detail and loudness arrive). The `read:` line gives the time until the panel has pictures, and the
`deferred:` line the time the later work took.

`--check` prints the read details and read time, waveform and spectrogram figures for each lane, the
meter readings, the loudness values and the playback result. It exits 0 only if it found sound and playback ran. A failed
read or player load prints a `FAIL` line and exits non-zero.

Test files (T1-T8): `python3 tests/make_test_audio.py build/test-audio`.

### Layout

| File | Job |
| --- | --- |
| `Sources/main.swift` | Entry point: command-line modes, else the app |
| `Sources/AppDelegate.swift` | Menu-bar item, hotkey, what Option-Space does |
| `Sources/Hotkey.swift` | The system-wide hotkey |
| `Sources/FinderSelection.swift` | Asks Finder for the selected file |
| `Sources/AudioReader.swift` | The model; opening a file, the display read (waveform, overview spectrograms, meters) and the deferred read (zoom detail, loudness) |
| `Sources/Spectrum.swift` | Spectrogram transform, row tables, frequency marks |
| `Sources/Meter.swift` | RMS and block-peak tables, the once-a-second readout values, the readout text, and the clip indicator's strength |
| `Sources/Loudness.swift` | Integrated loudness (BS.1770-4) and loudness range (EBU Tech 3342) for the whole file |
| `Sources/Player.swift` | Playback |
| `Sources/PanelController.swift` | The floating panel and its state |
| `Sources/GlanceView.swift` | All drawing, keys, clicks, scrolls and pinches |
| `Sources/Zoom.swift` | Zoom and scroll window, spectrogram pyramid |
| `Sources/Checks.swift` | `--check` and `--icon` |
| `Info.plist`, `build.sh` | Bundle values and the build |
| `product-spec.md` | Source of truth for behaviour, layout and the build |
| `tests/make_test_audio.py` | Makes the test files T1-T8 |
| `docs/images/` | Images used by this README |
| `specs/`, `app_docs/` | The plan for a change, and notes on it as built |
| `justfile`, `adws/` | Agent workflow tooling (plan, build, test runs); not part of the app |
