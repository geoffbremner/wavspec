# Technical spec: build WavSpec (product-spec.md v10) from nothing

## 0. What this is

`product-spec.md` (repo root) is the **source of truth** for behaviour, numbers, colours, strings and layout. This
document is the engineering plan: where the code goes, how it is structured, the algorithms in implementable
form, the toolchain limits of *this* Mac, the decisions taken where the product spec is ambiguous, and how to
verify. Where this plan and the product spec disagree on a behaviour, the product spec wins — except for the
items listed in §3 "Decisions", which settle points the product spec leaves open.

Build everything in the **repo root** (`/Users/geoffbremner/Documents/wavspec`), not `~/Documents/Prototypes/wavspec`
(that folder does not exist on this Mac).

## 1. Environment facts (measured on this Mac, 2026-11-28)

| Fact | Value | Consequence |
| --- | --- | --- |
| CPU | Intel i7-8750H, **x86_64** | `arch -arm64` fails → build.sh skips the arm64 `--check` run (it already handles this). Only the x86_64 slice is run-checked here. |
| macOS | 15.8.3 | Matches the minimum. |
| Toolchain | CLT at `/Library/Developer/CommandLineTools`, **Swift 5.3.2**, **macOS SDK 11.1** | Much older than the spec's "Swift 6.4 / SDK 27". See §2 constraints. |
| Probe | A test file importing AppKit, AVFoundation, Accelerate, Carbon compiled for `arm64-apple-macos15.0` and `x86_64-apple-macos15.0` with the exact build.sh flags; `lipo` gave `x86_64 arm64`; `otool` showed `minos 15.0`, `sdk 11.1`. | build.sh from Appendix A works unchanged. |
| Build time | The cold arm64 compile of a 7-line probe took **>2 minutes** (module cache). | Run `./build.sh` with a long timeout (≥10 min) or in the background. Don't mistake slowness for a hang. |
| Python | `python3` 3.13 available | Used only for the test-audio generator (§6), never by the app. |
| `afconvert` | `/usr/bin/afconvert` | Needed for test file T2. |

## 2. Swift 5.3 / SDK 11.1 constraints (must follow, or it will not compile)

The code must compile on Swift 5.3.2 against SDK 11.1 **and** stay warning-free on newer toolchains.

- **No** `if let x {` / `guard let x else` shorthand (5.7). Write `if let x = x`, `guard let self = self`.
- **No** `if`/`switch` expressions (5.9). Use statements.
- **No** async/await, `Task`, actors, `Sendable` (5.5). Use `DispatchQueue`.
- **No implicit CGFloat ↔ Double conversion** (SE-0307 is 5.5). Convert explicitly everywhere (`CGFloat(x)`, `Double(y)`).
- **No** macros, `@Observable`, SwiftUI, regex literals, `any`/`some` in parameter position, `consume`.
- Multi-statement closures: annotate the closure type / return type; 5.3 does not infer it.
- `NSApp.activate()` (no args) **does not exist** in SDK 11.1. Use:
  ```swift
  #if compiler(>=5.9)
  NSApp.activate()
  #else
  NSApp.activate(ignoringOtherApps: true)
  #endif
  ```
  (Swift ≥5.9 ships with SDK ≥14, where `activate()` exists and `activate(ignoringOtherApps:)` is deprecated.)
- Don't use `#available` for APIs missing from SDK 11.1 — it doesn't help, the symbol must exist at compile time. Everything else needed is in SDK 11.1: `NSImage(systemSymbolName:accessibilityDescription:)` (11.0), `NSAppearance.performAsCurrentDrawingAppearance` (11.0), `controlAccentColor`, `monospacedDigitSystemFont`, all vDSP calls, Carbon hotkeys.
- Don't use `NSAppearance.current = …` (deprecated); use `performAsCurrentDrawingAppearance`.
- `main.swift` uses top-level code; no `@main`.
- build.sh passes `-swift-version 5`; keep code free of Swift 6 concurrency annotations.

## 3. Decisions on points the product spec leaves open

