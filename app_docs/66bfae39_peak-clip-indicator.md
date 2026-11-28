# Clip indicator on the peak readout

adw_id: 66bfae39

## Request

> when clipping happens put a red indicator for a few seconds on the peak reader. don't make it TOO annoying but it should be obvious

## What changed

Each meter lane now shows a red clip indicator behind its peak readout when its signal clips. The indicator is steady, not blinking. It is fully red for 2.5 s after the last clipped block, then fades to nothing over 0.5 s (3 s total). While the red shows, the peak number is white; as the fade runs, the number blends back to its normal amber. The RMS readout and the live bar are unchanged.

**What counts as a clip:** a meter block whose peak is at least 10^(−0.05/20), about 0.99426. That is the level at which the readout would show `0.0` or higher. The threshold sits just below 1.0 because full-scale integer audio can decode to values such as 32767/32768, which a `>= 1.0` test would miss.

**How it behaves:**
- It is computed from the stored per-lane meter table at the playhead, like the bar. There are no timers or stored state.
- It is per lane: L can be red while R is not.
- It holds while paused and follows seeks.
- It tracks the playhead, not the once-a-second readout. It lights as the playhead crosses the clip, even though the peak number may still show the previous second for up to 1 s.
- A new clip during the hold restarts the 3 s.

## Where it lives

| File | Change |
|---|---|
| `Sources/Meter.swift` | Adds `clipLevel`, `clipHoldSeconds`, `clipFadeSeconds` and `clipStrength(table:time:)`, which returns 0 to 1. |
| `Sources/GlanceView.swift` | Adds `Colour.clip` (red, 0.86, 0.16, 0.16). `drawMeterReadout` fills a red rounded box (radius 3) behind the peak box at that strength and blends the peak text from white to amber. |
| `Sources/Checks.swift` | The `meter` line printed by `--check` gains `, clip on` or `, clip off`. It is informational and does not change the exit status. |
| `tests/make_test_audio.py` | Adds T6: 48 kHz, 16-bit, stereo, 4 s. Both channels are a 1 kHz sine at 0.25, except the left is driven to 1.5 from 0.95 s to 1.05 s, so it hard-clips. |
| `product-spec.md` | Version bumped to v17. Adds the v17 row, the colour, the readout rule in section 6.8, the meter line format, and check 23 with T6. |
| `README.md` | Mentions the clip indicator and T1–T6. |
| `specs/66bfae39_peak-clip-indicator.md` | The plan this change followed. |

## How to use and verify

Build the app, then generate the test files:

```
python3 tests/make_test_audio.py build/test-audio
build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T6.wav build/t6.png
```

Expected from `--check` on T6 (drawn at one third of the duration):
- `meter L ... peak 0.0 ..., clip on`
- `meter R ... peak −12.0 ..., clip off`

Open `build/t6.png`: the red box should sit behind the L peak number only, with the number white and readable. Then run `--check` on T4 and expect `clip off` for both lanes, with the numbers unchanged from before.

For a hand check (needs a display), play T6. The L indicator should go red at about 0.95 s, stay for about 3 s including the fade, and hold while paused.

The spec records check 23 as passing on the PNG and printed values (x86_64, 2026-11-28). It records the hand check as not run.

## Notes for the next agent

- The diff does not show the runs behind the check 23 result. That status comes from `product-spec.md` only.
- The spec's expected T6 peak text (`0.0`) and R value (`−12.0`) are the spec's own figures. I did not recompute them.
- `Sources/Checks.swift` only changes the printed line; the exit status is unchanged.
