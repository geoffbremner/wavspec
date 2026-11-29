# Plan: integrated loudness (LUFS) and loudness range (LRA) box

adw_id: 83d22a60

## Request

> Get Integrated BS.1770-2/3/4 loudness in LUFS and loudness range (LRA) measurements in a small window view next to spectrogram and waveform

## Design (decided, do not re-open)

- **What is measured:** two numbers for the **whole file**, worked out once during the existing single read (`AudioReader.read`). They are not live with the playhead.
  - **Integrated loudness** in LUFS, to ITU-R BS.1770-4: K-weighting, 400 ms blocks with 75 % overlap, absolute gate −70 LUFS, relative gate −10 LU. For mono and stereo, BS.1770-2, -3 and -4 give the same result; -3 and -4 changed only multichannel details. So one measurement covers all three, and the box is not split by version.
  - **Loudness range** (LRA) in LU, to EBU Tech 3342: 3 s short-term blocks every 100 ms (10 Hz), absolute gate −70 LUFS, relative gate −20 LU, LRA = 95th percentile − 10th percentile of the gated short-term loudness.
- **Measured over the file's real channels**, not over the lanes. Lanes average the channels to mono, which would be wrong for loudness. A stereo file is L + R, each with weight 1.0. A mono file is one channel with weight 1.0 (BS.1770's single-channel rule; it gets no +3 dB dual-mono adjustment).
- **Channel weights:** 1 or 2 channels: all 1.0. 5 channels: `[1, 1, 1, 1.41, 1.41]` (L R C Ls Rs). 6 channels: `[1, 1, 1, 0, 1.41, 1.41]` (WAV / SMPTE order L R C LFE Ls Rs; LFE left out). Any other count: all 1.0. The channel order is assumed, not read from the file. This goes in spec section 11 as a known limit.
- **Where it shows:** a small boxed "window" inside the panel, to the right of the meters. That puts it beside the waveform and spectrogram, at the top of the plot area. To make room, **the plot and everything right of it move left by 76 pt**: plot width `W − 108` becomes `W − 184`. The meters, meter scale, readouts and waveform scale keep their positions relative to each other. It is not a separate `NSWindow`. Being part of `GlanceView` means `--check` draws it into the PNG and it can be verified without a person.
- **Look:** a dark grey rounded box, never black (spec rule: black only inside plots), with a small caps-style title and two labelled values:

  ```
  ┌────────┐
  │LOUDNESS│   8 pt semibold, secondaryLabelColor
  │Integrated   8 pt, secondaryLabelColor
  │ −23.0  │   13 pt bold, monospaced digits, labelColor
  │  LUFS  │   8 pt, secondaryLabelColor
  │ Range  │   8 pt, secondaryLabelColor
  │  10.0  │   13 pt bold, monospaced digits, labelColor
  │   LU   │   8 pt, secondaryLabelColor
  └────────┘
  ```
- **Text rules:**
  - Integrated: `readoutText(value)` (one decimal, U+2212 minus, `+` above 0, `0.0` when it rounds to zero, `−∞` for −∞). Shows `—` (U+2014) when the file is shorter than one 400 ms block. Shows `−∞` when every block is gated out (silence or below −70).
  - Range: `String(format: "%.1f", value)`. Shows `—` when the file is shorter than one 3 s block. Shows `0.0` when no short-term block passes the gates.

## Algorithm (exact, so results match reference tools)

### K-weighting coefficients, any sample rate `fs` (libebur128's derivation)

At 48 kHz this gives exactly the BS.1770 table. Checked during planning: shelf `b = 1.53512485958697, −2.69169618940638, 1.19839281085285`, `a1 = −1.69065929318241, a2 = 0.73248077421585`; high-pass `a1 = −1.99004745483398, a2 = 0.99007225036621`.