| # | Point | Decision |
| --- | --- | --- |
| D1 | Icon teal green 0.86 vs 0.96 (marked UNCONFIRMED in §7.2) | Use **(0.38, 0.86, 0.80)**. Put it in one named constant with a comment pointing at the open question. |
| D2 | dBFS tick "a 3 pt line at the row's right edge" | Ticks are 1 pt tall horizontal lines from x = plot right (W − 72) to plot right + 3, i.e. in the 8 pt gap just right of the waveform row, at both the top-side y and the mirrored bottom-side y. Colour `secondaryLabelColor`. |
| D3 | dBFS label box | 8 pt regular system font, `secondaryLabelColor`, right-aligned in the strip rect x = W − 64, width 20; box height 10; box bottom = the top-side tick y (so it sits "just above its tick"). Skip a label whose box top is < 10 pt below the previous *placed* label's box top (labels in order 0, −6, −12, −20, −40). Text: `0`, `−6`, `−12`, `−20`, `−40` using U+2212 MINUS SIGN. |
| D4 | Meter bar height "as tall as its lane" when bars are side by side | Each bar spans the **full meter column height**: from plot top to plot bottom. L at x = W − 42, R at x = W − 27, width 11; single lane uses the L position. |
| D5 | Meter drawing | Track: whole bar rect, white 0.66. RMS fill: from bottom up to h_rms × bar height, `controlAccentColor`. Peak tick: white, 2 pt tall, full bar width, its centre at y = bottom − h_peak × height, clamped inside the bar (so silence draws it on the bottom edge). h = clamp((dB + 60)/60, 0, 1); amplitude ≤ 0 → h = 0. |
| D6 | Drawing order with v10 parts | surround, header, waveform backing, per lane (waveform, spectrogram), **dBFS scale, meters**, playhead, footer. Meters and dBFS scale are not drawn when a message is shown. |
| D7 | Negative numbers in drawn text (hint floor, dBFS labels) | U+2212 `−`, e.g. `(−120 dB)`. Console output from `--check` uses plain ASCII `-`. |
| D8 | Linear "every whole step below the highest" | k × step for k ≥ 1 while k × step < highest (no `0` mark). Skip any that equals a top-mark frequency (22 000 / 24 000). |
| D9 | Log "other marks" 100, 1k, 10k, 20k | Only those with lowest ≤ f ≤ highest. |
| D10 | Other marks that don't fit | Neither tick nor label is drawn. Top marks always draw their tick (when f ≤ highest); only their label can be left out. |
| D11 | Meter table length / unreached data | Sized from the declared frame count; entries the read never reaches stay 0 (silence). |
| D12 | `--check` lane line format | `lane <name|all>: <slices> slices, loudest <%.3f>, <log|linear> <cols>x256, <lowest>-<highest> Hz, strongest <whole dB> dB` (e.g. `lane L: 4000 slices, loudest 0.500, log 1200x256, 30-24000 Hz, strongest -7 dB`). Play line: `play: started <yes|no>, reached <%.2f> s`. |
| D13 | Project hygiene | Add `build/` to `.gitignore`. Do not write any other app's name anywhere (pass check 14). The hotkey signature `WGLC` stays as specified. |

## 4. Files to create

All new. Lay them out exactly per product-spec §8:

```
Sources/main.swift
Sources/AppDelegate.swift
Sources/Hotkey.swift
Sources/FinderSelection.swift
Sources/AudioReader.swift
Sources/Spectrum.swift
Sources/Meter.swift
Sources/Player.swift
Sources/PanelController.swift
Sources/GlanceView.swift
Sources/Checks.swift
Info.plist            # Appendix B, verbatim
build.sh              # Appendix A, verbatim, chmod +x
README.md             # build, keys, layout
tests/make_test_audio.py   # test-file generator (not part of the app)
.gitignore            # append build/
```

Copy `build.sh` and `Info.plist` **byte for byte** from the product spec appendices (extract the fenced blocks
with a script rather than retyping, e.g. a short `python3` that slices `product-spec.md` between the
` ```bash ` / ` ```xml ` fences of Appendix A/B). Then `chmod +x build.sh`.

Target ≈1,300 lines of Swift total.

## 5. Module design

