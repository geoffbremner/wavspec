# Plan: open the panel instantly, load the slow parts later

adw_id: c7f6d7b5 · Request: "the display should load instantly and measurements can be lazy loaded"

## 1. Problem and measurements

Today `PanelController.open` shows "Reading <name>..." and waits for **one full pass** (`AudioReader.read`) that
builds everything: waveform, overview and detail spectrograms with their pyramids, meter tables and loudness. Only
then does the panel show the file and start playing.

Measured on this Mac (i7-8750H, x86_64 build), T5 = 4:00 stereo 44.1 kHz, using a timing harness over the
existing builders:

| Stage | T5.wav | T5 as AAC (.m4a) |
| --- | --- | --- |
| Open `AVAudioFile` (details) | 0 ms | 38 ms |
| Decode all chunks | 128 ms | 390 ms |
| Overview spectrograms (1,200 cols × 2 lanes, both scales) | 71 ms | 72 ms |
| **Detail spectrograms (19,200 cols × 2 lanes)** | **920 ms** | 911 ms |
| Pyramids | 28 ms | 32 ms |
| Meter tables | 14 ms | 17 ms |
| Loudness (BS.1770 filters, scalar) | 144 ms | 142 ms |
| `--check` "read" today | **1226 ms** | **1490 ms** |

The zoom-detail spectrogram and loudness are about 85% of the wait, and neither is needed for the first look.

## 2. Design: three stages

| Stage | Where | What it computes | When the panel shows it |
| --- | --- | --- | --- |
| 0. Open | background, then main | `AVAudioFile` opened → details (duration, rate, channels, bit depth, kind) and lane names | At once (≈0–40 ms): header, details line, footer, empty meters, loudness box with `…`, "Reading..." in the plot. **The player is made and playback starts here.** |
| 1. Display pass | background | One read of the file: waveform slices, **overview** spectrograms (both scales), meter tables | ≈0.2 s (WAV) / ≈0.5 s (AAC) for a 4-min file: waveform, spectrogram, meters, readouts, clip, playhead |
| 2. Deferred pass | background, after stage 1 | A second read of the file: **detail** spectrograms + pooled pyramids (zoom), **loudness** (LUFS, LRA) | ≈1.2–1.5 s later: loudness numbers replace `…`; zoomed views sharpen |

Decisions (settled here; the builder should not revisit them):

- **Meters are in stage 1, not stage 2.** They cost 14 ms, and the meter bar is live with playback. A dead
  meter while audio plays would look broken. "Measurements" that are lazy = loudness (and the zoom detail).
- **Two reads of the file, not one held in memory.** The app never holds the whole file in memory, and that rule
  stays. The second decode (128–390 ms) is off the critical path.
- **Stage 2 starts after stage 1 finishes, in the same background block.** Running them at the same time would
  slow stage 1, which is the stage the user waits for.
- **No progressive left-to-right fill** in stage 1. That would need snapshots shared across threads. Out of scope.
- **Zoomed before stage 2:** the zoomed spectrogram draws a crop of the **overview** picture (softer), then
  switches to the pyramid when it arrives. Nothing else changes about zoom.
- **Stale work is cancelled.** Opening another file, showing a message or closing the panel cancels the running
  passes (checked once per chunk). Results from an old generation are still dropped, as today.
- Unanalysed plots are **never drawn black**, because black means "analysed, nothing there".
- Swift 5.3.2 / macOS 11.1 SDK: no async/await, no `if let x {` shorthand, no newer APIs. Keep the code style
  (explicit closure parameter types in `map` etc., which the old compiler needs in places).

## 3. Code changes

### 3.1 `Sources/AudioReader.swift`

**Model:**

