# Plan: Blue and teal base colours for the spectrogram and waveform

adw_id: 8f9dfee4

## Request

> make the spectrogram and waveform be more of a blue and teal hue as the base colors

## Current state

All plot colours are in `Sources/GlanceView.swift`:

- `private enum Colour` (about lines 43–56) holds `surround`, `backing`, `lightGrey`, `mark`, `outline`, and
  `stops`. `stops` is the five-stop spectrogram colour map. Today it is a magma-like ramp: black → purple →
  magenta → orange → pale yellow.
- `colourTable(floorDB:)` blends linearly between `Colour.stops`. **Do not change the blending code.** Only the
  stop values change.
- `drawWaveform(_:in:time:)` (about lines 312–346) colours played bars with `NSColor.controlAccentColor` (the
  local `accent`) and unplayed bars with `Colour.lightGrey`.
- `drawMeter` also uses `Colour.lightGrey` (track) and `.controlAccentColor` (fill). **The meters are out of
  scope. Leave them unchanged.** That is why `lightGrey` must stay as it is, and the waveform gets its own new
  constants.

`product-spec.md` (repo root) is the source of truth for colours, so it must be updated to match (section 6
table, 6.4, 6.5, the version table and the status line).

## Design decisions (final, no need to ask)

1. **Spectrogram colour map.** Replace the five stops with a ramp from near-black navy, through blue, to teal
   and pale aqua. The first stop stays near black on purpose. Pass criteria 8 and 12a depend on "black = nothing
   there", and the missing band above about 21 kHz must still read as a black strip.

   | Place | Red | Green | Blue | Description |
   | --- | --- | --- | --- | --- |
   | 0% | 0.00 | 0.00 | 0.03 | near black navy (the floor) |
   | 25% | 0.04 | 0.12 | 0.40 | deep blue |
   | 50% | 0.07 | 0.38 | 0.72 | blue |
   | 75% | 0.22 | 0.76 | 0.76 | teal |
   | 100% | 0.88 | 1.00 | 0.96 | pale aqua, near white |

   The 75% teal is close to the app icon's teal (0.38, 0.86, 0.80), so the app looks of a piece.

2. **Waveform bars.**
   - Unplayed bars: teal `NSColor(deviceRed: 0.30, green: 0.70, blue: 0.68, alpha: 1)`, replacing light grey.
   - Played bars: a fixed blue `NSColor(deviceRed: 0.30, green: 0.58, blue: 1.00, alpha: 1)`, replacing
     `controlAccentColor`. A fixed colour keeps the blue/teal look whatever the user's system accent is, and blue
     against teal still clearly shows played versus unplayed.
3. **Unchanged:** the waveform backing (black), the grey surround, the playhead (white), the marks and outlined
   text, the position bar, the meters (track light grey, fill `controlAccentColor`, peak white), and all text
   colours.

## Changes

### 1. `Sources/GlanceView.swift`

a. In `private enum Colour`, add two constants after `lightGrey`:

```swift
    /// Waveform bars not yet played, and played.
    static let waveform = NSColor(deviceRed: 0.30, green: 0.70, blue: 0.68, alpha: 1)
    static let waveformPlayed = NSColor(deviceRed: 0.30, green: 0.58, blue: 1.00, alpha: 1)
```

b. Replace the `stops` array contents (keep the doc comment, `Five evenly spaced stops across the
spectrogram's 90 dB window.`, and the type):

```swift
    static let stops: [[Double]] = [
        [0.00, 0.00, 0.03],
        [0.04, 0.12, 0.40],
        [0.07, 0.38, 0.72],
        [0.22, 0.76, 0.76],
        [0.88, 1.00, 0.96]
    ]
```

c. In `drawWaveform`, remove `let accent = NSColor.controlAccentColor` and change the bar fill to:

```swift
                fill(NSRect(x: x, y: top, width: 1, height: max(1, bottom - top)),
                     bar < playedBars ? Colour.waveformPlayed : Colour.waveform)
```

Make no other code changes. Leave `drawMeter` alone.

### 2. `product-spec.md`

- **Status line (line 5):** bump to `v13, 2026-11-28` and append a sentence such as `v13 gives the spectrogram
  and waveform blue and teal colours.`
- **Version table:** add a row `| v13 | Blue and teal spectrogram colour map and waveform bars. |` after v12.
- **Section 6 colour table:**
  - `Waveform bars not yet played` → `Teal (red 0.30, green 0.70, blue 0.68)`
  - `Waveform bars played` → `Blue (red 0.30, green 0.58, blue 1.00). A fixed colour, not the system accent.`
  - Leave the meter rows as they are (they keep light grey and `controlAccentColor`).
  - `Spectrogram at or below the floor` row: the text "near black" stays correct. Leave it.
- **Section 6.4:** change the bullet "Bars with g below time played ÷ column time, rounded, use the accent
  colour, the rest light grey." to "…use the played blue, the rest teal (section 6)."
- **Section 6.5 stops table:** replace the five rows with the values in Design decision 1 (Red/Green/Blue
  columns only; keep the "Place in the window" labels such as `0% (the floor and below)`,
  `100% (the top and above)`).

Do not edit `specs/78db67f8_wavspec-technical-spec.md`. It is a historical record.

## Verification

1. Build: `./build.sh` (or `ARCHS=arm64 ./build.sh` to go faster). It must exit 0. It compiles, signs, and
   runs `--check` on Glass.aiff.
2. Make the test files: `python3 tests/make_test_audio.py build/test-audio`. Then run the check on T4 (stereo)
   and T2 (missing top band), using the file names the script prints or writes:
   - `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/<T4 file> build/check-t4.png` → exit 0
   - `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/<T2 file> build/check-t2.png linear` → exit 0
3. Open the PNGs (Read tool) and confirm:
   - The spectrograms run from navy/black through blue to teal and pale aqua, with no purple, orange or yellow
     left.
   - In T2 linear, the band above about 21 kHz is still a near-black strip.
   - Waveform bars before the playhead (1/3 across) are blue and after it are teal, on the black backing.
   - The surround and the gaps are still grey, and the meters are unchanged.
4. `grep -n "controlAccentColor" Sources/GlanceView.swift` should now match only the meter fill in `drawMeter`.
5. Grep `product-spec.md` for `0.71 | 0.21` and `0.98 | 0.55`. Both should be gone (the old stops).

## Notes

- Swift 5, Command Line Tools only (no Xcode). Keep to APIs already in use.
- `NSColor(deviceRed:green:blue:alpha:)` is already used in `Checks.swift`, so it is fine here.
