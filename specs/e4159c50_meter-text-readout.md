# Plan: Peak and RMS numbers beside the meters

adw_id: e4159c50

## Request

> i'll want a text readout of the peak and RMS near the dBFS meter.

## How the request is read

Each lane's meter (`drawMeter` in `Sources/GlanceView.swift`) shows RMS as a fill and the held peak as a white
tick, on the 0 to −60 dBFS meter scale. There are no numbers. The request adds a **number for each lane's peak
and RMS, in dBFS, beside that lane's meter bar**. The numbers show exactly what the bar shows: the same
`reading(table:time:)` values (held peak and 300 ms RMS at the playhead). They update with playback and hold
still when paused.

Placement, chosen to need no layout change (the plot, the bars, both dBFS scales and check 21 stay as they are):

- **Peak** above its bar, in the 12 pt gap between the details line (ends at y 52) and the top of the plot
  (y 64). The top of the bar is 0 dBFS, the loud end, where the peak tick lives.
- **RMS** below its bar, in the 12 pt gap between the bottom of the plot (y H − 40) and the footer (y H − 28).
  The RMS fill grows from the bottom of the bar.
- The colours tie each number to its part of the meter: **peak in white** like the peak tick, **RMS in
  `controlAccentColor`** like the RMS fill. There is no room for captions between two lanes, so colour and
  position do the labelling.

Out of scope: how levels are measured (`MeterBuilder` is unchanged), peak-hold timing, the bars, both dBFS
scales, the plot layout, the header, the footer text, zoom. No new keys.

## Current code (for orientation)

`Sources/GlanceView.swift`:
- `Layout` (lines 4–41): `plot = x 16, y 64, width W − 108, height H − 104`. `meterBars` at x `W − 62` (L, also
  mono) and `W − 27` (R), width 11, from `plot.minY` to `plot.maxY`. `meterScale` x `W − 51`, width 24.
- The view is flipped: y grows downward (`bar.maxY` is the bottom of a bar).
- `drawContents()` (≈ line 294): draws the meters then the meter scale at lines 324–327.
- `drawMeter(_:in:time:)` (≈ line 577): calls `reading(table:time:)`, then `dbfs(...)`.
- Helpers: `fill`, `attributes(font:colour:alignment:lineBreak:)`, `dBLabel` (uses U+2212 minus).
- `drawFooter` uses `.monospacedDigitSystemFont(ofSize: 11, weight: .regular)` at y H − 28.

`Sources/Meter.swift`: `reading(table:time:) -> (rms, peak)` (amplitudes), `dbfs(_:) -> Double` (−∞ for 0).

`Sources/Checks.swift`: `runCheck` draws a 720 × 440 view with `fixedPlayTime = duration / 3`, and prints
per-lane lines.

## Changes

### 1. `Sources/Meter.swift` — a shared formatter

Add (internal, not private, so `Checks.swift` can use it too):

```swift
/// A meter level as text: one decimal, U+2212 for minus, "−∞" for silence or anything below −99.95.
func readoutText(_ dB: Double) -> String
```

Rules, in order:
1. If `dB` is not finite or `dB < -99.95` → `"\u{2212}\u{221E}"` (−∞).
2. `let value = (dB * 10).rounded() / 10`. If `value == 0` (this also catches −0.0) → `"0.0"`.
3. If `value > 0` → `"+" + String(format: "%.1f", value)` (float files can exceed full scale).
4. Else → `"\u{2212}" + String(format: "%.1f", -value)`.

Examples: −6.02 → `−6.0`, −0.04 → `0.0`, −23.06 → `−23.1`, 1.24 → `+1.2`, −120 → `−∞`, −∞ → `−∞`.

### 2. `Sources/GlanceView.swift` — draw the readouts

a. **Layout**: add two arrays built beside `meterBars`, one rect per bar, so the drawing code has no magic numbers:

```swift
let peakReadouts: [NSRect]   // above each bar
let rmsReadouts: [NSRect]    // below each bar
```
For each bar rect `b`:
- peak: `NSRect(x: b.midX - 17, y: plot.minY - 12, width: 34, height: 11)`  → y 52 to 63
- rms:  `NSRect(x: b.midX - 17, y: plot.maxY + 1,  width: 34, height: 11)`  → y H − 39 to H − 28