```swift
/// What the panel knows as soon as the file is open: enough for the header, footer, layout and seeking.
struct OpenedFile {
    let url: URL
    let details: AudioDetails
    /// One per lane: "L"/"R" for two channels, else a single nil.
    let laneNames: [String?]
}

final class Lane {            // stage 1. `zoomPictures` REMOVED from here.
    let name: String?
    let lows: [Float]
    let highs: [Float]
    let pictures: [FrequencyScale: SpectrogramPicture]   // overview
    let meter: MeterTable
}

final class AudioData {       // stage 1. `loudness` REMOVED from here.
    let file: OpenedFile      // replaces `url` + `details`; add `var url`/`var details` computed accessors
                              // if that keeps call sites simpler
    let lanes: [Lane]
}

/// Stage 2: what is filled in after the panel is already showing.
final class DeferredData {
    /// Per lane index, per scale, the pyramid zoomed views draw from. Index 0 is the detail picture.
    let zoomPictures: [[FrequencyScale: [SpectrogramPicture]]]
    let loudness: Loudness
}
```

Add `static let cancelled = ReadError(reason: "Cancelled.")` (or a separate `struct ReadCancelled: Error`). Only
the controller sees it, and it drops it without showing anything.

**Cancellation token** (here or in `PanelController.swift`; it must be thread-safe):

```swift
/// Shared between the main thread and a background read. Cancelling makes the read stop at the next chunk.
final class ReadTicket {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}
```

**Lane layout helper:** move the `layout` table out of `read` into
`static func laneLayout(channelCount: Int) -> [(name: String?, channels: [Int])]` (2 → L=[0], R=[1]; else one
unnamed lane with all channels). Stage 0 uses it for `laneNames`. Stages 1 and 2 use it for channel indices.

**Shared lane mixing:** pull the "lane's channels averaged to one" code out of `LaneBuilder.append` into a small
reusable helper, for example `private final class LaneMixer { init(channelIndices:chunk:); func mix(data:count:) -> UnsafePointer<Float> }`,
so both passes produce identical mono input. Keep the exact arithmetic (initialize from channel 0, `vDSP_vadd` the
rest, `vDSP_vsmul` by 1/count). Otherwise the detail pictures change.

**Shared chunk loop:** write one private function that opens the file, loops over 65,536-frame chunks with the
**current error rules unchanged** (first chunk failing throws; a later failure or empty read ends quietly;
`count = min(frameLength, frameCount - position)`; `position == 0` → `ReadError.noAudio`), checks
`ticket.isCancelled` before each chunk (throw cancelled), and calls a body closure with `(data, count, position)`.
For example:
`private static func stream(_ file: OpenedFile, ticket: ReadTicket?, _ body: (UnsafePointer<UnsafeMutablePointer<Float>>, Int, Int) -> Void) throws`.
`ticket` is optional so `--check` can pass nil.

**Entry points** (replace `read(_:)`):

1. `static func open(_ url: URL) throws -> OpenedFile`: opens `AVAudioFile`, keeps the current validation
   (`frameCount <= 0 || sampleRate <= 0 || channelCount <= 0` → `noAudio`), and builds `AudioDetails` exactly as
   `read` does now (bit depth / float flag from `fileFormat`, kind from the extension) plus `laneNames`. It does not
   decode any audio.
