# Meter readouts: once a second, bold, amber peak

adw_id: 29af2dc9. Base: a799223 (HEAD ahead, plus working tree).

## What changed and why

The peak and RMS numbers beside each meter updated every frame, which was too fast to read. The peak number was also white, which was hard to see on the grey surround. The request was: update about once a second, make the peak number more visible, and use bold text for both numbers.

Now:

- **Once a second.** The numbers are a function of playback time and change only when playback crosses a whole second. During second `s` (for `s >= 1`) they show the second before it:
  - **Peak:** the highest block peak from `(s−1)·60+1` to `s·60`.
  - **RMS:** the RMS at index `s·60`, the value the bar showed as that second ended.
  - Before 1 s they show the live reading. Indices are clamped to the table.
- **Amber peak.** The peak number uses a new colour, `Colour.peakReadout` (1.00, 0.78, 0.20). The RMS number keeps `controlAccentColor`.
- **Bold.** Both numbers use the 9 pt monospaced-digit font at `.bold` weight instead of `.regular`.

The meter bar, the RMS fill, the white peak tick and the layout boxes are unchanged. The bar still uses the live `reading(table:time:)`. There are no timers or stored state; the one-second behaviour comes only from the new function.

## Files

| File | Change |
|---|---|
| `Sources/Meter.swift` | New `readoutReading(table:time:)`. It returns the once-a-second values and is used only for the numbers. `reading` is untouched. |
| `Sources/GlanceView.swift` | `drawMeterReadout` calls `readoutReading`, uses bold, and draws the peak in `Colour.peakReadout`. Adds the amber colour. |
| `Sources/Checks.swift` | The `--check` meter lines call `readoutReading`, so the printed numbers match the PNG. The line format is unchanged. |
| `product-spec.md` | Bumped to v16. Version table row, colour table, layout rows, readout rule and check 22 updated. |
| `README.md` | Light wording edits to the intro line and the `Meter.swift` file row. |
| `specs/29af2dc9_meter-readout-pacing.md` | New. The plan for this change: request, design, file-by-file steps and verify list. |

## How to use or verify

Build and check, following the steps in the spec:

1. `./build.sh` should exit 0.
2. `python3 tests/make_test_audio.py build/test-audio`
3. `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T4.wav build/t4.png` should exit 0. The `meter` lines at 2.00 s should read about L peak −6.0 / rms −9.0 and R peak −20.0 / rms −23.0.
4. Open `build/t4.png`. Numbers should be bold, peak amber, RMS in the accent colour, and nothing clipped (a full `−20.0` should show).
5. Hand check, if a display is available: play a file. The numbers should step once a second while the bar and peak tick move live, and hold when paused.

The product spec's check 22 records the PNG and printed-number check as passed on x86_64 (v16). The hand check is recorded as not run. This write-up did not re-run the build or the check.
