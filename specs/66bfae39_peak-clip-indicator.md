# Plan: clip indicator on the peak readout

adw_id: 66bfae39

## Request

> when clipping happens put a red indicator for a few seconds on the peak reader. don't make it TOO annoying but it should be obvious

## Design (decided — do not re-open)

- **What counts as clipping:** a meter block whose block peak would show as `0.0` or above in the readout, i.e. amplitude ≥ 10^(−0.05/20) ≈ 0.99426 (−0.05 dBFS). This matches the numbers the user sees: the indicator is on exactly when a peak that rounds to 0.0 dBFS or higher happened. (Integer PCM at full scale decodes to 32767/32768 etc., just under 1.0, so a `>= 1.0` test would miss real clipping.)
- **Where:** the existing peak readout box above each meter bar (`Layout.peakReadouts[i]`, 34 × 11). Nothing else on the panel changes; no new layout boxes.
- **Look:** a solid red rounded rectangle (corner radius 3) filling the peak readout box, drawn behind the peak number. While the red is showing, the number is drawn in white instead of amber (amber on red reads badly). No blinking or pulsing — steady, then a short fade. That is the "obvious but not too annoying" balance.
- **Red:** `NSColor(deviceRed: 0.86, green: 0.16, blue: 0.16, alpha: 1)`.
- **Timing:** full strength for 2.5 s after the latest clipped block at or before the playhead, then fades linearly to nothing over 0.5 s (3 s total). A new clip during the hold restarts the 3 s.
- **Live, stateless:** like the rest of the meter, it is a pure function of playback time and the stored `MeterTable` — no timers, no stored state. Consequences (intended): it holds while paused, it follows seeks (seeking to just after a clip shows it; seeking away clears it), and it is per lane (L can be red while R is not). It is live with the playhead, not on the once-a-second readout cadence, so it lights the moment the playhead crosses the clip even though the number may still show the previous second for up to 1 s.
- The 60 Hz redraw timer in `PanelController` already redraws every frame, so the fade animates with no extra work.

## Files and changes

### 1. `Sources/Meter.swift`

Add, after `readoutReading`:

```swift
/// A block peak at or above this shows as 0.0 dBFS or more in the readout: the meter calls it a clip.
let clipLevel = Float(pow(10.0, -0.05 / 20))
/// How long the clip indicator lasts after the last clip, and how much of that is its fade.
let clipHoldSeconds = 3.0
let clipFadeSeconds = 0.5

/// How strongly the clip indicator shows at `time`, 0 to 1. It is 1 for 2.5 s after the last clipped
/// block at or before the playhead, then fades to 0 over 0.5 s.
func clipStrength(table: MeterTable, time: Double) -> Double {
    let index = min(max(Int((time * 60).rounded()), 0), table.peak.count - 1)
    let first = max(0, index - Int(clipHoldSeconds * 60))
    guard let last = stride(from: index, through: first, by: -1).first(where: { table.peak[$0] >= clipLevel })
    else { return 0 }
    let age = Double(index - last) / 60
    let fadeStart = clipHoldSeconds - clipFadeSeconds
    if age <= fadeStart { return 1 }
    return min(max((clipHoldSeconds - age) / clipFadeSeconds, 0), 1)
}
```

Use the same index rounding as `reading(table:time:)`. Guard against an empty table if `peak.count` can be 0 (it is `blockCount + 1`, so at least 1 — fine, but keep the clamp).

### 2. `Sources/GlanceView.swift`

- In `private enum Colour`, add next to `peakReadout`:
  ```swift
  /// Behind the peak readout for a few seconds after a clip.
  static let clip = NSColor(deviceRed: 0.86, green: 0.16, blue: 0.16, alpha: 1)
  ```
- In `drawMeterReadout(_:peakBox:rmsBox:time:)`:
  - `let strength = CGFloat(clipStrength(table: table, time: time))`
  - If `strength > 0`: `Colour.clip.withAlphaComponent(strength).setFill()` and `NSBezierPath(roundedRect: peakBox, xRadius: 3, yRadius: 3).fill()`, before drawing the text.
  - Peak text colour: `strength > 0 ? (NSColor.white.blended(withFraction: 1 - strength, of: Colour.peakReadout) ?? .white) : Colour.peakReadout`. Note `blended(withFraction:of:)` — fraction 0 gives white, 1 gives amber — so this fades the text back to amber with the red.
  - RMS readout unchanged.