```
// Stage 1: high shelf
f0 = 1681.974450955533; G = 3.999843853973347; Q = 0.7071752369554196
K  = tan(π·f0/fs); Vh = 10^(G/20); Vb = Vh^0.4996667741545416
a0 = 1 + K/Q + K²
b0 = (Vh + Vb·K/Q + K²)/a0;  b1 = 2(K² − Vh)/a0;  b2 = (Vh − Vb·K/Q + K²)/a0
a1 = 2(K² − 1)/a0;           a2 = (1 − K/Q + K²)/a0

// Stage 2: RLB high-pass
f0 = 38.13547087602444; Q = 0.5003270373238773
K  = tan(π·f0/fs); d = 1 + K/Q + K²
b0 = 1; b1 = −2; b2 = 1;  a1 = 2(K² − 1)/d;  a2 = (1 − K/Q + K²)/d
```

Apply both stages per channel in **Double**, direct form II transposed (`y = b0·x + s1; s1 = b1·x − a1·y + s2; s2 = b2·x − a2·y`). The filter state carries across chunks.

### 100 ms segments

- Segment `k` covers file frames `[floor(k·fs/10), floor((k+1)·fs/10))`.
- For each segment store `energy[k] = Σ_channels weight_c · Σ_samples y_c²` (the K-weighted output) and `frames[k]` = its frame count.
- Only **complete** segments are kept. Once a segment's end would be past `frameCount`, stop: the leftover frames count for nothing. If the read ends early (compressed files), use the segments completed so far.

### Blocks

- Block power for `m` segments starting at `j`: `p = Σ energy[j..<j+m] / Σ frames[j..<j+m]`. Blocks exist only for `j = 0 ... count − m`.
- `L(p) = −0.691 + 10·log10(p)`, which is −∞ for p = 0.

**Integrated** (m = 4, so 400 ms every 100 ms):
1. Fewer than 4 segments: `nil`.
2. `A` = blocks with `L(p) > −70`. If `A` is empty: `−∞`.
3. `rel = L(mean of p over A) − 10`. `B` = blocks in `A` with `L(p) > rel`. `B` is never empty, because the loudest block is above the mean.
4. Integrated = `L(mean of p over B)`.

**Range** (m = 30, so 3 s every 100 ms):
1. Fewer than 30 segments: `nil`.
2. `A` = short-term blocks with `L(p) > −70`. If empty: `0`.
3. `rel = L(mean of p over A) − 20`. `v` = `L(p)` for blocks in `A` with `L(p) > rel`, sorted ascending. If empty: `0`.
4. With `n = v.count`, `lo = v[Int(Double(n − 1) · 0.10 + 0.5)]` and `hi = v[Int(Double(n − 1) · 0.95 + 0.5)]`. Range = `hi − lo`.

All means are plain arithmetic means of block powers, with no weighting by frames.

### Performance notes

- The inner loop runs per sample, per channel. Keep the filter state in local `Double` variables inside a `withUnsafe…` loop, with no allocation per sample, and write it back afterwards. Skip filtering entirely for channels with weight 0 (LFE).
- After each `append`, flush any filter state with `abs < 1e-25` to 0. This avoids slow denormals on x86_64 during silence.
- Expected cost: well under 150 ms extra on T5 (4 min stereo). Compare the `read: … ms` figure for T5 before and after, and report both.

## Files and changes

### 1. New `Sources/Loudness.swift`

`build.sh` compiles `Sources/*.swift`, so the new file is picked up with no build change. Contents:

```swift
import Foundation

/// Whole-file loudness: integrated loudness to ITU-R BS.1770-4 (the same as -2 and -3 for mono and
/// stereo) and loudness range to EBU Tech 3342.
struct Loudness {
    /// LUFS. nil when the file is shorter than one 400 ms block; −∞ when every block is gated out.
    let integrated: Double?
    /// LU. nil when the file is shorter than one 3 s block.
    let range: Double?
}

/// Per channel, how much it counts (BS.1770-4). The channel order is assumed, not read from the file.
func loudnessWeights(channelCount: Int) -> [Double]

/// Feeds on every channel of every chunk; keeps one weighted K-weighted energy per complete 100 ms.
final class LoudnessBuilder {
    init(sampleRate: Double, frameCount: Int, weights: [Double])
    func append(_ data: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int)
    func finish() -> Loudness
}

/// "−23.0", "−∞", or "—" when there is no value.
func integratedText(_ lufs: Double?) -> String
/// "10.0", or "—" when there is no value.
func rangeText(_ lu: Double?) -> String
```