### 5.1 `main.swift`
```swift
let args = CommandLine.arguments
if args.count == 4, args[1] == "--check" { exit(Checks.runCheck(audio: args[2], png: args[3], scale: .logarithmic)) }
if args.count == 5, args[1] == "--check", args[4] == "linear" { exit(Checks.runCheck(audio: args[2], png: args[3], scale: .linear)) }
if args.count == 3, args[1] == "--icon" { exit(Checks.writeIcons(folder: args[2])) }
let app = NSApplication.shared
let delegate = AppDelegate()      // global: keeps it alive
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
```
Anything else (including Finder's `-psn_…` args, or `open -a` launches) starts the app.

### 5.2 Shared model (put in `AudioReader.swift`)
- `enum FrequencyScale: String { case logarithmic, linear }` (+ `toggled`).
- `struct AudioDetails { frameCount: Int; sampleRate: Double; channelCount: Int; bitDepth: Int?; isFloat: Bool; kind: String?; var duration: Double }` plus `var detailsLine: String` (§6.3 rules) and a free function `formatLength(_ seconds: Double) -> String` (floor seconds; `m:ss` / `h:mm:ss`).
  - Sample rate text: kHz = sr/1000; whole → `"%.0f"`, else `"%.1f"`, then ` kHz`.
  - Bit depth part: `"\(b)-bit"` + (`isFloat` ? ` float` : ``); omitted when `bitDepth == nil`.
  - Bit depth source: `file.fileFormat.streamDescription.pointee`: only if `mFormatID == kAudioFormatLinearPCM` and `mBitsPerChannel > 0`. Float flag: `mFormatFlags & kAudioFormatFlagIsFloat != 0`.
  - Channels: `mono` / `stereo` / `"\(n) channels"`. Kind: `url.pathExtension.uppercased()`, omitted if empty. Join with `"  ·  "`.
- `final class SpectrogramPicture { columns: Int; rows = 256; levels: [UInt8] /* row-major, row 0 = top */; lowestHz: Double; highestHz: Double }`
- `final class Lane { name: String?; lows: [Float]; highs: [Float]; pictures: [FrequencyScale: SpectrogramPicture]; meter: MeterTable }`
- `final class AudioData { url: URL; details: AudioDetails; lanes: [Lane] }`
- `struct ReadError: LocalizedError` for "The file has no audio in it." etc.

### 5.3 `AudioReader.swift` — `enum AudioReader { static func read(_ url: URL) throws -> AudioData }`
1. `let file = try AVAudioFile(forReading: url)`; `fmt = file.processingFormat` (Float32 deinterleaved). `frameCount = Int(file.length)`; if `frameCount <= 0 || fmt.sampleRate <= 0` → throw "The file has no audio in it."
2. Lanes: channelCount == 2 → `[L: ch0], [R: ch1]`; else one unnamed lane over all channels.
3. Per lane create a `LaneBuilder` holding: `WaveformBuilder`, `SpectrogramBuilder` (both scales), `MeterBuilder`, and a reusable mono buffer.
4. Loop: `AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 65536)`; `try file.read(into: buf, frameCount: 65536)`.
   - First chunk throws → rethrow (error). Later chunk throws or `buf.frameLength == 0` → stop quietly.
   - For each lane: waveform gets the raw channel pointers (min/max across the lane's channels); mono = average of the lane's channels (`vDSP_vadd` + `vDSP_vsmul` by 1/n; for 1 channel just copy); spectrogram and meter builders get the mono samples.
   - Track `position` (frames consumed so far).
   - Stop also when `position >= frameCount`.
5. Finish each builder (pads silence) and return.

**Waveform** (spec §5.3): `fps = max(1, ceil(frameCount/4000))`; `slices = ceil(frameCount/fps)`; arrays init to 0. For a chunk covering positions [p0, p0+n), walk slice-aligned segments; for each segment and each lane channel, `vDSP_minv`/`vDSP_maxv`; a slice's first touch sets the value, later touches min/max into it (track a `touched` flag or use ±inf init then replace untouched with 0 at finish). Guard slice index < slices.

### 5.4 `Spectrum.swift`
- `final class SpectrumAnalyzer`: `vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))`, Hann window `vDSP_hann_window(&w, 2048, Int32(vDSP_HANN_DENORM))`, scratch buffers. `func powers(frame: UnsafePointer<Float>, into out: inout [Float])`: multiply by window (`vDSP_vmul`), `vDSP_ctoz` into split complex (1024), `vDSP_fft_zrip(setup, &split, 1, 11, FFTDirection(FFT_FORWARD))`, `vDSP_zvmags` → 1024 powers. **Do not rescale** the zrip output: its built-in ×2 together with the 1024² divisor is what makes a full-scale sine read 0 dB. Bin 0 (packed DC/Nyquist) is never read. Destroy setup in `deinit`.
- `struct RowTable { first: [Int]; last: [Int]; centre: [Double] }` built by `static func make(scale:, sampleRate:)`, with `lowest`/`highest`:
  - highest = sr/2; binWidth = sr/2048. Log: lowest = min(30, highest/4). Linear: lowest = 0.
  - Log row r: t = 1 − r/255; e0 = clamp(t − 1/510, 0, 1), e1 = clamp(t + 1/510, 0, 1); start = lowest·(highest/lowest)^e0 / binWidth; end likewise with e1; first = clamp(ceil(start), 1, 1023); last = clamp(floor(end), 1, 1023); centre = clamp(lowest·(highest/lowest)^t / binWidth, 1, 1023).
  - Linear row r: start = (255 − r)·4, end = (256 − r)·4; first = clamp(ceil(start), 1, 1023); last = min(1023, max(first, ceil(end) − 1)); centre = clamp((start + end)/2, 1, 1023).
  - `func level(row:, powers:) -> UInt8`: if last > first → max of powers[first...last]; else b = min(1022, floor(centre)), f = centre − b, p = powers[b]·(1−f) + powers[b+1]·f. dB = 10·log10(p/1024² + 1e-15); byte = UInt8(floor(clamp((dB+140)/140, 0, 1)·255)).
- `final class SpectrogramBuilder` (one per lane; fills both scales from one FFT per column):
  - columns = clamp(frameCount/256, 64, 1200); spacing = Double(frameCount)/Double(columns).
  - Padded coordinates: padded index = file index + 1024. Column c needs padded samples [s_c, s_c + 2048) with s_c = Int(floor((Double(c) + 0.5)·spacing)).
  - Keep `pending: [Float]` starting with 1024 zeros and `pendingStart` (padded index of pending[0], initially 0). `append(mono)`: append; while nextColumn < columns and s_c + 2048 ≤ pendingStart + pending.count → analyse column from `pending[s_c − pendingStart ...]`, write both pictures' column, nextColumn += 1. Then drop `pending` before the next column's s_c (`removeFirst(k)` — fine, chunks are 64K).
  - `finish()`: append zeros as needed and analyse every remaining column (samples beyond the file are silence).
  - Pictures: `levels[row * columns + c]`.
- Marks: `struct FrequencyMark { hz: Double; isTop: Bool }`; `func marks(scale:, lowest:, highest:) -> [FrequencyMark]` returning top marks (24000 then 22000, each only if ≤ highest) followed by other marks sorted highest first (D8, D9). `func height(of hz:, scale:, lowest:, highest:) -> Double` (log: log(f/lowest)/log(highest/lowest); linear: f/highest). `func markLabel(_ hz:) -> String`: < 1000 → `"\(Int(hz))"`, else `"\(Int(hz/1000))k"`.

### 5.5 `Meter.swift`
- `struct MeterTable { rms: [Float]; peak: [Float] }` — index n ↔ file time n/60.
- `final class MeterBuilder(sampleRate:, frameCount:)`:
  - Block boundary b(k) = min(frameCount, Int(floor(Double(k)·sr/60))). Count = N + 1 entries, N = Int(ceil(Double(frameCount)·60/sr)). Entry 0 = (0, 0).
  - Block k ≥ 1 = samples [b(k−1), b(k)). As mono samples stream in, accumulate the current block's sum of squares (`vDSP_svesq`, accumulate in Double) and max magnitude (`vDSP_maxmgv`) over the segment that falls into it; when a block completes, store `peak[k] = blockMax`, push its sum-of-squares into a rolling window of the last 18 blocks (18 × 1/60 s = 300 ms), and `rms[k] = sqrt(Σ window / windowSamples)` with `windowSamples = max(1, round(0.3·sr))`. Blocks before the file contribute 0 (silence) automatically.
  - `finish()`: close a trailing partial block if any; leave unreached entries 0 (D11). Free the rolling window. Only the two Float arrays are kept.
- `func reading(table:, time:) -> (rms: Float, peak: Float)`:
  - nIdx = clamp(Int((time·60).rounded()), 0, count − 1); rms = rms[nIdx].
  - s = Int(floor(time)); peak = max(peak[k]) for k in (s·60 + 1)...nIdx; if that range is empty, peak = peak[nIdx]. (Restarts each whole second from the live value; holds still when paused because time holds still.)
- `func dbfs(_ amp: Float) -> Double` = amp > 0 ? 20·log10(amp) : −∞; `meterHeight(db)` = clamp((db + 60)/60, 0, 1).

### 5.6 `Player.swift` — `final class Player`
Wraps `AVAudioPlayer(contentsOf:)`; `prepareToPlay()` on load (throws → M5). `toggle()` (play/pause), `seek(to:)` clamps to [0, duration − 0.01], `currentTime`, `isPlaying`, `stop()` (stop, nil the player), `volume`. When playback reaches the end AVAudioPlayer stops and resets time to 0 by itself — nothing to add.

### 5.7 `FinderSelection.swift`
`enum FinderResult { case file(URL), nothing, notAllowed, failed(String) }`; `static func ask() -> FinderResult` runs the §4.3 AppleScript through `NSAppleScript(source:)!.executeAndReturnError(&err)` on the main thread. Error number via `err?[NSAppleScript.errorNumber] as? Int`; −1743 → `.notAllowed`; else `.failed(err?[NSAppleScript.errorMessage] as? String ?? "Finder did not answer.")`. Empty `stringValue` → `.nothing`, else `.file(URL(fileURLWithPath:))`.

### 5.8 `Hotkey.swift` — `final class Hotkey`
`init(handler: @escaping () -> Void)`, `func register() -> Bool`:
```swift
var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
    let me = Unmanaged<Hotkey>.fromOpaque(userData!).takeUnretainedValue()
    me.handler(); return noErr
}, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
let id = EventHotKeyID(signature: OSType(0x57474C43), id: 1)
let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &hotKeyRef)
return status == noErr
```
The C callback can't capture; use `userData`. The Hotkey object is owned by the AppDelegate for the app's life.

### 5.9 `AppDelegate.swift`
- `applicationDidFinishLaunching`: status item (`NSStatusItem.squareLength`, image SF Symbol `waveform`, accessibility description "WavSpec", template), build menu per §4.1 (item 1: title "Glance at Finder Selection", keyEquivalent `" "`, mask `.option`; item 2 only if hotkey registration failed: disabled "Option-Space is taken by another app"; separator; "Quit WavSpec" with `q`, action `NSApplication.terminate(_:)`). Create `PanelController`.
- `applicationShouldTerminateAfterLastWindowClosed` → false.
- `application(_:open urls: [URL])` → `panel.open(urls[0])` if non-empty.
- Hotkey handler = `toggleGlance()` implementing the §4.2 table: if panel visible → ask Finder; `.file(u)` where `u.standardizedFileURL.path != shown?.standardizedFileURL.path` → open u; otherwise close. If hidden → `.file` open / `.nothing` M1 / `.notAllowed` M2 / `.failed(r)` M3 with reason.
- Menu item action = the "hidden" branch always (shows, never closes).
- Message strings M1–M5 exactly as product-spec §4.4 (↩ = `\n`).

### 5.10 `PanelController.swift`
- `final class GlancePanel: NSPanel { override var canBecomeKey: Bool { true } }`.
- Lazy `makePanel()` on first show (and read user defaults *then*): style `[.titled, .closable, .resizable, .fullSizeContentView]`, title "WavSpec", `titleVisibility = .hidden`, `titlebarAppearsTransparent = true`, `appearance = NSAppearance(named: .darkAqua)`, `isFloatingPanel = true`, `level = .floating`, `hidesOnDeactivate = false`, `isMovableByWindowBackground = false`, `isReleasedWhenClosed = false`, content size 720×440, `contentMinSize` 420×300, `center()`, contentView = GlanceView, delegate = self (`windowWillClose` → close path).
- Defaults: `frequencyScale` string (default logarithmic), `spectrogramFloorDB` (`object(forKey:) as? Double ?? -120`, clamped −140…−80). Saved on the key press that changes them.
- State: `generation: Int`, `shownURL: URL?`, `player: Player?`, `timer: Timer?`.
- `open(_ url)`: per §4.6 steps 1–5. Background read on `DispatchQueue.global(qos: .userInitiated)`; back on main compare generation; then `Player` load (failure → M5), `view.data = data`, play, start `Timer(timeInterval: 1.0/30, repeats: true)` added to `RunLoop.main` in `.common` mode setting `view.needsDisplay = true`.
- `showMessage(_:)`: generation += 1, set view message, show panel.
- `show()`: activate (§2 `#if compiler`), `makeKeyAndOrderFront`, `makeFirstResponder(view)`.
- `close()`: generation += 1, stop player and timer, `shownURL = nil`, `orderOut` if visible, `NSApp.hide(nil)`. Guard against re-entry from `windowWillClose`.
- `isVisible` for the hotkey table.

### 5.11 `GlanceView.swift` — `final class GlanceView: NSView`
- `isFlipped = true`, `acceptsFirstResponder = true`, `appearance = darkAqua`.
- State: `message: String?`, `data: AudioData?`, `scale`, `floorDB`, `fixedPlayTime: Double?` (for `--check`), closures/refs to the controller for play/seek/time, cached `[NSImage]` pictures per lane (rebuilt on data/scale/floor change — never per frame), callbacks `onScaleChanged`, `onFloorChanged`, `onClose`.
- Layout helper computing all rects from bounds per product-spec §6.1 (plot x 16, y 64, w max(1, W−88), h max(1, H−104); waveform area height (plotH − 12)/3; spectrogram area from waveform bottom + 12 to plot bottom; rows split with gaps 4/6: rowH = (areaH − gap·(n−1))/n; meter column x W−64 w 48; dBFS strip x W−64 w 20; bars per D4).
- `draw(_:)`: wrap everything in `effectiveAppearance.performAsCurrentDrawingAppearance { … }` so system colours resolve dark in both window and `--check` drawing. Order per D6.
  - Surround: fill bounds `NSColor(white: 0.27, alpha: 1)`.
  - Message mode (§6.2): 13 pt, left, wrapped, box x 24, width W − 48, height from `boundingRect(with:options: .usesLineFragmentOrigin)`, vertically centred; nothing else.
  - Header (§6.1/6.3): name 14 pt semibold `labelColor`, centred, `.byTruncatingMiddle`; details 11 pt `secondaryLabelColor`, centred.
  - Waveform backing: waveform area inset −4 vertically, radius 4, black.
  - Waveform per §6.4 (columns = floor(row width); slice range per column with integer division; low ≤ 0, high ≥ 0, ±1 clamp; bar ≥ 1 tall; played columns = round(columns × fraction) accent, rest white 0.66).
  - Spectrogram: build image per §6.5 with a 256-entry LUT for the current floor (byte→dB→place→5-stop linear blend→RGB bytes, ×255 rounded) → `CGImage` (8 bpc, 24 bpp, deviceRGB, `CGImageAlphaInfo.none`, bytesPerRow = 3·columns) → `NSImage(cgImage:size:)`. Draw with `draw(in: row, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])` — **respectFlipped: true** is required or row 0 ends up at the bottom.
  - Marks per §6.5 placement algorithm (top marks first with the 10 pt push-down; then others highest-first; D8–D10). Tick: x row left, 5×1, y = min(markY, rowBottom − 1), white alpha 0.35. Label: 9 pt medium, outlined, x = row left + 8, top = clamp(markY − 6, rowTop + 1, rowBottom − 12) (others must fit unclamped).
  - Lane names (§6.6) in both rows when named: 9 pt bold outlined, right edge row right − 4, top row top + 2.
  - Outlined text helper: draw string in black α0.7 at the 8 offsets (±1, ±1 / 0), then white.
  - dBFS scale per D2/D3, for each lane's waveform row: for dB in [0, −6, −12, −20, −40]: a = 10^(dB/20); top y = mid − a·rowH/2, bottom y = mid + a·rowH/2.
  - Meters per D4/D5 with `reading(table:time:)` at the current play time.
  - Playhead (§6.7): x = round(plotLeft + plotW·fraction), 1 wide white, drawn over the backing span and over the spectrogram area span.
  - Footer: 11 pt `monospacedDigitSystemFont(ofSize: 11, weight: .regular)`, `secondaryLabelColor`, at y H − 28: left `"\(formatLength(played)) / \(formatLength(duration))"`; right hint `Space: play    ← →: skip 5 s    ↑ ↓: sensitivity (−\(Int(-floor)) dB)    L: \(scale == .logarithmic ? "linear" : "log")    Esc: close`, right edge W − 16, only when width + 140 < W.
- Input: `keyDown` by keyCode — 49 play/pause, 123/124 seek ∓5 s, 126 floor −10 (min −140), 125 floor +10 (max −80), 37 toggle scale, 53 close; else `super.keyDown`. Also override `cancelOperation(_:)` → close. `mouseDown`/`mouseDragged`: time = clamp(duration·(x − plotLeft)/plotW, 0, duration) → seek; redraw. Works anywhere in the view; ignored when no data.

### 5.12 `Checks.swift`
- `runCheck(audio:png:scale:) -> Int32` per product-spec §7.1 with output formats in D12. Call `_ = NSApplication.shared` first. Play 0.5 s at volume 0 with `RunLoop.current.run(until: Date().addingTimeInterval(0.5))`. Make `GlanceView(frame: 720×440)` with the chosen scale, floor −120, `fixedPlayTime = duration/3`, data set. Render with `let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: rep)`, write `rep.representation(using: .png, properties: [:])`. Exit-code rule exactly as §7.1 step 6. `FAIL read: <localizedDescription>` / `FAIL play: …` on stdout, exit 1.
- `writeIcons(folder:) -> Int32` per §7.2: for each (name, px) create `NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)`, `rep.size = NSSize(px, px)`, draw via `NSGraphicsContext(bitmapImageRep:)` (save/restore graphics state), clear to transparent, tile + bars geometry exactly as §7.2 (tile inset 0.09s, radius 0.19s, colour (0.10, 0.13, 0.22); bar region from tile.x + 0.14·tw, width 0.72·tw, step/7, bar x = start + i·step + 0.2·step, width 0.6·step, height = tile height·0.72·v centred on tile mid, corner radius 0.3·step; colour per D1). Create the folder if missing. Return 1 on any write failure.

### 5.13 `README.md`
Short: what it is, `./build.sh` (+ `ARCHS`, `CHECK_AUDIO`), first-run Finder Automation permission, keys table, the `--check` / `--icon` modes, file layout, and note that it was built here with Swift 5.3.2 / SDK 11.1 on Intel.

## 6. Test audio generator — `tests/make_test_audio.py`
Python stdlib only (`wave`, `struct`, `math`, `random` with a fixed seed, `subprocess` for `afconvert`). Usage `python3 tests/make_test_audio.py build/test-audio`. Writes:
- `T1.wav`: 44.1 kHz, 16-bit, stereo identical channels, 8 s: 1 kHz 0–2 s, 100 Hz 2–4 s, exponential sweep 100 Hz→10 kHz 4–8 s (phase = 2π·f0·T/ln(f1/f0)·((f1/f0)^(t/T) − 1)), amplitude linearly 0.15→0.5 over the 8 s. Keep phase continuous within each segment.
- `T2.wav`: white noise peak 0.3, 44.1 kHz 16-bit mono 4 s (`T2_src.wav`), then `afconvert -f WAVE -d LEI16@48000 T2_src.wav T2.wav`.
- `T3.wav`: white noise peak 0.3 at 48 kHz 16-bit mono 4 s.
- `T4.wav`: 48 kHz, 24-bit (3-byte LE signed), stereo, 6 s. L = 0.5·sin(1 kHz) + 10^(−95/20)·sin(21 kHz); R = 0.1·exp sweep 100 Hz→10 kHz over 6 s.
Exit non-zero on any failure.

## 7. Implementation order
1. `.gitignore` (+ `build/`), extract `build.sh` and `Info.plist` from the appendices, `chmod +x build.sh`.
2. `AudioReader.swift` + `Spectrum.swift` + `Meter.swift` (model and analysis).
3. `Checks.swift` (`--icon` first, then `--check`) and `main.swift` with a stub `GlanceView` — get `ARCHS=x86_64 ./build.sh` passing early (fast iteration: only one arch).
4. `GlanceView.swift` full drawing; iterate on the `--check` PNGs.
5. `Player.swift`, `FinderSelection.swift`, `Hotkey.swift`, `PanelController.swift`, `AppDelegate.swift`.
6. `README.md`, `tests/make_test_audio.py`.
7. Full universal `./build.sh`, then §8.

For quick compile-only iteration you may call `xcrun swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target x86_64-apple-macos15.0 -swift-version 5 -module-name WavSpec Sources/*.swift -o /tmp/wavspec-dev` directly; the final gate is `./build.sh`.

## 8. Verification (judge by exit status)

Automated, on this Mac:
1. `./build.sh` → exit 0, no compiler warnings in its output. Expect "Skipping the arm64 run check" (Intel Mac) and a passing x86_64 `--check` on Glass.aiff. (Pass criteria 1, 5/6 partial.)
2. `lipo -archs build/WavSpec.app/Contents/MacOS/WavSpec` → `x86_64 arm64`. (2)
3. `otool -arch arm64 -l …` and `-arch x86_64` show `minos 15.0`; `plutil -extract LSMinimumSystemVersion raw build/WavSpec.app/Contents/Info.plist` → `15.0`. (3)
4. `codesign --verify --deep --strict build/WavSpec.app` exit 0; `codesign -dv` shows `Identifier=com.geoffbremner.wavspec`, `Signature=adhoc`. (4)
5. `python3 tests/make_test_audio.py build/test-audio` exit 0.
6. For each of T1–T4, run `build/WavSpec.app/Contents/MacOS/WavSpec --check build/test-audio/Tn.wav build/test-audio/Tn-log.png` and the same with `… Tn-lin.png linear`; all exit 0. Also `--check` on an `.m4a` made with `afconvert -f m4af -d aac build/test-audio/T1.wav build/test-audio/T1.m4a`.
7. T4 console: lane L strongest ≈ −6/−7 dB (11); T2/T3 show one lane `all`; T4 two lanes L, R.
8. Open each PNG with the Read tool and confirm: T1 tones at 1k/100 marks and at the right times, both lanes identical (7); T2 linear shows a black strip above ~21 kHz to 24k incl. the 22k mark, T3 doesn't (8); T4 1 kHz only in L rows, sweep only in R (9); faint 21 kHz line visible in L (10); grey surround/gaps, black only in the waveform backing and inside pictures (12); 48 kHz files show `24k` and `22k` in every spectrogram row in both scales, T1 shows `22k` and no `24k` (12a); meters + dBFS labels present at the right with L/R bars (18, static part); header, details line (e.g. `0:06  ·  24-bit  ·  48 kHz  ·  stereo  ·  WAV`), footer `0:02 / 0:06` and hint.
9. `WavSpec --check README.md /tmp/x.png` → prints `FAIL read: …`, exit 1. (13)
10. `--icon /tmp/iconset.iconset` writes the 10 PNGs with the right pixel sizes (`sips -g pixelWidth`).
11. `grep -ri` for any other app name: none added (14) — only check that no names besides WavSpec were introduced.

Hand checks for Geoff (cannot be automated; list them in the final report): 15 hotkey/panel/keys/audio, 16 Intel slice (this Mac *is* Intel, so the normal launch covers it), 17 transfer, 18 live meters (move with playback, hold on pause, peak restarts each second), and the arm64 slice run check (needs an Apple-silicon Mac).

## 9. Risks specific to this build
- Old toolchain: anything written in post-5.3 Swift fails to compile — follow §2.
- arm64 slice compiles but cannot be run-tested here; Accelerate/AVFoundation behaviour on arm64 is unverified on this machine.
- Text placement may differ slightly from the approved build (AppKit metrics, SDK 11 vs 27).
- `cacheDisplay` outside a window: if system colours come out light-mode in the PNG, ensure the `performAsCurrentDrawingAppearance` wrapper is inside `draw(_:)` and the view's `appearance` is set before rendering.
