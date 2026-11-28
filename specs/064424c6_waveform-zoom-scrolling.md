# Plan: zoom into the waveform and spectrogram, with scrolling playback (v11)

## Request

"i want to be able to zoom in to the waveform + spectrogram and have scrolling playback"

## Outcome

- The waveform and spectrogram rows zoom in together, both in time only. The frequency axis and the amplitude axis stay as they are.
- While zoomed and playing, the view scrolls. The playhead moves to the middle of the plot and stays there while the audio scrolls under it.
- At 1× the panel looks the same as v10. The `--check` PNG at 1× matches the v10 baseline. The waveform may differ by a pixel here and there because it now has more slices.
- `product-spec.md` takes this to v11 and removes "Zooming" from the out-of-scope list. `README.md` lists the new keys.

## Context the builder needs

- Swift app, AppKit only, built by `./build.sh` with Command Line Tools. **The compiler is Swift 5.3.2 with the macOS 11.1 SDK** (see README). Keep to that style:
  - Write `if let x = x`, never `if let x {`.
  - Give closure parameter types explicitly, as the existing code does.
  - Don't use any API newer than macOS 11. For example, `NSView.displayLink` is off-limits, so keep using `Timer`.
  - `build.sh` compiles `Sources/*.swift`, so a new file gets picked up without any build change.
- There are no unit tests. The `--check` mode is the test (product-spec section 7.1), and `build.sh` runs it on every architecture.
- `Sources/`, `README.md`, `build.sh` and `tests/` are **untracked** in git. You can't stash to get a baseline, so step 0 makes one by building first.
- View coordinates are flipped (y runs down). Key handling is in `GlanceView.keyDown` through `event.keyCode`.
- Current limits that force model changes:
  - The waveform is about 4,000 slices (`WaveformBuilder`, `AudioReader.swift:118`).
  - The spectrogram is at most 1,200 columns (`SpectrogramBuilder.init`, `Spectrum.swift`: `min(max(frameCount / 256, 64), 1200)`).
  - At 16× either one would look like mush, so both get a finer resolution.

## Design decisions (fixed, do not re-open)

1. **Zoom state lives in the view.** It is not saved and resets to 1× whenever a new file is shown.
   - Zoom is a continuous factor from 1 to `maxZoom`.
   - `maxZoom = max(1, min(32, frameCount / 1024))`, so at least 1,024 frames are always visible.
   - The visible window is `[start, start + span]` with `span = duration / zoom`. `start` is held between 0 and `duration − span`.
   - A zoom result below 1.0001 snaps to exactly 1.
2. **Waveform resolution:** 128,000 slices instead of 4,000.
   - Frames per slice = ceil(frameCount / 128,000), at least 1. That is 1 MB per lane.
   - The same array draws every zoom level. With the drawing rule below, the 1× result is the v10 rule.
