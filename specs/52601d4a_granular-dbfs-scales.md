# Plan: Separate, finer dBFS scales for the waveform and the meters

adw_id: 52601d4a

## Request

> i want a more granular dBFS measurement. one on the waveform and one on the meter

## How the request is read

Today there is **one** dBFS scale (`drawDBScale` in `Sources/GlanceView.swift`). Its ticks sit at the waveform's
right edge, but its labels (`0`, `−6`, `−20`; `−12` and `−40` are usually dropped for lack of room) are drawn in a
20 pt strip at x W − 64, right next to the L meter bar. So it reads like the meter's scale, though it is really the
waveform's. The meters (0 to −60 dBFS, linear in dB) have **no** scale.

The request asks for two scales, each finer than today's:

1. **Waveform scale**: more marks, more labels, labels placed next to the waveform (not next to the meters),
   and faint guide lines across the waveform at the labelled levels.
2. **Meter scale**: a new scale between the L and R meter bars (to the right of the bar when there is one lane),
   with a tick every 1 dB, longer ticks every 3 dB and labels every 6 dB from 0 to −60.

Out of scope: numeric readouts, changes to how meter levels are measured (`Sources/Meter.swift` is unchanged),
colours of the bars, waveform or spectrogram, and zoom. Zoom does not change either scale.

## Current code (for orientation)

`Sources/GlanceView.swift`:
- `private struct Layout` (lines 4–41): `plot` is `x 16, y 64, width W − 88, height H − 104`. `meterBars` are at
  x `W − 42` and `W − 27`, 11 wide, full plot height. `dBStripX = W − 64`.
- `drawContents()` (around line 242): backing → per lane `drawWaveform` + `drawSpectrogram` → `drawDBScale` for
  each waveform row → `drawMeter` per bar → position bar → playhead → footer.
- `drawDBScale(beside:layout:)` (around line 447): marks `[0, −6, −12, −20, −40]`, 3 pt ticks at `plot.maxX` on
  both halves, 8 pt labels right-aligned at `dBStripX`, 10 pt minimum label spacing, label top = tick − 10.
- `drawMeter` (around line 467): unchanged by this plan.
- Everything else that uses the layout (seek, pan, zoom at pointer, playhead, position bar) reads `layout.plot`,
  so narrowing the plot needs no other code change.

## Design (final, no need to ask)

All sizes in points, y runs down, W and H are the view's size. `−` in labels is U+2212, as today.

### Layout

| Part | Place |
| --- | --- |
| Plot area | x 16, y 64, **width W − 108**, height H − 104 (each at least 1). So `plot.maxX` = W − 92. |
| Waveform scale | Ticks start at `plot.maxX` and point right. Labels left-aligned in a box x `plot.maxX + 6`, width 20. Beside the waveform rows only. |
| L meter bar | **x W − 62**, width 11, plot top to plot bottom. A single lane uses this position. |
| Meter scale strip | **x W − 51, width 24**, plot top to plot bottom (between the two bars). |
| R meter bar | x W − 27, width 11 (unchanged). Ends at W − 16. |

At 720 × 440: plot width 612 (was 632), `plot.maxX` = 628, waveform labels from 634, L bar 658–669, meter scale
669–693, R bar 693–704.

In `Layout`: change the plot width to `max(1, width - 108)`, change `meterBars` to
`[width - 62, width - 27].prefix(laneCount)`, remove `dBStripX`, and add
`let meterScale: NSRect` = `NSRect(x: width - 51, y: plot.minY, width: 24, height: plot.height)`.

### Waveform scale

Marks, top of the row (0 dBFS) toward the middle:
`0, −1, −2, −3, −4, −6, −8, −10, −12, −15, −18, −24, −30, −40`.

Label priority order (tried in this order):
`0, −6, −12, −3, −18, −24, −30, −1, −2, −4, −8, −10, −15, −40`.

For a row and a mark dB: `reach = 10^(dB ÷ 20) × row.height ÷ 2`. Top-half position `row.midY − reach`,
bottom-half position `row.midY + reach`. (0 dBFS is exactly the row's top or bottom edge. Compute it so; do
not let floating point put it a hair outside the row.)

**Labels** are placed once per draw, across all waveform rows together, with one shared list of placed label
centres:
1. Pass 1, top halves: for each row, top to bottom, for each mark in priority order: its centre is the top-half
   position. Place it if the centre is in `row.minY − 0.5 ... row.midY − 5` and at least 9 from every label
   centre placed so far (any row, any half).