- A private `Biquad` struct holds the five coefficients, plus a function that returns the two stages for `fs` (formulas above).
- The segment-walking in `append` follows `MeterBuilder.append`: `while done < count`, `length = min(count − done, segmentEnd − position)`, filter and accumulate that span for each weighted channel, advance, and close the segment when `position == segmentEnd`. When `segmentEnd > frameCount`, break and ignore the rest.
- `integratedText` uses `readoutText` from `Meter.swift`. Both text functions return `"\u{2014}"` for nil.
- Code style: match the codebase. It targets Swift 5.3-era syntax: explicit closure parameter types as elsewhere, no `if let x {` shorthand, no newer language features. One doc comment per declaration, in the existing plain style.

### 2. `Sources/AudioReader.swift`

- `AudioData`: add `let loudness: Loudness`, and add it to `init(url:details:lanes:loudness:)`.
- `AudioReader.read`: before the chunk loop, `let loudness = LoudnessBuilder(sampleRate: sampleRate, frameCount: frameCount, weights: loudnessWeights(channelCount: channelCount))`. Inside the loop, right after the lane builders, `loudness.append(data, count: count)`. Return `AudioData(url:details:lanes:loudness: loudness.finish())`.

### 3. `Sources/GlanceView.swift`

**`Layout`:**
- `plot = NSRect(x: 16, y: 64, width: max(1, width − 184), height: max(1, height − 104))`, so the right edge is at `W − 168`.
- Meter bar x: `[width − 138, width − 103]`, was `[width − 62, width − 27]`.
- `meterScale` x: `width − 127`, was `width − 51`. Width 24, unchanged.
- Peak and RMS readout boxes are derived from the bars, so they move with them. The waveform scale is derived from `plot.maxX`, so it moves too.
- New `let loudnessBox: NSRect` = `NSRect(x: width − 76, y: plot.minY, width: 60, height: min(106, plot.height))`. Its right edge is at `W − 16`, matching the panel's 16 pt margin.

**`Colour`:** add `static let loudnessBox = NSColor(white: 0.20, alpha: 1)`. It is darker than the 0.27 surround and is not black.

**New `drawLoudness(_ loudness: Loudness, in box: NSRect)`:**
- Fill `NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5)` with `Colour.loudnessBox`.
- Lines, each in a rect `x: box.minX + 2, width: box.width − 4`, centred and clipped (`lineBreak: .byClipping`). Offsets are from `box.minY`:

  | y offset | height | text | font | colour |
  | --- | --- | --- | --- | --- |
  | 6 | 10 | `LOUDNESS` | `systemFont(ofSize: 8, weight: .semibold)` | `.secondaryLabelColor` |
  | 22 | 10 | `Integrated` | `systemFont(ofSize: 8)` | `.secondaryLabelColor` |
  | 33 | 16 | `integratedText(loudness.integrated)` | `monospacedDigitSystemFont(ofSize: 13, weight: .bold)` | `.labelColor` |
  | 49 | 10 | `LUFS` | `systemFont(ofSize: 8)` | `.secondaryLabelColor` |
  | 65 | 10 | `Range` | `systemFont(ofSize: 8)` | `.secondaryLabelColor` |
  | 76 | 16 | `rangeText(loudness.range)` | `monospacedDigitSystemFont(ofSize: 13, weight: .bold)` | `.labelColor` |
  | 92 | 10 | `LU` | `systemFont(ofSize: 8)` | `.secondaryLabelColor` |

