# Plan: slower, bolder meter readouts

adw_id: 29af2dc9

## Request

> the rms and peak values update too fast, maybe 1 second update is better. also white for the peak readout is hard
> to see. make it moer visible. for both use bold text

## What this changes

Only the **numbers** beside each meter (the readouts added in e4159c50) change. The meter bars, the RMS fill, the white
peak tick and the layout stay as they are.

1. **Update once per second.** The numbers change only when playback crosses a whole second.
2. **The peak number gets a new colour.** It becomes a bright amber that stands out on the grey surround. It is no
   longer white.
3. **Both numbers are bold.**

## Current code (for reference)

- `Sources/Meter.swift`: `reading(table:time:)` returns `(rms, peak)` at `time`. The peak is held from the start of
  the current whole second, and table index n is file time n/60. `readoutText(_:)` formats a dB value.
- `Sources/GlanceView.swift`, about line 601, `drawMeterReadout(_:peakBox:rmsBox:time:)`: it calls `reading` with
  the live time, then draws with `NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)`, the peak in `.white`
  and the RMS in `.controlAccentColor`.
- `Sources/GlanceView.swift`, about line 53, the `private enum Colour` palette.
- `Sources/Checks.swift`, about line 38: prints `meter <lane> at <t> s: peak …, rms … dBFS` using `reading(...)`
  at `duration / 3`.

## Design: the 1 s update

The readout is a pure function of playback time. It needs no timer and no stored state, so it still holds still when
paused, follows seeks, and draws the same in the `--check` PNGs.

Let `s = floor(time)`, the whole second playback is in.

- **For `time >= 1`:** for all of `[s, s+1)` the readout shows the second that just ended, `[s−1, s)`:
  - **Peak:** the largest block peak in that second, `max(table.peak[(s−1)·60 + 1 ... s·60])`. This is the value
    the peak tick reached just before it reset at `s`.
  - **RMS:** the 300 ms RMS at the boundary, `table.rms[s·60]`. This is what the bar showed at second `s`.
  - Clamp every index to `0 ... table.rms.count − 1`. Near the end of the file, `s·60` can be past the last entry.
    If the range is empty after clamping, use the clamped end index on its own.
- **For `time < 1`:** no second has finished yet, so show the live `reading(table:time:)`. This also covers files
  shorter than 1 s.

## Changes

### 1. `Sources/Meter.swift`: add `readoutReading`

Put it right after `reading(table:time:)`:

```swift
/// What the meter's numbers show at `time`. They change once a second. During second s they show the second
/// before it: its highest block peak, and the RMS at the moment it ended. Before the first second ends they
/// show the live reading.
func readoutReading(table: MeterTable, time: Double) -> (rms: Float, peak: Float) {
    guard time >= 1 else { return reading(table: table, time: time) }
    let last = table.rms.count - 1
    let second = Int(time.rounded(.down))
    let end = min(max(second * 60, 0), last)
    let start = min(max((second - 1) * 60 + 1, 0), end)
    let peak = table.peak[start...end].max() ?? table.peak[end]
    return (table.rms[end], peak)
}
```

Leave `reading(table:time:)` as it is. The bars still use it.

### 2. `Sources/GlanceView.swift`

a. Add one colour to `private enum Colour`, with a doc comment:

```swift
/// The peak readout: bright amber, easy to read on the grey surround.
static let peakReadout = NSColor(deviceRed: 1.00, green: 0.78, blue: 0.20, alpha: 1)
```

b. In `drawMeterReadout`:
   - `let level = reading(table: table, time: time)` becomes `readoutReading(table: table, time: time)`.
   - The font becomes `NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold)`.
   - The peak colour `.white` becomes `Colour.peakReadout`. The RMS colour stays `.controlAccentColor`.
   - Change the doc comment to: `/// The meter's two values as numbers, bold, changing once a second: peak in amber,
     RMS in the fill's colour.`

Do not change `drawMeter`, the peak tick's colour, or the `Layout` boxes. The boxes stay 34 × 11. Bold 9 pt text with
fixed-width digits, such as `−99.9` or `+3.0`, fits in 34 pt. Confirm in the PNG that nothing is clipped (see
Verify).

### 3. `Sources/Checks.swift`

In the meter print loop, use `readoutReading(table: lane.meter, time: drawnTime)` in place of `reading(...)`, so the
printed numbers match the numbers drawn in the PNG. Keep the line format exactly the same. It stays informational and
does not affect the exit status.

### 4. `product-spec.md` (bump to v16)

- Status line (line 5): change `v15, 2026-11-28` to `v16, 2026-11-28` and append `v16 makes the meter numbers
  change once a second, bold, with the peak in amber.`
- Version table (after the v15 row, about line 21): add `| v16 | Meter readouts change once a second, in bold. The
  peak readout is amber. |`
- Colour table (about line 317): `| Meter readouts | Peak amber (1.00, 0.78, 0.20), RMS `controlAccentColor` |`.
  Leave the `Meter peak tick | White` row alone.
- Layout rows (about lines 340–341): `9 pt` becomes `9 pt bold`. Peak `white` becomes `amber`.
- Meter section, Readout bullet (about line 454–456): say that the numbers change once a second. During second s
  (s ≥ 1) they show the second before: the peak is the highest block peak from (s−1)·60+1 to s·60, and the RMS is the
  RMS at s. Before 1 s they show the live values. The peak is amber, the RMS is the accent colour, both bold. Drop
  "They show the same values as the bar". Replace it with "the values the bar showed as that second ended".
- Check section (about line 500): the printed readout is the once-a-second readout.
- Check 22 (about line 600): keep the expected numbers. The T4 tones are steady, so the 1 s summary gives the same
  values. Add to the hand part: "the numbers change once a second; the peak number is amber and both are bold".
  Set the result to `PNG and printed numbers: not run (v16). Hand: not run.` unless you actually run it, and then
  record what you saw.

### 5. `README.md`

Line 4 and the `Meter.swift` row (line 66) only need light edits. For example, make the file row "RMS and block-peak
tables, the once-a-second readout values, and the readout text". Do not add new sections.

## Verify

1. `./build.sh` must exit 0. It compiles both architectures and runs `--check`. Use `ARCHS=x86_64 ./build.sh` or
   `ARCHS=arm64 ./build.sh` if only one is wanted.
2. `python3 tests/make_test_audio.py build/test-audio`
3. `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T4.wav build/t4.png` must exit 0. The two
   `meter` lines (at 2.00 s) should still read about: L peak −6.0, rms −9.0; R peak −20.0, rms −23.0.
4. Open `build/t4.png` (and `build/t4-zoom.png`). The numbers should be bold, the peak numbers amber, and the RMS
   numbers the accent colour. Nothing should be clipped (a whole `−20.0` should show), and L and R should not touch.
5. Mono `T2.wav`: the same check. One pair of numbers.
6. Hand check, if a display is available: play T4 or any music. The numbers should step once a second while the bar
   and the peak tick still move live, and should hold still when paused.

## Out of scope

- The meter bar, the RMS fill and the white peak tick are unchanged.
- No timers or stored state in the view. The 1 s behaviour comes only from `readoutReading`.