2. Pass 2, bottom halves: for each row, top to bottom, for each mark in priority order **not already labelled
   in that row's top half**: its centre is the bottom-half position. Place it if the centre is in
   `row.midY + 5 ... row.maxY + 0.5` and at least 9 from every placed centre.

So the top half carries the main marks and the bottom half the in-between ones; the waveform is symmetric, so a
label on either half names the same |amplitude|. Expected results (from a simulation of these rules):

| View | Row height | Top-half labels | Bottom-half labels |
| --- | --- | --- | --- |
| 720 × 440 stereo (each row) | 52 | 0, −6 | −12, −3 |
| 720 × 440 mono | 108 | 0, −6, −12, −3 | −18, −1, −4, −8 |

(Today: 0, −6, −20 on the top half only.)

Label drawing: 8 pt system font, `secondaryLabelColor`, **left-aligned**, `byClipping`, in the rect
`x plot.maxX + 6, y centre − 5, width 20, height 10`.

**Ticks**, for each row, on each half, 1 tall, `secondaryLabelColor`, at x `plot.maxX`, y =
`min(position.rounded(), row.maxY − 1)` (as today):
- A labelled mark (labelled on either half) gets a **4 wide** tick on **both** halves, always.
- Any other mark gets a **2 wide** tick on both halves, but on each half only if its position is at least 2 from
  the middle and at least 2 from every tick already drawn on that half (labelled ticks first, then the rest in
  mark order).

**Guide lines** on the waveform: for each labelled mark other than 0, a 1 tall line across the full row width
(`row.minX` to `row.maxX`) at the same y as its ticks, on both halves, colour white at alpha 0.10
(`Colour.guide`). They are drawn **after the black backing and before the waveform bars**, so the bars cover
them and they show only on the black.

### Meter scale

`perDB = meterScale.height ÷ 60`. For n = 0 … 60 (dB = −n): `y = meterScale.minY + n × perDB`, drawn at
`min(y.rounded(), meterScale.maxY − 1)`, 1 tall, `secondaryLabelColor`.

| n | Tick width |
| --- | --- |
| multiple of 6 | 4 |
| other multiple of 3 | 3 |
| anything else | 2, and only when `perDB ≥ 3` (at 440 tall perDB is 5.6, so they are drawn) |

Each tick is drawn from the strip's left edge pointing right (beside the L bar) and, **only when there are two
lanes**, also from the strip's right edge pointing left (beside the R bar).

Labels: n = 0, 6, 12, …, 60 (`0`, `−6`, … `−60`), 8 pt system font, `secondaryLabelColor`, **centred**
horizontally in the strip, `byClipping`, rect `x meterScale.minX, y = y − 5, width 24, height 10` (so each
label is centred on its tick; `0` straddles the top of the bars and `−60` the bottom). Going down, a label whose
centre is less than 10 below the last placed label is left out (never happens at sizes ≥ 300 tall, but keep the
rule).

Meter bars, RMS fill and peak tick: unchanged.

### Drawing order

Surround, header, waveform backing, **waveform guide lines**, then for each lane its waveform and spectrogram,
then the waveform scale (ticks and labels), the meters, the meter scale, then the position bar (zoomed only),
the playhead, the footer.

## Changes

### 1. `Sources/GlanceView.swift`

a. `Layout`: as in "Layout" above (plot width 108, bar x positions, `meterScale`, drop `dBStripX`).

b. `Colour`: add `static let guide = NSColor(white: 1, alpha: 0.10)`.

c. Replace `drawDBScale(beside:layout:)` with:
   - a pure helper that works out the waveform labels, e.g.
     `private func waveformScaleLabels(rows: [NSRect]) -> [[(dB: Int, top: Bool, centre: CGFloat)]]`
     (one array per row), implementing the two-pass rules, with the mark list and priority list as `private`
     constants (e.g. `private let waveformMarks: [Int]`, `private let waveformLabelOrder: [Int]`);
   - `drawWaveformGuides(rows:labels:)` — the guide lines;
   - `drawWaveformScale(rows:labels:layout:)` — ticks and labels.
   Compute `labels` once in `drawContents()` right after `layout` is made and pass it to both.