(L box spans W − 73.5 to W − 39.5, R box W − 38.5 to W − 4.5: they don't overlap, and both stay inside the view.)

b. **New method** `drawMeterReadout(_ table: MeterTable, peakBox: NSRect, rmsBox: NSRect, time: Double)`:
- `let level = reading(table: table, time: time)` — the same call `drawMeter` makes, so the numbers always
  match the bar.
- Font: `.monospacedDigitSystemFont(ofSize: 9, weight: .regular)` (fixed-width digits so the number doesn't
  jitter as it changes). Alignment `.center`, line break `.byClipping` via the existing `attributes(...)`.
- Draw `readoutText(dbfs(level.peak))` in `peakBox` in `.white`.
- Draw `readoutText(dbfs(level.rms))` in `rmsBox` in `.controlAccentColor`.
- If `−60.0` or `−∞` is visibly clipped in the 34 × 11 box in the check PNG, drop to 8 pt; don't widen the boxes.

c. **Drawing order**: in `drawContents()`, call it in the same loop as `drawMeter` (right after each
`drawMeter(...)`), i.e. before `drawMeterScale`. Update nothing else in the order.

Note: it must be drawn only when `data` exists (the message path already returns early, so no extra work).

### 3. `Sources/Checks.swift` — print the readout

After drawing the 1× PNG (or right after the per-lane loop — anywhere once `data` is known), for each lane print:

```
meter <L|R|all> at <t> s: peak <readoutText>, rms <readoutText> dBFS
```
using `reading(table: lane.meter, time: data.details.duration / 3)` and `readoutText(dbfs(...))`, with `<t>` as
`String(format: "%.2f", duration / 3)` and the lane name as in the existing `lane ...` line (`lane.name ?? "all"`).
This is informational only: it must not change the exit status.

### 4. Docs

`product-spec.md` (keep its style: every number from the code):
- Status line → v15, 2026-11-28, adding "v15 adds peak and RMS numbers beside each meter."
- Version table: `| v15 | Peak and RMS readout in dBFS above and below each meter bar. |`
- Section 6.1 Layout table: add rows
  - `Peak readout` — "Above each meter bar: box 34 wide, centred on the bar, y 52, height 11. 9 pt, fixed-width
    digits, centred, clipped, white."
  - `RMS readout` — "Below each meter bar: box 34 wide, centred on the bar, from 1 below the plot area, height 11.
    9 pt, fixed-width digits, centred, clipped, `controlAccentColor`."
- Drawing order sentence: "…the waveform scale, the meters with their readouts and the meter scale, …".
- Section 6.8, under "Meter, one per lane", add a bullet: "Readout: the peak and RMS above, in dBFS, as text:
  the peak above the bar in white, the RMS below it in the accent colour. One decimal, U+2212 minus, `+` above
  0 dBFS, `0.0` for anything that rounds to zero, `−∞` for silence or below −99.95. They show the same values as
  the bar."
- Section 7 colours table (around line 313): `| Meter readouts | Peak white, RMS controlAccentColor |`.
- Section 10 checks table: add
  `| 22 | Meter readout | In the --check PNG of T4 the L meter shows about −6.0 above and −9.0 below, the R
  meter about −20.0 above and −23.0 below, clear of the waveform scale, the details line and the footer. --check
  prints the same numbers. Hand: the numbers move with playback and hold when paused. | <result> |`
  Fill `<result>` with what you actually observed (e.g. "Pass on x86_64 (2026-11-28)", hand part "Not run").
- If the spec has a "Meters" summary row (line 58), append "with peak and RMS numbers".

`README.md`: the file table row for `Sources/Meter.swift` → "RMS and block-peak tables, and the readout text";
the intro line already mentions RMS and peak meters — add "with numeric readouts" there.

Do **not** add a new `app_docs/` file; the documenter does that.

## Verification

1. Build: `./build.sh` (or `ARCHS=x86_64 ./build.sh` on this Intel Mac). Exit status 0. This also runs `--check`
   on Glass.aiff.
2. Test files: `python3 tests/make_test_audio.py build/test-audio`.
3. `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T4.wav build/t4.png` → exit 0, and the
   output has two `meter` lines. Expected (playhead at 1.00 s): L peak about `−6.0`, rms about `−9.0`
   (sine 0.5: −6.02 / −9.03); R peak about `−20.0`, rms about `−23.0` (sweep 0.1). A tenth or two off is fine.
4. Open `build/t4.png` (Read tool can view it): numbers sit above and below each bar, white above, accent
   below; not clipped; not touching the details line, the waveform's `0` label, or the footer hint; L and R
   numbers do not touch each other.
5. `--check build/test-audio/T2.wav build/t2.png` (mono): one pair of numbers, over and under the single bar at
   x W − 62. Check 21's waveform/meter-scale labels are unchanged from before.
6. `--check` on a short/silent part if handy: silence shows `−∞`, not `-inf` or `nan`.
7. Also open `build/t4-zoom.png`: readouts identical to the 1× PNG (zoom must not change them).

## Notes / gotchas

- Swift 5.3.2 / macOS 11.1 SDK: avoid newer Swift features (no `if let x {` shorthand, no regex literals).
- Use `.controlAccentColor` and `.white` exactly as the bar does; `drawContents` already runs inside
  `performAsCurrentDrawingAppearance`, so system colours resolve dark.
- Don't change `plot`, `meterBars`, `meterScale`, or any existing constant: check 21's label positions depend on
  them.
