# Peak and RMS readout beside the meters

adw_id: e4159c50

## Request

> i'll want a text readout of the peak and RMS near the dBFS meter.

## What changed

Each lane's meter already showed RMS as a fill and the held peak as a white tick, with no numbers. Each meter now has
two numbers in dBFS, drawn next to its bar:

- **Peak** sits above the bar, in white (the same colour as the peak tick).
- **RMS** sits below the bar, in `controlAccentColor` (the same colour as the RMS fill).

The numbers come from the same `reading(table:time:)` call that draws the bar, so they always match it. They update
with playback and hold still when paused.

Number format, from `readoutText` in `Sources/Meter.swift`: one decimal place, a U+2212 minus sign, `+` above 0 dBFS,
`0.0` for anything that rounds to zero, and `−∞` for silence or anything below −99.95 dBFS.

The plot, the bars, both dBFS scales, the header and the footer are not moved. The readout boxes sit in the existing
gaps above and below the plot.

## Files

| File | What it does now |
|---|---|
| `Sources/Meter.swift` | New `readoutText(_:)`, the number-to-text formatter. |
| `Sources/GlanceView.swift` | `Layout` gains `peakReadouts` and `rmsReadouts`, one 34 × 11 box per bar. New `drawMeterReadout`, called after each `drawMeter`. |
| `Sources/Checks.swift` | `--check` prints one `meter <lane> at <t> s: peak …, rms … dBFS` line per lane, at a third of the duration. Informational only; it does not change the exit status. |
| `product-spec.md` | Now v15. Adds the readout to the layout table, drawing order, meter section, colour table and check 22. |
| `README.md` | Intro and file table mention the readouts and the readout text. |
| `specs/e4159c50_meter-text-readout.md` | The plan this work followed. |

## How to use or verify

1. Build with `./build.sh`. Build as the README describes.
2. Generate test audio: `python3 tests/make_test_audio.py build/test-audio`.
3. Run `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T4.wav build/t4.png`. The output should have
   two `meter` lines. Expected at 1.00 s, from the plan: L peak about −6.0 and RMS about −9.0; R peak about −20.0 and
   RMS about −23.0.
4. Open `build/t4.png`. Numbers should sit above and below each bar, clear of the details line, the waveform's `0`
   label and the footer, and L and R should not touch.
5. Check the mono file `T2.wav` the same way. There should be one pair of numbers, over and under the single bar.
6. Open `build/t4-zoom.png`. The numbers should match the 1× image.

## Notes

- `product-spec.md` check 22 records a result ("PNG and printed numbers: pass on x86_64 (2026-11-28)"). This write-up
  does not confirm that result; the diff only shows the spec text.
- The plan's verification list asks for silence to print `−∞` and not `-inf` or `nan`. The diff shows the formatter
  handles that case, but no run output is included here.
