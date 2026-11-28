# Plan: Up and Down arrows zoom; sensitivity moves to − and +

## Request

"change the zoom in and zoom out to be up and down arrows"

## Decision (made so the builder needs no answers)

Up and Down currently change spectrogram sensitivity (the floor). The two features **swap keys**:

| Key | Before | After |
| --- | --- | --- |
| Up (126) | More sensitive (floor −10 dB) | **Zoom in ×2** (same anchor rules as today's `=`) |
| Down (125) | Less sensitive (floor +10 dB) | **Zoom out ×2** |
| `=` / `+` (24), keypad `+` (69) | Zoom in ×2 | **More sensitive** (floor −10 dB, min −140) |
| `-` (27), keypad `−` (78) | Zoom out ×2 | **Less sensitive** (floor +10 dB, max −80) |
| `0` (29) | Back to 1× | unchanged |

Sensitivity is kept, not dropped: `+` = more sensitive mirrors Up = more sensitive before. Zoom keys still leave
follow as it is (no `follow = true`), exactly as the old zoom keys did. Nothing else changes (pinch, Command-scroll,
scroll pan, Left/Right, Space, L, Esc).

## Files to change

### 1. `Sources/GlanceView.swift` — `keyDown(with:)` (around line 501)

Replace the zoom/floor cases with:

```swift
case 126: zoomFromKey(to: timeWindow.zoom * 2)       // Up
case 125: zoomFromKey(to: timeWindow.zoom / 2)       // Down
case 29: zoomFromKey(to: 1)                          // 0
case 24, 69: changeFloor(by: -10)                    // = and keypad +: more sensitive
case 27, 78: changeFloor(by: 10)                     // - and keypad -: less sensitive
```

Remove the old `case 126: changeFloor(by: -10)` / `case 125: changeFloor(by: 10)` and the old 24/69/27/78 zoom cases
(Swift rejects duplicate case values, so they must go).

### 2. `Sources/GlanceView.swift` — `drawFooter` hint (around lines 486–496)

Current:

```swift
let keys = "Space: play    ← →: skip 5 s    ↑ ↓: sensitivity (\u{2212}\(Int(-floorDB)) dB)"
    + "    L: \(other)"
for hint in [keys + "    \u{2212} +: zoom    Esc: close", keys + "    Esc: close"] {
```

New (keep the same structure: a long hint and a shorter fallback that drops the zoom part):

```swift
let keys = "Space: play    ← →: skip 5 s    \u{2212} +: sensitivity (\u{2212}\(Int(-floorDB)) dB)"
    + "    L: \(other)"
for hint in [keys + "    ↑ ↓: zoom    Esc: close", keys + "    Esc: close"] {
```

Resulting long hint at the default floor, log scale:

```
Space: play    ← →: skip 5 s    − +: sensitivity (−120 dB)    L: linear    ↑ ↓: zoom    Esc: close
```

Shorter: `Space: play    ← →: skip 5 s    − +: sensitivity (−120 dB)    L: linear    Esc: close`

(Same widths as before to within a glyph, so the fit rule is unaffected.)

### 3. `README.md` — Keys table (lines ~27–39) and the paragraph after

- Row `Up, Down | Spectrogram more or less sensitive (floor -140 to -80 dB)` → `Up, Down | Zoom in or out ×2, around the playhead`
- Row `= or +, − | Zoom in or out ×2, around the playhead` → `= or +, − | Spectrogram more or less sensitive (floor -140 to -80 dB)`
- Keep the row order sensible: put the Up/Down zoom row next to `0 | Zoom back to 1×`, and the `= or +, −` sensitivity row where Up/Down used to be.
- Paragraph: "Scrolling stops the following until you press Space or an arrow, or click." → "…until you press Space, Left or Right, or click." (Up/Down never turned follow on; now they are zoom keys, which leave follow alone.)

### 4. `product-spec.md`

- Header status line (line 5): bump to v12, e.g. append "v12 moves zoom to Up and Down and sensitivity to − and +." and set "Status: v12, 2026-11-28."
- Version table: add row after v11: `| v12 | Up and Down zoom; − and + change sensitivity (swapped with v11's keys). |`
- Input table (lines ~157–163): rewrite these rows:
  - `| Up (126) | Zoom in ×2, around the playhead if it is visible, else around the middle of the window |`
  - `| Down (125) | Zoom out ×2, around the same point |`
  - `| \`=\` / \`+\` (24), keypad \`+\` (69) | More sensitive: lower the spectrogram floor by 10 dB, to no less than −140 |`
  - `| \`-\` (27), keypad \`−\` (78) | Less sensitive: raise the floor by 10 dB, to no more than −80 |`
  - `0 (29)` row unchanged.
- Follow paragraph (~line 168): "Zoom keys and pinch leave it as it is." stays true — leave it.
- Section 6.7 hint code blocks (~lines 425 and 431): replace with the two hint strings above.
- Hand check row 15 (~line 569): "Up and Down change the picture." → "− and + change the picture."
- Hand check row 20 (~line 574): "`=` three times while playing … `-` zooms out and `0` returns to 1×." → "Up three times while playing … Down zooms out and `0` returns to 1×."
- Grep the file for any other `↑ ↓`, `Up (126)`, `Down (125)`, "sensitivity" or "`=`" references and make them agree.

### Not touched

`Sources/Checks.swift` calls `setZoom` directly (not keys) — no change. `Sources/Zoom.swift` — no change.

## Verify

1. `./build.sh` (or `ARCHS=arm64 ./build.sh` / `ARCHS=x86_64 ./build.sh` matching this Mac) exits 0. It compiles,
   signs, and runs `--check` (which still writes the normal and `-zoom.png` panels).
2. Open `build/work/check-<arch>.png` and confirm the footer hint reads
   `… − +: sensitivity (−120 dB)    L: linear    ↑ ↓: zoom    Esc: close` (at 720 wide the long hint should fit; if
   only the shorter one shows, that is also acceptable — it must contain `− +: sensitivity`).
3. `grep -n "case 12[56]\|case 24\|case 27" Sources/GlanceView.swift` shows Up/Down → `zoomFromKey`, 24/69 and 27/78 → `changeFloor`.
4. `grep -n "sensitivity\|zoom" README.md product-spec.md` — no remaining statement that Up/Down change sensitivity or that `=`/`-` zoom.
5. Hand check (for Geoff, not automatable): show a file, Up zooms in around the playhead, Down zooms out, `0` resets;
   `+`/`=` makes the spectrogram brighter (floor number in hint drops), `-` darker.