- Update the doc comment of `drawMeterReadout` to mention the red clip indicator.
- Drawing order otherwise unchanged (the red is part of the readout).

### 3. `Sources/Checks.swift`

Extend the `meter` line to report the indicator at the drawn time so the PNG can be cross-checked:

```
meter <name> at <t> s: peak <readout>, rms <readout> dBFS, clip <on|off>
```

`on` when `clipStrength(table: lane.meter, time: drawnTime) > 0`. Still informational only; exit status unchanged.

### 4. `tests/make_test_audio.py`

Add **T6**: 48 kHz, 16-bit, stereo, 4 s. Both channels a 1 kHz sine of amplitude 0.25, except the left channel from 0.95 s to 1.05 s has amplitude 1.5 (the encoder's existing clamp to ±1.0 turns that into hard clipping at full scale). Right never clips. Write `T6.wav`, and update the final `print` and the module docstring (T1–T6).

At `--check`'s drawn time (duration/3 ≈ 1.33 s) the last clipped L block is ≈ 0.28 s back, so L must show the indicator at full strength and R must not. The L peak readout (second 0–1, which contains 0.95–1.0 s) should read `0.0`.

### 5. `product-spec.md`

- Status line → v17, 2026-11-28; append "v17 adds a red clip indicator on the peak readout."
- Version table: add `| v17 | Red clip indicator behind the peak readout for 3 s after a peak of 0.0 dBFS or more. |`
- Section 2 "Meters" row: mention the clip indicator.
- Section 6 colour table: add `| Clip indicator | Red (0.86, 0.16, 0.16), behind the peak readout; the peak number turns white while it shows |`.
- Section 6.1 "Peak readout" row: add "Red rounded box (radius 3) behind it after a clip, section 6.8."
- Section 6.8: add a bullet "Clip indicator: …" describing threshold (block peak ≥ 10^(−0.05/20), i.e. readout 0.0 or above), 2.5 s full + 0.5 s linear fade measured from the latest clipped block at or before the playhead, live (not once a second), holds when paused, per lane, white text blended back to amber with the fade, no blinking.
- Section 7.1 step 3: meter line format gains `, clip <on|off>`.
- Section 10 test files: add T6 row. Pass criteria: add check 23 "Clip indicator": in the `--check` PNG of T6 the L peak readout has the red box with a white `0.0`, R has none; `--check` prints `clip on` for L and `clip off` for R; T4 prints `clip off` for both and looks unchanged. Hand: play T6 — L lights red at ~0.95 s, stays ~3 s, fades, holds when paused. Status "Not run (v17)" (the builder/tester may update it to pass if they run it).
- Section 8 files table `Meter.swift` row: add "and the clip indicator's strength".

### 6. `README.md`

- Intro line: "RMS and peak meters with once-a-second numeric readouts and a clip indicator."
- `Sources/Meter.swift` row: add ", and the clip indicator's strength".

## Verify

1. `./build.sh` exits 0 (it also runs `--check` on Glass.aiff).
2. `python3 tests/make_test_audio.py build/test-audio` exits 0 and writes T6.wav.
3. `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T6.wav build/t6.png` exits 0. Its meter lines: L `peak 0.0 … clip on`, R `peak −12.0 … clip off` (0.25 ≈ −12.04 dBFS).
4. Open `build/t6.png`: red box behind the L peak number only, number white and fully readable, not clipped, not overlapping the R box, the plot, or the details line.
5. `--check build/test-audio/T4.wav build/t4.png` exits 0, prints `clip off` for both lanes, numbers unchanged (L −6.0/−9.0, R −20.0/−23.0), PNG looks as before.
6. Optional hand check (needs a display): play T6; red appears at ~0.95 s on L, holds, fades by ~4.05 s; pause during the red and it holds.

## Out of scope

- No clip marking on the meter bar, waveform, or spectrogram.
- No reset-on-click or latching clip light.
- No change to the once-a-second readout numbers or the live bar.