d. Add `drawMeterScale(layout:laneCount:)` implementing "Meter scale". Call it after the `drawMeter` loop.

e. In `drawContents()`: draw guides right after the backing fill and before the lane loop; replace the
   `drawDBScale` loop with one `drawWaveformScale` call; add the `drawMeterScale` call.

Keep to Swift 5.3-era features (the README says the code avoids newer Swift; e.g. no `if let x {}` shorthand),
use the existing `fill` and `attributes` helpers, and no new files.

### 2. `product-spec.md`

- **Status line (line 5):** `v14, 2026-11-28`, append `v14 splits the dBFS scale into a finer waveform scale and a new meter scale.`
- **Version table:** add `| v14 | Finer dBFS scale beside the waveform, with guide lines. A 0 to −60 dBFS scale between the meters. |`
- **Section 6 colour table:** change the `dBFS labels and ticks` row to `dBFS labels and ticks, waveform and
  meter scales` → `secondaryLabelColor`; add a row `Waveform guide lines` → `White at 10%`.
- **6.1 Layout:** plot area width `W − 108`; replace "Its right edge is 8 left of the meter column." with the
  new positions; replace the `Meter column` row with the L bar / meter scale / R bar positions and the waveform
  scale position from the "Layout" table above.
- **Drawing order paragraph (line 336):** update to the order above.
- **6.8:** rename to "Meters and dBFS scales". Replace the "dBFS scale, beside each lane's waveform row" bullets
  with the waveform scale rules (marks, priority, two passes, ticks, guide lines) and add a "Meter scale" part
  with the meter scale rules. Keep the meter bullets as they are.
- **6.9:** "At 1× the panel looks as it did in v10." → "At 1× the panel looks as it does unzoomed (v14 layout)."
  (or equivalent).
- **Section 10:** criterion 18's wording "the dBFS labels sit beside the waveform rows" → "the waveform dBFS
  labels sit beside the waveform rows and the meter scale between the bars". Add criterion
  `| 21 | dBFS scales | In the --check PNG of T4 the waveform labels are 0 and −6 on the upper half and −3 and −12 on the lower half of each row, left of the meters, with faint guide lines at those levels. The meter scale between the bars is labelled 0 to −60 every 6 dB. T2 (mono) shows 0, −3, −6, −12 above the middle and −1, −4, −8, −18 below. | Pass/Fail (date) |`
  filled in with the actual result.

Do not edit any file under `specs/` other than this plan's copy.

## Verification

1. Build: `ARCHS=arm64 ./build.sh` (or `ARCHS=x86_64 ./build.sh` on Intel; check `uname -m`). Must exit 0. It
   compiles, signs and runs `--check` on Glass.aiff.
2. Test files: `python3 tests/make_test_audio.py build/test-audio` (they may already be there).
3. Run and check exit status 0 for each:
   - `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T4.wav build/check-t4.png`
   - `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T2.wav build/check-t2.png linear`
   - `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T1.wav build/check-t1.png`
4. Open the PNGs (Read tool; they are 2× pixels) and confirm:
   - T4 (stereo): each waveform row shows labels `0`, `−6` above the middle and `−3`, `−12` below it, left
     aligned just right of the black backing, clearly apart from the L meter bar. Faint lines cross the black at
     those levels; the waveform bars are drawn over them. Small ticks fill in at the right edge.
   - T2 (mono): labels `0`, `−3`, `−6`, `−12` above the middle and `−1`, `−4`, `−8`, `−18` below.
   - Meters: a scale between L and R labelled `0` at the top through `−60` at the bottom every 6 dB, with
     ticks on both sides of the strip. In T2 there is one bar at the L position with the scale to its right and
     ticks only on its left edge. The T4 L meter's RMS fill top is close to the `−9` region (a 0.5 sine is −9 dB
     RMS) and its peak tick close to `−6`.
   - No label overlaps another, the header, the footer or a meter bar. Spectrogram marks and the playhead are as
     before. The `-zoom.png` files show the same scales.
5. Also check a small panel draws sanely: not needed via --check (fixed 720 × 440), so just reason that at the
   minimum size (420 × 300) plot width is 312 and nothing is negative.

## Notes

- Swift 5 / Command Line Tools only. No Xcode. No new dependencies.
- `Sources/Meter.swift`, `Checks.swift` and `PanelController.swift` need no changes.