2. `static func readDisplay(_ file: OpenedFile, ticket: ReadTicket?) throws -> AudioData`: per lane a
   `DisplayLaneBuilder` (today's `LaneBuilder` minus the detail builder): `WaveformBuilder`, an overview
   `SpectrogramBuilder` with `overviewColumns`, and `MeterBuilder`. No `LoudnessBuilder`. Reopens the file itself.
3. `static func readDeferred(_ data: AudioData, ticket: ReadTicket?) throws -> DeferredData`: reopens the file.
   Per lane, if `detailColumns(frameCount) == overviewColumns(frameCount)` it does **no** spectrogram work and uses
   `lane.pictures` (the stage-1 overview) as the detail picture, as today. Otherwise it builds a detail
   `SpectrogramBuilder` with `detailColumns`. Plus one `LoudnessBuilder` on the file's own channels
   (`loudnessWeights(channelCount:)`), as today. At the end it makes `pooledPyramid` per lane per scale and
   `loudness.finish()`. When no lane needs a detail picture (short files) it still streams, for loudness.

Outputs must be **bit-identical** to today's for every value that `--check` prints and every pixel it draws. The
builders themselves (`SpectrogramBuilder`, `MeterBuilder`, `LoudnessBuilder`, `WaveformBuilder`,
`pooledPyramid`) are not changed.

### 3.2 `Sources/PanelController.swift`

Keep the `generation` counter. Add `private var ticket: ReadTicket?`. In `open`, `showMessage` and `close`, call
`ticket?.cancel()` next to `generation += 1`.

New `open(_ url:)` flow:

```swift
generation += 1; let wanted = generation
ticket?.cancel(); let ticket = ReadTicket(); self.ticket = ticket
stopPlayback(); shownURL = url
preparedView().showMessage("Reading \(url.lastPathComponent)...")   // M4, normally visible for only a few ms
show()
DispatchQueue.global(qos: .userInitiated).async { [weak self] in
    let opened = Result<OpenedFile, Error> { try AudioReader.open(url) }
    DispatchQueue.main.async { self?.finishOpening(opened, wanted: wanted) }        // stage 0
    guard case .success(let file) = opened, !ticket.isCancelled else { return }

    let display = Result<AudioData, Error> { try AudioReader.readDisplay(file, ticket: ticket) }
    DispatchQueue.main.async { self?.finishDisplay(display, wanted: wanted) }       // stage 1
    guard case .success(let data) = display, !ticket.isCancelled else { return }

    let deferred = Result<DeferredData, Error> { try AudioReader.readDeferred(data, ticket: ticket) }
    DispatchQueue.main.async { self?.finishDeferred(deferred, wanted: wanted) }     // stage 2
}
```

(`self` is weak, so capture `ticket` strongly as a local, as above. Do not read `self.generation` off the main
thread.)

- `finishOpening`: return if `generation != wanted`. On success: make the `Player`, `view.showFile(file)`,
  `player.play()`, start the 60 Hz redraw timer (all moved here from today's `finishOpening`). On failure (from
  open or from `Player(url:)`): show M5 `"Can't open <name>.\n<reason>"` in the view, as today.
- `finishDisplay`: return if `generation != wanted`. On success: `view.showData(data)`. On failure (not the
  cancelled error): `stopPlayback()` and show M5. Keep `shownURL`, so Option-Space still toggles closed, which
  matches today's behaviour after a failed read.
- `finishDeferred`: return if `generation != wanted`. On success: `view.showDeferred(deferred)`. On failure:
  do nothing, and the placeholders stay.

### 3.3 `Sources/GlanceView.swift`

State becomes:

```swift
private(set) var message: String?
private(set) var file: OpenedFile?        // stage 0
private(set) var data: AudioData?         // stage 1
private(set) var deferred: DeferredData?  // stage 2
```

- `showMessage(_:)`: clears all three, as `data = nil` does now.
- `showFile(_ file: OpenedFile)`: `message = nil`, set `file`, clear `data` and `deferred`, **create the
  `TimeWindow` here** (`duration`, `frameCount` from details), `follow = true`, `isDragging = false`,
  `rebuildImages()`.
- `showData(_ data: AudioData)`: set `data`, `rebuildImages()`. **Do not reset `timeWindow`**, because the user may
  already have zoomed or seeked in stage 0. (`--check` calls `showFile` first, so it starts at 1× as before.)
- `showDeferred(_ d: DeferredData)`: set `deferred`, `crops = [:]`, `needsDisplay = true`.
- `rebuildImages()`: unchanged in effect; it uses `data?.lanes`.

Everywhere that takes the lane count or duration for **layout or input** (`zoomAtPointer`, `scrollWheel`, `seek`,
`drawContents`'s `Layout`) uses `file` (`file.laneNames.count`, `file.details.duration`), not `data`. So click/drag
seeking, arrows, Space, zoom keys, pinch and scroll all work from stage 0.

`drawContents()` order (same drawing order as today; only the missing pieces are skipped):

1. Surround. If `message`, draw it and return. `guard let file = file`.
2. Layout from `file.laneNames.count`. Follow logic as now.
3. `drawHeader(file)` (change the parameter from `AudioData` to `OpenedFile`).
4. **If `data` is nil (stage 0):** do not draw the waveform backing, guides, waveforms, spectrograms or
   playhead. Draw `Reading...` centred in `layout.plot` using the same style as `drawMessage` (13 pt,
   `secondaryLabelColor`). Draw each meter bar as just its light-grey background (no fill, no tick, no
   readouts). Draw the meter scale.
5. **Else:** everything as today. Waveform backing, guides, lanes, waveform scale, meters with readouts and clip,
   meter scale.
6. Loudness box: `drawLoudness(deferred?.loudness, in:)`. When nil, both value lines show `…` (U+2026) in
   `secondaryLabelColor` instead of `labelColor`. Titles, captions and units are unchanged. `—` keeps its current
   meaning, "file too short".
7. Position bar if zoomed (needs only `timeWindow`), then the playhead (only when `data` is set), then the footer.

`drawZoomedSpectrogram(lane, index, row)`: the pyramid is `deferred?.zoomPictures[index][scale]` if present,
otherwise `[overview]` with `overview = lane.pictures[scale]`. The existing maths then works unchanged: with a
one-level "pyramid", level 0 is the overview, and seconds per column = duration ÷ overview columns. `crops` is
cleared in `showDeferred`, so the cache cannot mix the two sources.

### 3.4 `Sources/Checks.swift` (`--check`)

Same exit rules, same printed lines in the same order, plus one new line and two new PNGs:

1. Time `open` + `readDisplay` together. On failure: `FAIL read: <reason>`, exit 1, as now.
2. Print `read: <details line>, <N> lane(s), <ms> ms`, where ms is now **open + display pass** (the time
   until the panel has pictures).
3. Time `readDeferred` (ticket nil). On failure: `FAIL read: <reason>`, exit 1. Print
   `deferred: zoom detail and loudness, <ms> ms`.
4. The lane lines, meter lines and loudness line stay **unchanged**. `detail …(n levels)` comes from
   `deferred.zoomPictures[i][scale]`, and loudness comes from `deferred.loudness`.
5. Play 0.5 s at zero volume, as now.
6. Drawing, with the view at 720 × 440 and `fixedPlayTime = duration / 3` as now:
   - `view.showFile(opened)` → write `<base>-opening.png`, print `draw: <path>`.
   - `view.showData(data)`; `view.setZoom(8, centredOn: duration / 3)` → write `<base>-pending-zoom.png`, print
     `draw: <path> (zoom <z>)`. This shows the overview-fallback zoom and the `…` loudness box.
   - `view.setZoom(1, centredOn: duration / 3)`; `view.showDeferred(deferred)` → write `<png>` as today, then zoom
     8× → `<base>-zoom.png` as today. **These two PNGs must be byte-identical to today's.**
   - `<base>` = the PNG path without its extension, as `-zoom.png` uses now. Any PNG failing → exit 1.

`build.sh` needs no change. It only runs `--check` and judges by the exit status.

### 3.5 `README.md`

- Command-line modes: say that `--check` also writes `<png>-opening.png` (the panel just after the file opens) and
  `<png>-pending-zoom.png` (zoomed, before the zoom detail and loudness arrive), and that it prints the read time
  until the panel shows pictures plus a `deferred:` line for the later work.
- Layout table: `Sources/AudioReader.swift` → "The model; opening a file, the display read (waveform, overview
  spectrogram, meters) and the deferred read (zoom detail, loudness)".
- One or two sentences in the behaviour section: the panel and playback appear at once, the pictures follow in a
  fraction of a second, and the loudness numbers (`…` until then) and full zoom detail about a second later on long
  files.
- **Do not create or edit `product-spec.md`.** It was removed from the repo and its history during this session
  (a backup is at `../wavspec-backup.git`). The README still names it as the source of truth (lines ~24, 55, 118).
  Leave those references alone and mention them in your report. Whether to restore or drop that file is the
  user's decision.

## 4. Files touched

`Sources/AudioReader.swift`, `Sources/PanelController.swift`, `Sources/GlanceView.swift`, `Sources/Checks.swift`,
`README.md`. **Not** touched: `Spectrum.swift`, `Meter.swift`, `Loudness.swift`, `Zoom.swift`, `Player.swift`,
`AppDelegate.swift`, `main.swift`, `build.sh`, `Info.plist`, `tests/`.

## 5. Verification

All commands run from the repo root. Judge each by its exit status.

Prepared by the planner in `adws/adw_data/sessions/c7f6d7b5/context_handoff/` (from the code before the change,
commit 48baa9b):
- `check-compare.sh <out>`: runs `--check` on T1–T8 in both scales and writes a normalised transcript (timings,
  `draw:` and `deferred:` lines, and the exact playback distance removed).
- `check-baseline.txt`: that transcript before the change. All 16 runs exit 0.
- `baseline-png/T1.png, T1-zoom.png, T4…, T5…, T7…`: the PNGs before the change. A repeat run gave
  byte-identical files, so `cmp` is a valid test.

Steps:

1. `./build.sh` exits 0. Add `ARCHS=x86_64` to save time on this Intel Mac. It runs `--check` on Glass.aiff.
2. If `build/test-audio` is missing: `python3 tests/make_test_audio.py build/test-audio`.
3. **No change in results:**
   `bash adws/adw_data/sessions/c7f6d7b5/context_handoff/check-compare.sh /tmp/check-after.txt && diff adws/adw_data/sessions/c7f6d7b5/context_handoff/check-baseline.txt /tmp/check-after.txt`
   must exit 0 (no differences).
4. **Pixel-identical final drawing:** for f in T1 T4 T5 T7, run
   `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/$f.wav /tmp/after-$f.png`, then
   `cmp` `/tmp/after-$f.png` and `/tmp/after-$f-zoom.png` against `baseline-png/$f.png` and `baseline-png/$f-zoom.png`.
   All must match.
5. **Faster:** `--check build/test-audio/T5.wav` prints a `read:` time well under the old 1226 ms. Expect roughly
   200–400 ms on this Mac. It also prints a `deferred:` line, roughly 1.0–1.5 s. Report both numbers. Do the same
   for an AAC copy (`afconvert -f m4af -d aac build/test-audio/T5.wav /tmp/T5.m4a`; it was 1490 ms before).
6. **Look at the new PNGs** for T1 and T7:
   - `-opening.png`: header and details line, footer, `Reading...` in the plot area, empty grey meter bars, and
     the loudness box with `…` for both values. No black waveform backing or spectrogram anywhere.
   - `-pending-zoom.png`: zoomed waveform, a softer zoomed spectrogram from the overview, the position bar,
     meters with readouts, and `…` in the loudness box.
7. `--check` on a non-audio file (for example `README.md`) still prints `FAIL read:` and exits 1.
8. Hand checks (need a person; list them as not run):
   - Option-Space on T5: the panel with the file name appears at once and audio starts. The pictures appear
     within about half a second. The LUFS and LU numbers replace `…` about a second later.
   - Zoom in with Up during that second: the spectrogram is soft, then sharpens.
   - Open a different long file while the first is still loading: the second file shows correctly, and nothing
     from the first appears.
   - Esc during loading closes the panel cleanly.

## 6. Out of scope / follow-ups

- Progressive (left-to-right) filling of the waveform and spectrogram during stage 1.
- Speeding up the detail spectrogram itself (for example per-lane parallelism) or the loudness filter loop.
- Restoring or updating `product-spec.md`.