- Clip drawing to the box (`NSGraphicsContext.saveGraphicsState()`, `NSBezierPath(rect: box).addClip()`, then restore), so a short plot cannot spill text below it. The minimum panel height of 300 gives a plot height of 196, so in practice it always fits.
- Use the existing `attributes(font:colour:alignment:lineBreak:)` helper.

**`drawContents`:** call `drawLoudness(data.loudness, in: layout.loudnessBox)` right after `drawMeterScale(...)` and before the position bar. The drawing order is then: … meters with readouts, meter scale, **loudness box**, position bar, playhead, footer.

Nothing else in input handling changes. `seek`, `zoomAtPointer` and `scrollWheel` already use `Layout.plot`, so they follow the new width.

### 4. `Sources/Checks.swift`

After the per-lane `meter …` lines and before loading the player, print one line:

```
loudness: integrated <integratedText> LUFS, range <rangeText> LU
```

For example `loudness: integrated −23.0 LUFS, range 0.0 LU`. It does not affect the exit status.

### 5. `tests/make_test_audio.py`

Add T7 and T8. Each second of a 1 kHz sine is a whole number of cycles at both 48 kHz and 44.1 kHz, so encode one second per level and repeat the bytes. This keeps generation fast.

```python
def write_sine_steps(path, rate, width, steps):
    """Stereo 1 kHz sine, both channels the same, in steps of (dBFS peak, whole seconds)."""
    frames = b""
    for level, seconds in steps:
        amplitude = 10 ** (level / 20)
        second = [amplitude * sine(1000, i / rate) for i in range(rate)]
        frames += encode(width, [second, second]) * seconds
    with wave.open(path, "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(width)
        out.setframerate(rate)
        out.writeframes(frames)
```

- T7: `write_sine_steps(path("T7.wav"), 48000, 3, [(-23, 20)])`. This is EBU Tech 3341 case 1.
- T8: `write_sine_steps(path("T8.wav"), 44100, 3, [(-20, 20), (-30, 20)])`. This is EBU Tech 3342 case 1, at 44.1 kHz on purpose so the coefficient formula is tested off 48 kHz.
- Update the module docstring (`T1-T8`) and the final print line.

Reference values were computed during planning with an independent Python model of the algorithm above:
- T7: integrated **−23.0** (−22.993), range **0.0**.
- T8: integrated **−22.6** (−22.587), range **10.0**.

### 6. `product-spec.md`: v18

- Status line: change `v17` to `v18`, dated 2026-11-29, and append "v18 adds a loudness box with integrated loudness (LUFS) and loudness range (LU)." Add a version-table row: `| v18 | Loudness box right of the meters: integrated loudness (BS.1770-4, LUFS) and loudness range (EBU Tech 3342, LU) for the whole file. The plot is 76 narrower to make room. |`
- Section 2, Decisions: add a row `| Loudness | Integrated loudness (ITU-R BS.1770-4, the same as -2/-3 for mono and stereo) in LUFS and loudness range (EBU Tech 3342) in LU, for the whole file, in a small box right of the meters. |`
- Section 5 intro: mention that each chunk also feeds the loudness measurement, which uses the file's channels, not the lanes.
- New **5.6 Loudness**: the full algorithm from this plan, covering the coefficients, segments, blocks, gates, percentiles, channel weights and nil/−∞ rules, in the spec's plain style.
- Section 6 colour table: add `| Loudness box | Grey, white 0.20, corner radius 5 |`, `| Loudness values | labelColor |` and `| Loudness title, captions and units | secondaryLabelColor |`.
- Section 6.1 layout:
  - Plot area width `W − 184`, right edge `W − 168`.
  - L meter bar x `W − 138`, meter scale x `W − 127`, R meter bar x `W − 103`.
  - New row `| Loudness box | x W − 76, y 64 (top of the plot area), width 60, height 106 (or the plot height, if less). |`
  - Add "the loudness box" to the drawing-order sentence, after the meter scale.