3. **Spectrogram resolution:** two pictures per lane per scale.
   - **Overview:** exactly as now, at most 1,200 columns. It is used only at zoom == 1, so the approved look is unchanged.
   - **Detail:** columns = frameCount ÷ 256 (rounded down), held between 64 and **19,200**. 19,200 is 16 × 1,200, which still gives at least one column per pixel at 32× on the default panel.
   - If the detail count equals the overview count, the detail picture **is** the overview object. Don't build it twice.
   - Each detail picture gets a **max-pooled pyramid**, built on the reader's background thread:
     - Level 0 is the detail picture itself.
     - Level k+1, column j = the per-row max of level-k columns 2j and 2j+1 (just 2j if 2j+1 doesn't exist). It has ceil(columns_k / 2) columns.
     - Stop once a level has 64 columns or fewer.
   - Memory for a long stereo file is about 44 MB in total. That is acceptable.
4. **Drawing while zoomed (zoom > 1):**
   - **Pick the level:** the smallest k with `(columns_k / zoom) ≤ 2 × Int(row.width)`.
   - **Crop:** take that level's visible columns into an RGB image with the colour table. Draw it with a **fractional** source rect, so scrolling moves smoothly between pixels and the columns stay fixed in time (no shimmer).
   - **Cache:** keep the cropped image per lane, keyed by (level, first column, last column). Clear the cache in `rebuildImages()`.
5. **Waveform while zoomed:**
   - Bars are worked out on a fixed grid of columns counted from time 0, so a bar's contents don't change as the view scrolls. They only shift by whole points.
   - At 1× this is exactly the v10 rule `c × slices ÷ columns`.
6. **Scrolling playback ("follow"):**
   - `follow` is on by default.
   - Each redraw, when `follow` is on, zoom > 1, the player is playing and no mouse drag is in progress:
     - If the playhead is outside the window, centre the window on it.
     - Otherwise set `start = max(start, playTime − span/2)`.
     - Then clamp.
   - Effect: the playhead travels right until it reaches the middle, then the audio scrolls under it. Near the end of the file the window stops at the end and the playhead runs to the right edge.
   - A manual pan (scroll gesture) turns `follow` off.
   - These turn it back on: Space, Left/Right, and releasing the mouse after a click or drag. Zoom keys and pinch leave it as it is.
   - Left/Right, and Space when it starts playback, also centre the window on the playhead if the playhead is off-screen, even while paused.
7. **Inputs added:**

   | Input | Does |
   | --- | --- |
   | `=` / `+` (key code 24), keypad `+` (69) | Zoom in ×2. Anchor: the playhead if it is visible, else the middle of the window |
   | `-` (27), keypad `−` (78) | Zoom out ×2, same anchor |
   | `0` (29) | Back to 1× |
   | Pinch (trackpad, `magnify(with:)`) | zoom × (1 + magnification), anchored at the pointer's x |
   | Command + scroll | zoom × exp(scrollingDeltaY × 0.01) on a trackpad (`hasPreciseScrollingDeltas`), × exp(scrollingDeltaY × 0.1) on a mouse wheel; anchored at the pointer's x |
   | Scroll (no Command) | Pan, only when zoom > 1. delta = scrollingDeltaX if \|dx\| ≥ \|dy\|, else scrollingDeltaY; × 10 if not precise. `start −= delta / plot.width × span`. The audio moves with the fingers. Turns follow off. |
   | Click or drag | Seek, now relative to the window: `time = start + span × (x − plot.minX) / plot.width`, held between 0 and duration. The window doesn't move during the drag. Releasing the mouse sets follow on. |

   "Anchored at x" means the time under the pointer (or playhead) stays at the same place on screen after the zoom.
8. **Feedback when zoomed:**
   - **Position bar:**
     - It goes in the 12 pt gap between the waveform area and the spectrogram area: `y = waveformArea.maxY + 6`, height 3, across the full plot width.
     - Track: white at 15% alpha, the whole plot width.
     - Thumb: white at 60% alpha, from `plot.minX + plot.width × start/duration` to `plot.minX + plot.width × (start+span)/duration`, at least 2 wide.
     - Drawn only when zoom > 1. It is not black, so product-spec check 12 still holds.
   - **Footer left:** when zoom > 1, append four spaces and the zoom: `0:02 / 0:08    4×`. Use `String(format: "%.0f×")` when zoom is within 0.05 of a whole number, else `"%.1f×"`.
   - **Footer hint:** try `Space: play    ← →: skip 5 s    ↑ ↓: sensitivity (−120 dB)    L: linear    − +: zoom    Esc: close` first. If that doesn't fit (width + 140 ≥ W), fall back to the exact v10 hint. If that doesn't fit either, draw none.
9. **Redraw timer:** 60 Hz instead of 30 (`PanelController.finishOpening`), so the scroll looks smooth.

## Files to change

### New: `Sources/Zoom.swift`: the window maths and the pyramid helper

```swift
/// The part of the file the plots show. Time only.
struct TimeWindow {
    let duration: Double
    let maxZoom: Double
    private(set) var zoom: Double = 1
    private(set) var start: Double = 0
    var span: Double { return duration / zoom }

    init(duration: Double, frameCount: Int)           // maxZoom as in decision 1
    func fraction(of time: Double) -> Double          // (time - start) / span
    func time(atFraction f: Double) -> Double         // start + span * f
    func contains(_ time: Double) -> Bool             // start <= time <= start + span
    mutating func setZoom(_ z: Double, anchorTime: Double, anchorFraction: Double)
        // zoom = clamp(z, 1, maxZoom), snap < 1.0001 to 1; start = anchorTime - anchorFraction * span; clamp
    mutating func pan(bySeconds s: Double)            // start += s; clamp
    mutating func centre(on time: Double)             // start = time - span / 2; clamp
    mutating func follow(playTime: Double)            // decision 6 rule (caller checks playing/dragging/follow/zoom)
    private mutating func clampStart()                // start = min(max(start, 0), max(0, duration - span))
}
```

Also put this here: `func pooledPyramid(_ base: SpectrogramPicture) -> [SpectrogramPicture]`. It returns `[base, level1, level2, ...]` as in decision 3.
- Reuse `SpectrogramPicture(columns:lowestHz:highestHz:)` and fill `levels`.
- Data is row-major (`levels[row * columns + column]`), so pool one row at a time with pointer access. Keep it fast: the first level of a 19,200-column picture is about 2.5 M byte-max operations.

### `Sources/Spectrum.swift`

- `SpectrogramBuilder.init(frameCount:sampleRate:columns:)` takes the column count instead of working it out. Nothing else in the builder changes.
- Add `static func overviewColumns(frameCount: Int) -> Int` (`min(max(frameCount / 256, 64), 1200)`) and `static func detailColumns(frameCount: Int) -> Int` (`min(max(frameCount / 256, 64), 19_200)`).

### `Sources/AudioReader.swift`

- `WaveformBuilder`: change `4000` to `128_000` in both places (`(frameCount + 127_999) / 128_000`). Update the doc comment to "about 128,000 slices".
- `Lane` gets `let zoomPictures: [FrequencyScale: [SpectrogramPicture]]`, the pyramid per scale with index 0 the detail picture. Add it to `init`.
- `LaneBuilder`:
  - Keeps `overview = SpectrogramBuilder(..., columns: overviewColumns)`.
  - Keeps `detail: SpectrogramBuilder?`, made only when `detailColumns != overviewColumns`.
  - Feeds the same mono buffer to both.
  - In `finish()`: `let overviewPictures = overview.finish()`, `let detailPictures = detail?.finish() ?? overviewPictures`, then `zoomPictures[scale] = pooledPyramid(detailPictures[scale]!)` for both scales.
- Measure the read: see Verification step 4. If reading T5 (4 min, stereo) takes more than 1.5 s on this Mac, speed up `RowTable.level`. The fix: compute each bin's byte once per column with vDSP (`vvlog10f` over the 1,024 powers, then scale and clamp), then take the max byte over `first...last`. Keep the scalar blend path for rows with `last <= first`. Only do this if the threshold is crossed, and check the 1× PNGs still match the baseline.

### `Sources/GlanceView.swift`

- **State:**
  - `private var window = TimeWindow(duration: 1, frameCount: 1)`, reset in `showData` to `TimeWindow(duration: data.details.duration, frameCount: data.details.frameCount)`.
  - `private var follow = true` (set true in `showData`).
  - `private var isDragging = false`.
  - `var isPlayingProvider: (() -> Bool)?`.
  - `private var windowImages: [Int: (key: WindowKey, image: NSImage?)]` (or an array per lane), cleared in `rebuildImages()` and `showMessage`.
- **Public for `--check`:** `func setZoom(_ z: Double, centredOn time: Double)` calls `window.setZoom(z, anchorTime: time, anchorFraction: 0.5)`, then `needsDisplay = true`.
- **`drawContents()`:**
  - First apply follow: `if follow && !isDragging && window.zoom > 1 && (isPlayingProvider?() ?? false) { window.follow(playTime: time) }`.
  - Then draw. The drawing order is unchanged; the position bar goes after the spectrograms and before the playhead.
  - Playhead: `x = (plot.minX + plot.width × window.fraction(of: time)).rounded()`. Draw it only when `window.contains(time)`. At 1× this equals v10.
- **`drawWaveform(lane, in: row, time:)`**, the decision 5 algorithm:
  ```
  columns = Int(row.width.rounded(.down)); slices = lane.lows.count
  visibleSlices = Double(slices) / window.zoom        // exactly Double(slices) at 1×
  perColumn = visibleSlices / Double(columns)          // slices per bar
  colTime = window.span / Double(columns)
  g0 = Int((window.start / colTime).rounded(.down))
  ```
  To be exact: `shift = ((Double(g0) * colTime - window.start) / colTime).rounded()` gives a whole number of points, 0 or −1. For `k in 0...columns`:
  - `g = g0 + k`, `x = row.minX + CGFloat(k) + CGFloat(shift)`. Skip the bar if `x < row.minX || x >= row.minX + CGFloat(columns)`.
  - `first = Int((Double(g) * visibleSlices / Double(columns)).rounded(.down))` (multiply before dividing, so 1× is exact integer division), `last = max(first, Int((Double(g + 1) * visibleSlices / Double(columns)).rounded(.down)) - 1)`.
  - Clamp both to `0...slices-1`, and skip if `first > slices - 1`.
  - Played if `g < Int((time / colTime).rounded())`.
  - At 1× (start 0, g0 0, shift 0, k < columns) this is the v10 rule. The extra `k == columns` bar is skipped by the x test.
- **`drawSpectrogram`:**
  - At `window.zoom == 1`, unchanged: the cached overview image is stretched to the row.
  - Otherwise use decision 4:
    ```
    pics = lane.zoomPictures[scale]; choose k; pic = pics[k]
    secPerCol = duration * pow(2, Double(k)) / Double(pics[0].columns)
    c0 = window.start / secPerCol; c1 = (window.start + window.span) / secPerCol
    first = max(0, Int(c0.rounded(.down))); last = min(pic.columns - 1, max(first, Int(c1.rounded(.up)) - 1))
    image = cached or spectrogramImage(pic, table:, firstColumn: first, lastColumn: last)
    image.draw(in: row, from: NSRect(x: c0 - Double(first), y: 0, width: c1 - c0, height: 256),
               operation: .copy, fraction: 1, respectFlipped: true, hints: high interpolation)
    ```
  - The marks and lane name are unchanged.
  - Keep the colour table from `rebuildImages()` in a property (`private var table: [[UInt8]]`) so the crop can use it.
- **`spectrogramImage`:** add `firstColumn`/`lastColumn` parameters (the defaults are the whole picture). Read `levels[row * picture.columns + column]` and write into an image `lastColumn − firstColumn + 1` wide.
- **`drawPositionBar(layout:)`** and the footer changes: decision 8.
- **Input:**
  - `keyDown`: add 24/69, 27/78 and 29 (decision 7).
    - Anchor: `if window.contains(playTime) { anchorTime = playTime; f = window.fraction(of: playTime) } else { anchorTime = window.start + window.span/2; f = 0.5 }`.
    - 123/124: also `follow = true`, then `revealPlayhead(after:)`. The seek goes through `onSeek`, so compute the target time locally, clamp it to the duration, and centre on it if it is not in the window.
    - 49: `follow = true`. If the playhead is not visible, centre on it.
  - `magnify(with:)`: `setZoom(window.zoom * (1 + Double(event.magnification)), anchor at pointer)`.
  - `scrollWheel(with:)`: decision 7. Call `super.scrollWheel` when there is no data.
  - The pointer anchor is `f = clamp((x − plot.minX) / plot.width, 0, 1)` and `anchorTime = window.time(atFraction: f)`.
  - `mouseDown`: `isDragging = true`, then seek. `mouseDragged`: seek. Add `mouseUp`: `isDragging = false; follow = true; needsDisplay = true`.
  - `seek(to:)`: use the window mapping from decision 7.
- Update the class doc and comments where they mention whole-file mapping.

### `Sources/PanelController.swift`

- Set `view.isPlayingProvider = { [weak self] in self?.player?.isPlaying ?? false }` in `preparedView()`.
- Timer: `1.0 / 60`.

### `Sources/Checks.swift`

- Time the read with `Date()` before and after `AudioReader.read`. Print `read: <details>, <N> lane(s), <ms> ms`.
- The per-lane line adds the detail size after the overview size: `log 1200x256, detail 19200x256 (6 levels), ...` (use `lane.zoomPictures[scale]`).
- After writing the first PNG, call `view.setZoom(8, centredOn: data.details.duration / 3)`. Draw a second bitmap the same way and write it to `<png without extension>-zoom.png` (`(png as NSString).deletingPathExtension + "-zoom.png"`). Print `draw: <path> (zoom <z>×)` with the zoom actually used (it may be less than 8 for very short files).
- A failure writing this PNG returns 1, like the first.
- The exit conditions are otherwise unchanged.

### `tests/make_test_audio.py`

- Add **T5**: T1's frames repeated 30 times (4:00, 44.1 kHz, 16-bit, stereo), written as `T5.wav`.
- Repeat the encoded bytes rather than the floats, so it stays fast. Factor a small `encode(...)` out of `write_wav`, or have `write_wav` take `repeat=1`.
- Update the docstring and the final print to T1–T5.

### `product-spec.md` → v11

- Status line: v11, 2026-11-28, "v11 adds zoom and scrolling playback; not yet built." Add a version row: `| v11 | Zoom in time on the waveform and spectrogram together, with scrolling playback. |`.
- Section 3, out of scope: change to "Selections, editing." (remove "Zooming").
- Section 4.5:
  - Input table: add the rows from decision 7.
  - Change the Click/drag formula to the window form.
  - Add a paragraph on follow (decision 6).
  - Zoom is not saved.
- Section 4.6, step 4: 60 times a second.
- Section 5.3: 128,000 instead of 4,000.
- Section 5.4: an overview row (as now) and a detail row (held between 64 and 19,200; the same picture when equal), plus the pyramid paragraph (decision 3).
- Add **6.9 Zoom and scrolling**: decisions 1, 4, 5, 6 and 8 in the spec's plain style. Update 6.4 (bars on the time grid, played rule), 6.5 (overview at 1×, pyramid level otherwise), and 6.7 (playhead x through the window, drawn only when inside, the hint and its fallback, the footer zoom).
- Section 7.1: the read time in step 2, the detail size in step 3, and the second PNG in step 5.
- Section 8: add the `Sources/Zoom.swift` row.
- Section 10 checks:
  - Add **19 Zoom PNG**: T1's `-zoom.png` shows only the 100 Hz tone in both lanes, the playhead in the middle, and the position bar thumb about 1/8 wide near 1/3 of the way across.
  - Add **20 Hand: zoom and scroll**: keys, pinch, Command-scroll, pan, follow and the click-to-seek mapping while zoomed. Mark it "Not run (v11)".
  - Add T5 to the test-file table.

### `README.md`

- Keys table: add `= / +` and `−` (zoom in/out ×2, around the playhead), `0` (zoom back to 1×), pinch or Command-scroll (zoom at the pointer), and scroll (pan when zoomed).
- Add a sentence that the view follows the playhead while zoomed and playing, and that scrolling stops following until Space, an arrow or a click.
- Command-line modes: mention the `-zoom.png`.
- Layout table: add `Sources/Zoom.swift | Zoom and scroll window, spectrogram pyramid`.
- Test files: T1–T5.

## Verification

Judge every command by its exit status.

0. **Baseline before editing anything:**
   - Run `./build.sh` (exit 0).
   - Run `python3 tests/make_test_audio.py build/test-audio`.
   - Then `mkdir -p build/baseline`, and for each of T1, T4: `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/T1.wav build/baseline/T1-log.png`, and the same with `linear` → `T1-lin.png`.
1. Make the changes, then `./build.sh`: it must exit 0. It runs `--check` on Glass.aiff (about 0.6 s, so the max zoom will be about 25 and the zoom PNG uses 8×).
2. Run `python3 tests/make_test_audio.py build/test-audio`. It must exit 0 and write T5.wav, a 4:00 stereo file.
3. For T1–T5, run `--check` in both scales into `build/v11/`. Each must exit 0, and each writes a `-zoom.png` as well.
4. **Read time:** note the `ms` on the T5 `read:` line. If it is above 1,500 ms, do the `RowTable.level` speed-up (AudioReader section above) and re-run steps 1 and 3. Report the before and after numbers.
5. **Look at the PNGs** (open them with the Read tool):
   - At 1×, `build/v11/T1-log.png` against `build/baseline/T1-log.png`, and the same for T4: the same picture. The waveform may differ by a pixel at most.
   - `T1-log-zoom.png`: about 1 s centred on 2.67 s, so only the 100 Hz tone. The playhead is in the middle, the position bar sits between the waveform and spectrogram, and the footer shows `8×`. The zoomed spectrogram must be sharp, not a few smeared columns.
   - `T5-log-zoom.png`: crisp, with the T1 pattern visible at 30 s per screen.
   - `T4-lin-zoom.png`: the faint 21 kHz line is still visible in L.
6. Write down for Geoff the hand checks he can do (product-spec check 20). You can't drive the GUI. List what to try:
   - On T5, `=` three times while playing: the audio scrolls and the playhead sits in the middle.
   - A two-finger swipe pans and stops the follow. Space brings it back.
   - Pinch zooms at the pointer.
   - Clicking while zoomed seeks to the time under the pointer.
   - `0` returns to 1×.
   - Near the end of the file the playhead runs to the right edge.

## Out of scope

- Zooming the frequency or amplitude axes.
- Saving the zoom between files.
- Auto-scrolling during a drag at the edges.
- Selections, loops, editing.
