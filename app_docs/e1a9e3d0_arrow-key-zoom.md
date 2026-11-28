# Up and Down now zoom; − and + now change spectrogram sensitivity

## What changed and why

The Up and Down arrow keys used to change the spectrogram's sensitivity (the dB floor). The zoom keys were `=`/`+` (zoom in) and `-` (zoom out). The request was to make zoom use the arrow keys.

The change swaps the two features between keys, so no function is lost:

| Key | Before | After |
| --- | --- | --- |
| Up (126) | More sensitive (floor −10 dB) | Zoom in ×2, around the playhead |
| Down (125) | Less sensitive (floor +10 dB) | Zoom out ×2 |
| `=` / `+` (24), keypad `+` (69) | Zoom in ×2 | More sensitive (floor −10 dB, min −140) |
| `-` (27), keypad `−` (78) | Zoom out ×2 | Less sensitive (floor +10 dB, max −80) |
| `0` (29) | Back to 1× | Unchanged |

Zoom keys still leave scrolling playback's follow state as it was. Pinch, Command-scroll, scroll pan, Left/Right, Space, L and Esc are unchanged.

## Files that carry it

- `Sources/GlanceView.swift`
  - `keyDown(with:)` (around line 501): the key cases are rewritten as in the table above. The old duplicate cases are removed.
  - `drawFooter` (around lines 484–496): the footer hint now reads `− +: sensitivity (−120 dB)` with `↑ ↓: zoom` in the longer variant. The shorter fallback still drops the zoom part.
- `README.md`: the Keys table rows are swapped, and the follow paragraph now says scrolling stops following until you press Space, Left or Right, or click.
- `product-spec.md`: status bumped to v12, a v12 row added to the version table, the Sensitivity row, the input table, the section 6.7 hint strings and two hand-check rows (15 and 20) updated to match the new keys.
- `specs/e1a9e3d0_arrow-key-zoom.md` (new): the plan the change was built from. It is the source of the decision recorded above.

No other source files were changed in this diff.

## How to use or verify it

- Run `./build.sh` (or `ARCHS=arm64 ./build.sh` / `ARCHS=x86_64 ./build.sh`). It should exit 0 and run `--check`.
- Check the footer in `build/work/check-<arch>.png`. The long hint should read `Space: play    ← →: skip 5 s    − +: sensitivity (−120 dB)    L: linear    ↑ ↓: zoom    Esc: close`, or the shorter form without the zoom part if the window is too narrow.
- `grep -n "case 12[56]\|case 24\|case 27" Sources/GlanceView.swift` should show Up/Down mapped to `zoomFromKey` and `=`/`-` mapped to `changeFloor`.
- Hand check, not automatable: open a file, press Up to zoom in around the playhead, Down to zoom out, and `0` to reset. `+`/`=` should brighten the spectrogram (the floor number in the hint drops) and `-` should darken it.

This diff does not record that any of these checks were run. The hand-check rows in `product-spec.md` are marked "Not run" for the zoom items.
