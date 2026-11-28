# Finer dBFS scales: one for the waveform, one for the meters

adw_id: 52601d4a

## What was asked

> i want a more granular dBFS measurement. one on the waveform and one on the meter

Before this change there was one dBFS scale. Its ticks sat at the waveform's right edge, but its labels (0, −6, −20) were drawn next to the L meter bar, so it read as the meter's scale. The meters had no scale at all.

## What changed

The panel now has two separate dBFS scales.

- **Waveform scale** (`drawWaveformScale`): 14 marks instead of 5, from 0 to −40 dBFS (0, −1, −2, −3, −4, −6, −8, −10, −12, −15, −18, −24, −30, −40). Labels sit beside the waveform rows, not beside the meters. Each mark is placed where the waveform's linear amplitude reaches it, so 0 dBFS is the row's edge and −6 dBFS is about half way to the middle. Labels are chosen by a priority list and two passes (top halves first, then bottom halves) so none crowd each other.
- **Waveform guide lines** (`drawWaveformGuides`): a faint white line at each labelled level except 0. They are drawn before the waveform bars, so they only show on the black backing.
- **Meter scale** (`drawMeterScale`): a new 0 to −60 dBFS scale between the L and R meter bars. Ticks every 1 dB, longer ones every 3 and 6 dB, labels every 6 dB. With one lane, ticks appear only on the left edge of the strip.

To make room, the plot area is 20 pt narrower (width W − 108, was W − 88). The meter bars moved: L is at x W − 62 (was W − 42), R stays at W − 27. The old `dBStripX` is replaced by `meterScale`, a 24 pt strip at x W − 51.

## Files

- `Sources/GlanceView.swift`: all code changes. `Layout` gets the new plot width, bar positions and `meterScale`. `Colour` gets `guide`. `drawDBScale` is replaced by the waveform helpers (`waveformPosition`, `waveformLineY`, `waveformScaleLabels`, `drawWaveformGuides`, `drawWaveformScale`) and `drawMeterScale`. `drawContents()` computes the labels once and calls the new functions in the new order.
- `product-spec.md`: the spec is updated to v14. It adds a version-table row, new layout rows, the new drawing order, the two scale rules in section 6.8, and check 21.
- `specs/52601d4a_granular-dbfs-scales.md`: the plan this change was built from (new file). It is the design reference for the rules above.

No changes to `Sources/Meter.swift`, the measurement code, colours of the bars, spectrogram or zoom behaviour.

## How to use or verify

The spec gives the checks. Build with `ARCHS=<arch> ./build.sh`, generate test audio, then run `--check` on the test files and open the PNGs:

- T4 (stereo): waveform labels 0 and −6 above the middle, −3 and −12 below. A meter scale labelled 0 to −60 every 6 dB between the bars.
- T2 (mono): waveform labels 0, −6, −12, −3 above and −18, −1, −4, −8 below. The meter scale sits to the right of the single bar.

Expected values for both views are in section 6.8 of `product-spec.md`. Check 21 in that spec is recorded there as "Pass on x86_64 (2026-11-28)". That result comes from the spec, not from anything in this diff, so re-run it before relying on it.

## Notes

- The waveform scale uses a 9 pt minimum gap between label centres across all rows, so with more rows or a shorter panel fewer labels will show. This follows from the rules in section 6.8.
- At 720 × 440 with stereo, each row shows 4 labels and the mono row shows 8.
