# WavSpec

A menu-bar app that shows and plays the audio file selected in Finder: waveform, spectrogram,
RMS and peak meters with once-a-second numeric readouts and a clip indicator. AppKit only, built with Apple's Command Line Tools. No Xcode, no dependencies.
Behaviour and layout are defined in `product-spec.md`.

## Build

    ./build.sh                          # universal build/WavSpec.app (arm64 + x86_64), macOS 15+
    ARCHS=x86_64 ./build.sh             # one architecture
    CHECK_AUDIO=<file> ./build.sh       # file used by the self-check (default: Glass.aiff)

The first build can take several minutes while the module cache is made. A slice this Mac can't
run is compiled but not run-checked (arm64 on an Intel Mac).

Built here with Swift 5.3.2 and the macOS 11.1 SDK on an Intel Mac, so the code avoids newer
Swift features.

## First run

Open `build/WavSpec.app`, select an audio file in Finder and press Option-Space. macOS asks once
whether WavSpec may control Finder. If refused, turn it on in System Settings > Privacy &
Security > Automation > WavSpec > Finder. It may ask again after a rebuild.

## Keys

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

## Command-line modes

The binary is `build/WavSpec.app/Contents/MacOS/WavSpec`.

    WavSpec --check <audio> <png> [linear]    # read, play 0.5 s silently, draw the panel
    WavSpec --icon <folder>                   # write the ten .iconset PNGs

`--check` also draws the panel zoomed to 8× (less for very short files) into `<png>-zoom.png`,
named without the first file's extension, and prints how long the read took.

Test files (T1-T6): `python3 tests/make_test_audio.py build/test-audio`.

## Layout

| File | Job |
| --- | --- |
| `Sources/main.swift` | Entry point: command-line modes, else the app |
| `Sources/AppDelegate.swift` | Menu-bar item, hotkey, what Option-Space does |
| `Sources/Hotkey.swift` | The system-wide hotkey |
| `Sources/FinderSelection.swift` | Asks Finder for the selected file |
| `Sources/AudioReader.swift` | The model, and one read of a file into per-lane data |
| `Sources/Spectrum.swift` | Spectrogram transform, row tables, frequency marks |
| `Sources/Meter.swift` | RMS and block-peak tables, the once-a-second readout values, the readout text, and the clip indicator's strength |
| `Sources/Player.swift` | Playback |
| `Sources/PanelController.swift` | The floating panel and its state |
| `Sources/GlanceView.swift` | All drawing, keys, clicks, scrolls and pinches |
| `Sources/Zoom.swift` | Zoom and scroll window, spectrogram pyramid |
| `Sources/Checks.swift` | `--check` and `--icon` |
| `Info.plist`, `build.sh` | Bundle values and the build |
