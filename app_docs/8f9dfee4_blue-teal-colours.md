# Blue and teal spectrogram and waveform colours

## What changed and why

The spectrogram and waveform now use a blue and teal palette instead of the previous magma-style colours (black, purple, magenta, orange, pale yellow) and the system accent plus light grey.

- **Spectrogram:** the colour map runs from near-black navy, through deep blue and blue, to teal, then pale aqua. The first stop stays near black, so silent or missing regions still read as black.
- **Waveform:** unplayed bars are teal. Played bars are a fixed blue, not the system accent colour, so the look does not change with the user's accent setting.
- **Unchanged:** the waveform backing, the grey surround, the playhead, marks, meters, and all text colours.

The request was: "make the spectrogram and waveform be more of a blue and teal hue as the base colors".

## Files

- `Sources/GlanceView.swift`
  - `Colour` enum: added `waveform` (teal) and `waveformPlayed` (blue) constants. Replaced the five `stops` values. The blending code is untouched.
  - `drawWaveform`: removed the local `accent` and fills played bars with `Colour.waveformPlayed` and unplayed bars with `Colour.waveform`.
- `product-spec.md`: bumped the status to v13, added a v13 row to the version table, and updated the waveform colour rows, the section 6.4 bar-colour bullet, and the section 6.5 stops table to match the code.
- `specs/8f9dfee4_blue-teal-colours.md`: the plan for this change, including the design decisions and verification steps. It is not code.

## How to verify

The verification steps are in the "Verification" section of `specs/8f9dfee4_blue-teal-colours.md`. In short:

1. Build the app and run its `--check` mode on the stereo and missing-top-band test files. Both should exit 0 and write PNGs.
2. Open the PNGs and confirm the spectrogram runs navy, blue, teal, pale aqua with no purple, orange, or yellow. Confirm the band above about 21 kHz in the missing-band file is still a near-black strip.
3. Confirm the waveform bars left of the playhead are blue and those to the right are teal, on black.
4. `grep -n "controlAccentColor" Sources/GlanceView.swift` should match only the meter fill in `drawMeter`.
5. Grep `product-spec.md` for the old stop values (`0.71 | 0.21`, `0.98 | 0.55`). They should no longer appear.

Build and check were planned in the spec. This write-up is based on the diff alone and does not record whether they were run.