- New **6.10 Loudness box**: the line table and the text rules from this plan.
- Section 7.1 step 3: add the `loudness: …` line.
- Section 8 files: add `| Sources/Loudness.swift | Integrated loudness and loudness range for the whole file, and their text |`. Update the `AudioReader.swift` description to mention loudness.
- Section 10:
  - Add check **24 Loudness**: "`--check` prints `integrated −23.0 LUFS, range 0.0 LU` for T7 (each ±0.1) and `integrated −22.6 LUFS, range 10.0 LU` for T8 (integrated ±0.1, range ±1 per EBU Tech 3342). In the `--check` PNG of T7 the loudness box sits right of the R meter, clear of the meter readouts, showing `LOUDNESS`, `−23.0` `LUFS` and `0.0` `LU`. The box is dark grey, not black." Result: leave as `Not run`, or fill in what the build run showed.
  - Add T7 and T8 to the test-file table, as described in section 5 of this plan.
- Section 11: add a risk saying that for 5 and 6 channels the channel order is assumed (WAV / SMPTE), not read from the file, so a differently ordered surround file is weighted wrongly. Files with 3, 4 or 7+ channels weight every channel 1.0.

### 7. `README.md`

- Intro paragraph: mention the loudness box (integrated LUFS and LRA) alongside the waveform, spectrogram and meters.
- `--check` paragraph: it also prints the loudness line.
- `Test files (T1-T6)` becomes `T1-T8`. Change the same text in the Layout table row for `tests/make_test_audio.py`.
- Layout table: add `| Sources/Loudness.swift | Integrated loudness (BS.1770-4) and loudness range (EBU Tech 3342) for the whole file |`.
- `docs/images/wavspec.png` (1440 × 880, a 2× render of the 720 × 440 panel) will be out of date. Optional: regenerate it with `--check build/test-audio/T1.wav /tmp/hero.png`. Copy it over only if the result is also 1440 × 880; otherwise leave it, and say so in your report.

Do not write `app_docs/`. That is the documenter's job.

## Verification

Judge each command by its exit status.

1. `./build.sh` exits 0. It compiles both architectures, signs the app and runs `--check` on each slice this Mac can run.
2. `python3 tests/make_test_audio.py build/test-audio` exits 0 and writes T1 to T8.
3. `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T7.wav /tmp/t7.png` exits 0, and its output contains `loudness: integrated −23.0 LUFS, range 0.0 LU`. Use a `−22.9` to `−23.1` tolerance if it differs in the last digit.
4. `--check build/test-audio/T8.wav /tmp/t8.png` exits 0. Integrated is −22.5 to −22.7, and range is 9.0 to 11.0 (expect 10.0).
5. `--check` on T1, T2 (mono), T4, T5 and T6 all exit 0 and each prints a loudness line. Record their values in the report. T2 is mono, so it confirms the single-channel path. Record T5's `read: … ms` compared with a build from before the change, if one is handy.
6. `--check /System/Library/Sounds/Glass.aiff /tmp/glass.png` exits 0. Glass is under 3 s, so `range —` is expected.
7. Look at `/tmp/t7.png` and `/tmp/t4.png` (Read tool):
   - The loudness box is right of the R meter, dark grey with rounded corners, and shows the values.
   - The meters, meter scale, readouts and waveform scale sit as before relative to each other, just 76 pt further left.
   - Nothing overlaps: the R peak and RMS readouts are clear of the box, and the footer and details line are untouched.
   - Pass criteria 21, 22 and 23 still look right: T4's waveform labels and meter numbers, and T6's red clip box.
8. Check that `/tmp/t1-zoom.png` (from T1) still meets pass criterion 19.
9. Hand checks for a person, not run here: the box shows in the live panel, and it stays readable at the 420 × 300 minimum size.

## Out of scope

- Momentary and short-term loudness live with the playhead, true peak, and per-lane loudness.
- A separate floating window, or a key to hide the box.
- Reading the channel layout from the file to place surround channels.
