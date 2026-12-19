# wavspec-spec

# Spec — WavSpec, an Audio Viewer App Built Without Xcode

Implementation: `~/Documents/Prototypes/wavspec`

## 0. How to use this spec

This spec is written so the app can be built again from nothing and come out very close to the working app.

- Sections 4 to 7 say what the app does and how it looks. Every number, colour, string and rule in them is taken from the working code. Keep them as written.
- Section 8 lists the files. How the code is split and named inside them is free.
- Section 9 and the two appendices give the build. `build.sh` and `Info.plist` are included whole and should be used as they are.
- Section 10 says how to tell it worked.

Wording to know: a **frame** is one sample across all channels when reading a file, and a spectrogram frame is the 2,048 samples behind one column. A **lane** is one row of the panel: one waveform and one spectrogram. A **slice** is one min/max pair of the waveform. All sizes are in points. In the view, y runs down from the top.

## 1. Question

Can I write my own audio viewer app from the ground up, and build it from the Command Line Tools (CLT) alone, so that it runs on any of my Macs: Apple silicon or Intel, macOS 15 or later?

Answer: yes on this Mac. A real Intel Mac, a real macOS 15 system and a second build machine are not yet tried (section 11).

## 2. Decisions already made

| Decision | Choice |
| --- | --- |
| Approach | New implementation in my own design. No code taken from any other app. |
| Name | WavSpec. Bundle ID `com.geoffbremner.wavspec`. |
| Mac target | Universal binary (arm64 + x86_64), minimum macOS 15.0. |
| Users | Geoff's own machines only. |
| Signing | Ad-hoc. No Developer ID, no notarization. |
| Xcode | Not installed and not to be installed. |
| UI toolkit | AppKit only. SwiftUI's `@State` needs a compiler plugin that only Xcode ships. |
| Dependencies | None. Apple frameworks only: AppKit, AVFoundation, Accelerate, Carbon. |
| Hotkey | Option-Space, fixed. |
| Views | Waveform above spectrogram, both always shown, one shared time axis. |
| Channels | A stereo file shows left and right separately, in the waveform and in the spectrogram. Any other channel count shows one lane of all channels together. |
| Sensitivity | The spectrogram shows down to −120 dB by default, adjustable with − and +, remembered. The aim: faint content is visible, so a band that holds nothing is plainly black (for example nothing above 22 kHz in a 48 kHz file). |
| Frequency scale | Logarithmic (default) or linear, switched with L, remembered. |
| Colours | The panel is grey. The spectrogram's own background is black, and so is the waveform's. Nothing outside a plot is black, so black in a spectrogram can only mean "analyzed, nothing there" and is never mistaken for missing high frequencies. |
| Playback | Starts as soon as the panel opens. |
| Meters | One per lane, on the right of the plot: RMS over 300 ms and peak, reset every second, on a 0 to −60 dBFS scale. Live with playback, with peak and RMS numbers. A red clip indicator behind the peak number after a clip. |
| Loudness | Integrated loudness (ITU-R BS.1770-4, the same as -2/-3 for mono and stereo) in LUFS and loudness range (EBU Tech 3342) in LU, for the whole file, in a small box right of the meters. |
| dBFS scales | Two: one beside the waveform rows, with guide lines, so the waveform's height can be read in dBFS, and one from 0 to −60 dBFS between the meter bars. |
| Header | File name and details line, centred. |
| Project folder | `~/Documents/Prototypes/wavspec`. |

## 3. Scope

In scope:

1. A menu-bar app that shows and plays the audio file selected in Finder.
2. One build script that outputs a universal `WavSpec.app` using CLT only.
3. A check the build runs by itself on each architecture, with no window.

Out of scope for v1:

- A settings window, a changeable hotkey, launch at login, self-update.
- Separate lanes for files with more than two channels. Selections, editing.
- Developer ID signing, notarization, DMG.
- Unit tests. `xctest` is not on CLT. The `--check` mode stands in.
- Linux, and macOS older than 15.

## 4. Behaviour

### 4.1 App

- Runs as a menu-bar app with no Dock icon: `LSUIElement` in `Info.plist`, and activation policy `accessory` set at launch.
- Does not quit when the panel closes.
- Status item: square length, image the SF Symbol `waveform`, accessibility description "WavSpec".
- Menu, in order:
  1. "Glance at Finder Selection", key equivalent Space with Option. It does what the hotkey does when the panel is hidden (section 4.2).
  2. Only if macOS refused the hotkey: a disabled line, "Option-Space is taken by another app".
  3. A separator.
  4. "Quit WavSpec", key equivalent Q.
- Files opened with the app (`open -a WavSpec file.wav`): the first one is shown in the panel. The rest are ignored. They can arrive before launching has finished, so the panel's controller is made together with the app delegate, not at the end of launching.

### 4.2 Hotkey

Option-Space, system-wide.

- Registered with Carbon: `InstallEventHandler` on the application event target for `kEventClassKeyboard` / `kEventHotKeyPressed`, then `RegisterEventHotKey` with key code 49 (`kVK_Space`), modifier `optionKey`, hotkey ID signature `WGLC` (0x57474C43), id 1.
- If `RegisterEventHotKey` does not return `noErr`, the app runs without a hotkey and shows the menu line from 4.1.
- The handler runs on the main thread.

| Panel | Finder selection | Result |
| --- | --- | --- |
| Hidden | A file | Show that file. |
| Hidden | Nothing | Show message M1. |
| Hidden | Not allowed | Show message M2. |
| Hidden | Other error | Show message M3. |
| Visible | A file different from the one shown | Show the new file. |
| Visible | The same file, nothing, or any error | Close the panel. |

### 4.3 Finder selection

Read with AppleScript through `NSAppleScript`, on the main thread:

```applescript
tell application "Finder"
    set chosen to selection
    if chosen is {} then return ""
    return POSIX path of ((item 1 of chosen) as alias)
end tell
```

| Outcome | Meaning |
| --- | --- |
| A non-empty string | The file, as a file URL. Only the first selected item is used. |
| An empty string | Nothing is selected. |
| Error number −1743 | The user has not allowed WavSpec to control Finder. |
| Any other error | Failed. The reason is the script's error message, or "Finder did not answer." if it has none. |

`Info.plist` must carry `NSAppleEventsUsageDescription`, or macOS blocks the request without asking.

### 4.4 Messages

Exact text. A line break is shown as ↩.

| # | When | Text |
| --- | --- | --- |
| M1 | Nothing selected | Select an audio file in Finder, then press Option-Space. |
| M2 | Not allowed | WavSpec is not allowed to ask Finder what is selected.↩Turn it on in System Settings > Privacy & Security > Automation > WavSpec > Finder. |
| M3 | Finder failed | Finder did not give its selection.↩*reason* |
| M4 | A file is being read | Reading *file name*... |
| M5 | A file could not be opened | Can't open *file name*.↩*the system's error description* |

A file that opens but holds no audio gives M5 with the reason "The file has no audio in it."

### 4.5 Panel

- An `NSPanel` subclass that can become key.
- Style: titled, closable, resizable, full-size content view. Title "WavSpec", hidden. Title bar transparent.
- Appearance fixed to `darkAqua`.
- Floating panel, level `floating`. Does not hide when the app deactivates. Not movable by its background. Not released when closed.
- Made 720 × 440, centred on the screen. Each time it goes from hidden to shown, it is sized to fill the visible frame of the main screen (`NSScreen.main`, else its own screen): the whole screen less the menu bar and Dock. While it is visible its size is left alone. Minimum size 420 × 300.
- Its content view is the one custom view of section 6.
- Showing it: activate the app (`NSApp.activate()`), make the panel key and bring it forward, make the view first responder.
- Closing it (Esc, the close button, or the hotkey): stop playback and the redraw timer, forget the shown file, then hide the app (`NSApp.hide`), which hands the keyboard back to the app that had it, usually Finder.

| Input | Does |
| --- | --- |
| Space (key code 49) | Play or pause |
| Left, Right (123, 124) | Move the playhead 5 seconds back or forward |
| Up (126) | Zoom in ×2, around the playhead if it is visible, else around the middle of the window |
| Down (125) | Zoom out ×2, around the same point |
| L (37) | Switch the spectrogram between logarithmic and linear |
| Click or drag | Move the playhead. Only the horizontal position counts: time = window start + window span × (x − plot left) ÷ plot width, held between 0 and the duration (the window is in section 6.9; at 1× it is the whole file). It works anywhere in the view, not only over the plots. The window does not move during a drag. Releasing the mouse turns follow on. |
| `=` / `+` (24), keypad `+` (69) | More sensitive: lower the spectrogram floor by 10 dB, to no less than −140 |
| `-` (27), keypad `−` (78) | Less sensitive: raise the floor by 10 dB, to no more than −80 |
| `0` (29) | Back to 1× |
| Pinch | Zoom × (1 + magnification), around the pointer's x |
| Command + scroll | Zoom × e^(vertical delta × 0.01) on a trackpad (precise deltas), × e^(vertical delta × 0.1) on a mouse wheel, around the pointer's x |
| Scroll without Command | Pan, only when zoomed. delta = the horizontal delta if it is at least as large as the vertical one, else the vertical; × 10 if not precise. Window start − delta ÷ plot width × span, so the audio moves with the fingers. Turns follow off. An event with no movement does nothing. |
| Esc (53) | Close |

Other keys are passed on. Scroll events are passed on while no file is shown.

"Around" a point means the time there stays at the same place on screen, as far as the ends of the file allow. The pointer's place is held between the plot's left and right edges.

**Follow** is scrolling playback (section 6.9). It is on for each newly shown file. A pan turns it off. Space, Left, Right and releasing the mouse after a click or drag turn it on again. Zoom keys and pinch leave it as it is. Left and Right, and Space when it starts playback, also centre the window on the playhead if the playhead is off screen, even while paused.

Zoom is not saved. Each newly shown file starts at 1×.

Saved choices, in the app's user defaults:

| Key | Value | Default |
| --- | --- | --- |
| `frequencyScale` | The string `logarithmic` or `linear` | `logarithmic` |
| `spectrogramFloorDB` | A number | −120 |

Each is saved when its key is pressed. Both are read once, when the panel is first made. A saved floor outside −140 to −80 is pulled back into that range.

### 4.6 Opening a file

1. Raise a counter. Stop any playback and the redraw timer. Remember the file as the one shown.
2. Show message M4 and show the panel.
3. Read the file on a background queue (user-initiated priority), as in section 5.
4. Back on the main thread: if the counter has moved on since step 1, drop the result. Otherwise load the player, show the result, start playing, and start a timer that redraws the view 60 times a second (added to the main run loop in the common modes).
5. If reading or loading fails, show message M5.

The counter is also raised when a message is shown and when the panel closes, so a slow read can never replace something newer. The timer runs until the next stop, including while paused.

Any file `AVAudioFile` can open is accepted: WAV, AIFF, MP3, M4A, FLAC, CAF and others.

### 4.7 Playback

- `AVAudioPlayer`, made from the file URL, with `prepareToPlay` called on load.
- Play or pause toggles between `play` and `pause`.
- A seek sets the player's time, held between 0 and the duration minus 0.01 s.
- At the end of the file the player stops by itself and its time returns to 0. Space then plays from the start.
- Stopping (on close, or before another file) stops the player and lets it go.

## 5. Reading a file

The file is read once, start to end, in chunks of 65,536 frames, in `AVAudioFile`'s processing format (32-bit float, one buffer per channel). Each chunk feeds the waveform and the spectrogram of every lane, and the loudness measurement (section 5.6), which uses the file's own channels, not the lanes. The spectrogram is made in both frequency scales in the same pass, so switching scale needs no second read.

- The frame count is `AVAudioFile.length`. A file with no frames, or a sample rate of 0, is an error.
- If the first chunk fails to read, that is an error.
- If a later chunk fails, or returns no frames, the read ends quietly with what it has. Some compressed files report more frames than they hold.
- The file may be replaced between being opened and being read. If its channel count is then different, that is an error, because everything was sized for the file as opened.

### 5.1 Lanes

| File | Lanes |
| --- | --- |
| Two channels | Two: `L` fed by the first channel, `R` fed by the second |
| One channel, or three and more | One, unnamed, fed by all channels |

Everything in 5.3 and 5.4 is done once per lane.

### 5.2 Details

| Value | Source |
| --- | --- |
| Duration | Frame count ÷ sample rate |
| Sample rate, channel count | Processing format |
| Bit depth | Bits per channel of the file's own format (`fileFormat`), only when that format is linear PCM and the value is above 0. Otherwise none. |
| Float | The float flag of the file's own format |

### 5.3 Waveform

- Frames per slice = frame count ÷ 128,000, rounded up, at least 1.
- Slice count = frame count ÷ frames per slice, rounded up. So at most 128,000: about 64,000 to 128,000 for long files, one per frame for very short ones. That is at most 1 MB per lane.
- The same slices draw every zoom level.
- A frame at position p belongs to slice p ÷ frames per slice, rounded down.
- Each slice keeps the lowest and the highest sample found in it, across the lane's channels (`vDSP_minv`, `vDSP_maxv`).
- Slices never reached are set to 0 and 0.

### 5.4 Spectrogram

| Setting | Value |
| --- | --- |
| Input | The lane's channels averaged to one |
| Spectrogram frame | 2,048 samples, multiplied by a Hann window (`vDSP_hann_window` with `vDSP_HANN_DENORM`) |
| Overview columns | Frame count ÷ 256 (rounded down), held between 64 and 1,200. Drawn at 1×. |
| Detail columns | Frame count ÷ 256 (rounded down), held between 64 and 19,200 (16 × 1,200, at least one column per point at 32× on the default panel). Zoomed views are drawn from it. When the two counts are equal, the detail picture is the overview picture, built once. |
| Column spacing | Frame count ÷ columns, as a fraction |
| Frame start | (column + 0.5) × spacing, rounded down, minus 1,024. So each frame is centred on the middle of its column. |
| File edges | Samples before the start of the file or past its end count as silence |
| Transform | `vDSP_fft_zrip` (radix 2, forward) on the 2,048 real samples, then squared magnitudes with `vDSP_zvmags`. This gives 1,024 bins. Bin width = sample rate ÷ 2,048. |
| Rows | 256 in each scale. Row 0 is the top (highest frequency). |
| Level kept | dB = 10 × log10(power ÷ 1,024² + 1e-15). Stored as one byte: (dB + 140) ÷ 140, held between 0 and 1, times 255, rounded down. So 0 is −140 dB or less and 255 is 0 dB. |

The divisor 1,024² makes a full-scale sine read 0 dB. It allows for the factor of 2 built into `vDSP_fft_zrip`, so the transform's output is not rescaled.

One transform per column fills that column in both pictures. Each row takes its level from a range of bins, first to last, and has a centre bin (a fraction):

| | Logarithmic | Linear |
| --- | --- | --- |
| Lowest frequency | The smaller of 30 Hz and a quarter of the highest | 0 Hz |
| Highest frequency | Half the sample rate | Half the sample rate |
| Row position | t = 1 − row ÷ 255 | — |
| Band, in bins | From lowest × (highest ÷ lowest)^(t − 1/510) to lowest × (highest ÷ lowest)^(t + 1/510), each ÷ bin width. The exponents are held between 0 and 1. | From (255 − row) × 4 to (256 − row) × 4 |
| First bin | Band start rounded up, held between 1 and 1,023 | Band start rounded up, held between 1 and 1,023 |
| Last bin | Band end rounded down, held between 1 and 1,023 | Band end rounded up, minus 1; at least the first bin, at most 1,023 |
| Centre bin | lowest × (highest ÷ lowest)^t ÷ bin width, held between 1 and 1,023 | The middle of the band, held between 1 and 1,023 |

Then, in both pictures:

- If the last bin is above the first, the row takes the strongest power among those bins.
- Otherwise (the low rows of the logarithmic picture), it blends two neighbouring bins: b = the centre bin rounded down, at most 1,022; power = power[b] × (1 − f) + power[b + 1] × f, where f is the centre bin minus b.
- Bin 0 is never used: `vDSP_fft_zrip` packs DC and Nyquist together in it.

Columns are worked out as the samples arrive, so the file is never held in memory whole. Each lane keeps the samples no column has used yet, starting with 1,024 samples of silence that stand for the time before the file. After each chunk, every column whose 2,048 samples have all arrived is analyzed, and samples no later column needs are dropped. At the end of the file the remaining columns are analyzed with silence filling what is missing.

Everything above applies to the overview and the detail picture alike, each with its own column count. Rows and levels are the same in both. To keep long files quick, each bin's level byte may be worked out once per column with vForce (`vvlog10f`); a row that takes the strongest of several bins then takes the highest of their bytes. A row that blends two bins works from the powers.

Each detail picture, per lane and per scale, gets a **max-pooled pyramid**, made on the reading thread:

- Level 0 is the detail picture itself.
- Level k + 1, column j, holds for each row the higher of level k's columns 2j and 2j + 1 (just 2j when there is no 2j + 1). It has half as many columns as level k, rounded up.
- The last level is the first with 64 columns or fewer.

A long stereo file takes about 44 MB for all its pictures.

### 5.5 Meter levels

Done in the same pass, once per lane, with the lane's channels combined as in 5.4:

- Every 1/60 s of file time (at t = n ÷ 60), store two values:
  - RMS: the square root of the mean of the squared samples in the 300 ms ending at t (0.3 × sample rate samples). Samples before the start of the file count as silence.
  - Block peak: the largest absolute sample between (n − 1) ÷ 60 and n ÷ 60.
- Each value is one 32-bit float. Nothing else is kept.

### 5.6 Loudness

Done in the same pass, once for the whole file:

- **Integrated loudness** in LUFS, to ITU-R BS.1770-4. For mono and stereo, BS.1770-2, -3 and -4 give the same result.
- **Loudness range** (LRA) in LU, to EBU Tech 3342.

It is measured on the file's own channels, not on the lanes, which average channels together. Both are single values for the whole file; they do not follow the playhead.

**Channel weights.** The channel order is assumed, not read from the file. A mono file is one channel of weight 1.0, with no dual-mono adjustment.

| Channels | Weights |
| --- | --- |
| 1 or 2 | All 1.0 |
| 5 (L R C Ls Rs) | 1, 1, 1, 1.41, 1.41 |
| 6 (L R C LFE Ls Rs) | 1, 1, 1, 0, 1.41, 1.41 |
| Any other count | All 1.0 |

**K-weighting.** Two second-order filters per channel, a high shelf and then a high-pass, with coefficients for any sample rate fs (libebur128's derivation; at 48 kHz they are the BS.1770 table):

```
// Stage 1: high shelf
f0 = 1681.974450955533; G = 3.999843853973347; Q = 0.7071752369554196
K  = tan(π·f0/fs); Vh = 10^(G/20); Vb = Vh^0.4996667741545416
a0 = 1 + K/Q + K²
b0 = (Vh + Vb·K/Q + K²)/a0;  b1 = 2(K² − Vh)/a0;  b2 = (Vh − Vb·K/Q + K²)/a0
a1 = 2(K² − 1)/a0;           a2 = (1 − K/Q + K²)/a0

// Stage 2: RLB high-pass
f0 = 38.13547087602444; Q = 0.5003270373238773
K  = tan(π·f0/fs); d = 1 + K/Q + K²
b0 = 1; b1 = −2; b2 = 1;  a1 = 2(K² − 1)/d;  a2 = (1 − K/Q + K²)/d
```

- Both run in `Double`, direct form II transposed: y = b0·x + s1; s1 = b1·x − a1·y + s2; s2 = b2·x − a2·y. Their state carries across chunks, and is held in local variables during a chunk so that the loop works in registers. After each chunk, a state value smaller than 1e-25 in size is set to 0, to avoid slow denormals. A channel of weight 0 is not filtered.

**Segments.** Segment k covers file frames floor(k × fs ÷ 10) up to, not including, floor((k + 1) × fs ÷ 10). For each, keep its energy (over the channels, weight × the sum of the squared filtered samples) and its frame count. Only complete segments count: frames after the last one that fits in the frame count are ignored. If the read ends early, the segments completed so far are used.

**Blocks.** A block of m segments, one starting at each segment where m fit, has power p = the sum of their energies ÷ the sum of their frame counts. Its loudness is L(p) = −0.691 + 10 × log10(p), which is −∞ for p = 0. Every mean below is the plain mean of block powers.

**Integrated** (m = 4: 400 ms blocks every 100 ms, 75% overlap):

1. With no block (fewer than 4 segments) there is no value.
2. A = the blocks with L(p) > −70. If A is empty the value is −∞.
3. B = the blocks of A with L(p) > L(mean of A) − 10.
4. Integrated loudness = L(mean of B).

**Range** (m = 30: 3 s blocks every 100 ms):

1. With no block (fewer than 30 segments) there is no value.
2. A = the blocks with L(p) > −70. If A is empty the value is 0.
3. v = L(p) of the blocks of A with L(p) > L(mean of A) − 20, sorted from low to high. If v is empty the value is 0.
4. With n values in v, counted from 0: low = v[(n − 1) × 0.10 + 0.5, rounded down] and high = v[(n − 1) × 0.95 + 0.5, rounded down]. Range = high − low.

## 6. Drawing

One custom view draws everything. Its origin is the top left. It is fixed to the `darkAqua` appearance, as the panel is, so the panel looks the same in light and dark mode and system text colours come out light.

| Part | Colour |
| --- | --- |
| Surround (the whole view, behind everything) | Grey, white 0.27 |
| Waveform backing | Black |
| Spectrogram at or below the floor | The first colour stop, near black (section 6.5) |
| Around and between spectrogram rows | The grey surround. No backing is drawn. |
| Waveform bars not yet played | Teal (red 0.30, green 0.70, blue 0.68) |
| Waveform bars played | Blue (red 0.30, green 0.58, blue 1.00). A fixed colour, not the system accent. |
| Playhead | White |
| Meter fill (RMS) | System accent colour (`controlAccentColor`) |
| Meter track, behind the fill | Light grey, white 0.66 |
| Meter peak tick | White |
| Meter readouts | Peak amber (1.00, 0.78, 0.20), RMS `controlAccentColor` |
| Clip indicator | Red (0.86, 0.16, 0.16), behind the peak readout; the peak number turns white while it shows |
| Loudness box | Grey, white 0.20, corner radius 5 |
| Loudness values | `labelColor` |
| Loudness title, captions and units | `secondaryLabelColor` |
| dBFS labels and ticks, waveform and meter scales | `secondaryLabelColor` |
| Waveform guide lines | White at 10% |
| File name | `labelColor` |
| Details line, footer, messages | `secondaryLabelColor` |

### 6.1 Layout

W and H are the view's width and height.

| Part | Place |
| --- | --- |
| File name | x 16, y 14, width W − 32, height 20. 14 pt semibold, centred, truncated in the middle. |
| Details line | x 16, y 36, width W − 32, height 16. 11 pt regular, centred. |
| Plot area | x 16, y 64, width W − 184, height H − 104 (each at least 1). So its right edge is at x W − 168. |
| Waveform area | The top of the plot area, full width. Height = (plot height − 12) ÷ 3. |
| Spectrogram area | From 12 below the waveform area to the bottom of the plot area, full width. |
| Lane rows | Each area is split into equal rows, one per lane, `L` above `R`. Gap 4 between waveform rows, 6 between spectrogram rows. One lane takes the whole area. |
| Footer | Text drawn at y = H − 28. 11 pt, fixed-width digits (`monospacedDigitSystemFont`). |
| Waveform scale | Beside the waveform rows only. Ticks start at the plot's right edge and point right. Labels are in a box 20 wide, 6 right of that edge. |
| L meter bar | x W − 138, width 11, from the top of the plot area to its bottom. A single lane uses this position. |
| Meter scale | x W − 127, width 24, from the top of the plot area to its bottom, between the two bar positions. |
| R meter bar | x W − 103, width 11, from the top of the plot area to its bottom. |
| Loudness box | x W − 76, y 64 (the top of the plot area), width 60, height 106 (or the plot height, if less). Section 6.10. |
| Peak readout | Above each meter bar: box 34 wide, centred on the bar, y 52, height 11. 9 pt bold, fixed-width digits, centred, clipped, amber. Red rounded box (radius 3) behind it after a clip, section 6.8. |
| RMS readout | Below each meter bar: box 34 wide, centred on the bar, from 1 below the plot area, height 11. 9 pt bold, fixed-width digits, centred, clipped, `controlAccentColor`. |

The waveform area sits on a black backing: the area made 4 taller at the top and at the bottom, the same width, corner radius 4. The spectrogram rows have no backing: each picture is drawn straight onto the grey surround, so its edges are exactly the edges of what was analyzed.

Drawing order: surround, header, waveform backing, waveform guide lines, then for each lane its waveform and its spectrogram, then the waveform scale, the meters with their readouts and the meter scale, then the loudness box, then the position bar (only when zoomed, section 6.9), then the playhead, then the footer.

### 6.2 Messages

A message (section 4.4) is drawn alone on the surround, with no header, plots or footer. 13 pt regular, left-aligned, wrapped, in a box inset 24 from the left and right edges, centred vertically.

### 6.3 Details line

Parts joined by a middle dot with two spaces either side. Example: `0:08  ·  24-bit  ·  44.1 kHz  ·  stereo  ·  WAV`

| Part | Rule |
| --- | --- |
| Length | `m:ss`, or `h:mm:ss` from one hour. Seconds are rounded down. Minutes are not padded; seconds (and minutes after hours) are two digits. |
| Bit depth | `24-bit`, or `32-bit float` when the float flag is set. Left out when the file has none. |
| Sample rate | In kHz, then ` kHz`. Whole numbers with no decimals (`48`), others with one (`44.1`). |
| Channels | `mono`, `stereo`, or `N channels` |
| Kind | The file extension in capitals. Left out if there is none. |

The same length format is used in the footer.

### 6.4 Waveform

Drawn in each lane's waveform row.

- Columns = the row's width, rounded down. Bars are 1 wide, one per point.
- Bars sit on a grid of columns counted from time 0, so a bar's contents do not change as the view scrolls; it only moves by whole points. Column time = window span ÷ columns. Visible slices = slices ÷ zoom. First bar g0 = window start ÷ column time, rounded down. Shift = (g0 × column time − window start) ÷ column time, rounded (0 or −1).
- For k from 0 to columns, bar g = g0 + k is drawn at row left + k + shift, if that is at least row left and less than row left + columns.
- The slices under bar g run from g × visible slices ÷ columns, rounded down, to (g + 1) × visible slices ÷ columns, rounded down, minus 1, and at least the first of them. Multiply before dividing. Both are held to the slices there are; a bar whose first slice is past the last one is not drawn. At 1× bar g is column g and covers g × slices ÷ columns to (g + 1) × slices ÷ columns − 1 (whole-number division).
- low = the lowest of those slices' lows, and no higher than 0. high = the highest of their highs, and no lower than 0. Both are held to ±1.
- The bar runs from row middle − high × row height ÷ 2 down to row middle − low × row height ÷ 2, and is at least 1 tall.
- Bars with g below time played ÷ column time, rounded, use the played blue, the rest teal (section 6).
- The lane name is drawn last (section 6.6).

### 6.5 Spectrogram

Each lane's levels in the current scale become an image, one pixel per column and row, row 0 at the top. The image is 8 bits per channel, device RGB, no alpha. At 1× the overview picture's image is drawn stretched to its row with high interpolation. These images are remade when the file, the scale or the floor changes, not on every redraw.

When zoomed, the picture comes from the pyramid of section 5.4:

- Level: the lowest k where level k's columns ÷ zoom is at most 2 × the row's width rounded down (the last level if none).
- Seconds per column = duration × 2^k ÷ detail columns. The window runs from column c0 = start ÷ seconds per column to c1 = (start + span) ÷ seconds per column.
- The columns from c0 rounded down to c1 rounded up minus 1, held inside the level, become an image with the same colour table.
- The part from c0 to c1, fractions included, is drawn into the row with high interpolation. So scrolling moves smoothly between pixels while the columns stay fixed in time, with no shimmer.
- Each lane keeps its last such image and remakes it only when the level, first or last column changes, or when the images above are remade.

The marks and lane name are drawn the same at every zoom.

Level to colour: a byte stands for dB = −140 + byte ÷ 255 × 140. The view shows a window of 90 dB starting at the floor (−120 by default, so −120 to −30 dB). Place in the window = (dB − floor) ÷ 90, held between 0 and 1. Colour is blended in a straight line between five evenly spaced stops:

| Place in the window | Red | Green | Blue |
| --- | --- | --- | --- |
| 0% (the floor and below) | 0.00 | 0.00 | 0.03 |
| 25% | 0.04 | 0.12 | 0.40 |
| 50% | 0.07 | 0.38 | 0.72 |
| 75% | 0.22 | 0.76 | 0.76 |
| 100% (the top and above) | 0.88 | 1.00 | 0.96 |

Frequency marks, drawn over each picture at its left edge. There are two kinds:

| Kind | Marks |
| --- | --- |
| Top marks, both scales | 24k and 22k, each only when it is at or below the picture's highest frequency. So a 48 kHz file shows both (24k is its very top), a 44.1 kHz file shows 22k only, and a 96 kHz file shows both part-way up. These are where 48 kHz and 44.1 kHz audio top out, so they show at a glance whether a file's content stops short. |
| Other marks, logarithmic | 100, 1k, 10k, 20k |
| Other marks, linear | Every whole step below the highest frequency. Step = 2 kHz when the highest is under 12 kHz, 5 kHz under 30 kHz, 10 kHz under 60 kHz, otherwise 20 kHz. |

- Height of a frequency, 0 at the bottom of the row and 1 at the top: logarithmic = log(f ÷ lowest) ÷ log(highest ÷ lowest); linear = f ÷ highest.
- A mark at height h has y = row bottom − h × row height. It is a tick and a label.
- Tick: 5 wide and 1 tall at the row's left edge, at y (or 1 above the row's bottom if lower), white at 35% strength. The tick is always at the true height.
- Label: drawn at x = row left + 8. Its natural top is y − 6. A label must stay inside the row: its top no higher than 1 below the row's top, no lower than 12 above the row's bottom.
- Labels: 9 pt medium, outlined (section 6.6). Below 1,000 the number as it is (`100`). From 1,000, thousands and a `k` (`5k`, `22k`).

Placing, in this order:

1. Top marks, 24k then 22k. Each is always labelled. The label's top is its natural top, pulled inside the row, and then moved down if needed so it is at least 10 below the top-mark label before it. (It is left out only if that pushes it past the bottom of the row.) So on a 48 kHz file `24k` sits at the top of the row with `22k` just under it; in the logarithmic scale the two ticks are only a few points apart and the `22k` label sits a little below its tick.
2. Other marks, from the highest down. Each is drawn only if its label fits at its natural top: inside the row, and at least 10 from the top of every label already placed. So `20k` gives way to the top marks when they are close, and a short row (a stereo lane, or a small panel) shows fewer marks.

### 6.6 Lane names and outlined text

- A named lane shows `L` or `R` in the top right corner of its waveform row and of its spectrogram row: 9 pt bold, outlined, its right edge 4 inside the row's right edge, its top 2 below the row's top. A single lane has no name.
- Outlined text is white, over a dark edge: the same text drawn first in black at 70% strength, shifted by 1 in each of the eight directions around it. It stays readable over both dark and bright parts of a picture.

### 6.7 Playhead and footer

- Time played is held between 0 and the duration. Window fraction = (time played − window start) ÷ window span. At 1× this is the played fraction of the file.
- Playhead x = plot left + plot width × window fraction, rounded. It is drawn only when the time played is inside the window (always at 1×, whatever rounding says about the window's ends). It is a white line 1 wide, drawn twice: over the waveform backing (from 4 above the waveform area to 4 below it), and over the spectrogram area (exactly its height, across the gap between lanes too).
- Footer left, at x 16: `played / duration`, for example `0:02 / 0:08`. When zoomed, four spaces and the zoom follow: `0:02 / 0:08    4×`. The zoom has no decimals when within 0.05 of a whole number, else one (`5.7×`).
- Footer right, its right edge 16 inside the view's right edge: the hint below, drawn only when its width plus 140 is less than W. If it does not fit, the shorter hint without the zoom part is tried by the same rule. If neither fits, none is drawn.

Hint, with four spaces between parts:

```
Space: play    ← →: skip 5 s    − +: sensitivity (−120 dB)    L: linear    ↑ ↓: zoom    Esc: close
```

Shorter hint:

```
Space: play    ← →: skip 5 s    − +: sensitivity (−120 dB)    L: linear    Esc: close
```

The number is the current floor as a whole number. The L part names the scale it would switch to: `linear` while showing logarithmic, `log` while showing linear.

### 6.8 Meters and dBFS scales

Levels are in dBFS: dB = 20 × log10(amplitude), with full scale = 1.0. Silence is shown as the bottom of the meter.

Meter, one per lane:
- Scale 0 to −60 dBFS, linear in dB. Height from the bottom = (dB + 60) ÷ 60, held between 0 and 1.
- RMS: a solid bar from the bottom, to the RMS value at the playhead (section 5.5).
- Peak: a white tick 2 pt tall, across the bar's width, at the peak value. The peak at the playhead is the largest block peak from the start of the current whole second up to the playhead. When the second changes, the peak starts again from the live value.
- Values are read from the stored table at the nearest time to the playhead, so the meter follows playback and holds still when paused.
- Readout: the peak and RMS above, in dBFS, as text: the peak above the bar in amber, the RMS below it in the accent colour, both bold. One decimal, U+2212 minus, `+` above 0 dBFS, `0.0` for anything that rounds to zero, `−∞` for silence or below −99.95. The numbers change once a second. During second s (s ≥ 1) they show the second before, with the values the bar showed as that second ended: the peak is the highest block peak from (s−1)·60+1 to s·60, and the RMS is the RMS at s (indices stay within the table). Before 1 s they show the live values. The bar and its peak tick stay live.
- Clip indicator: a lane clips when a block peak is at least 10^(−0.05 ÷ 20), about 0.99426, so it would read `0.0` or above. (Full-scale integer audio can decode to just under 1.0.) Its peak readout box is then filled red, corner radius 3, behind the number, and the number turns white. It is at full strength for 2.5 s from the latest clipped block at or before the playhead, then fades linearly to nothing over 0.5 s, the number blending back to amber with it. A new clip starts the 3 s again. It never blinks. It is worked out from the stored table at the playhead, like the bar, not once a second: it lights as the playhead reaches the clip (the number may follow up to 1 s later), holds while paused and follows seeks. Each lane has its own. The RMS readout does not change.

Waveform scale, beside each lane's waveform row:
- Marks: 0, −1, −2, −3, −4, −6, −8, −10, −12, −15, −18, −24, −30 and −40 dBFS. A mark sits where the waveform's linear amplitude reaches it, 10^(dB ÷ 20) × row height ÷ 2 above and below the middle of the row. So 0 dBFS is exactly the top and bottom of the row, and −6 dBFS is about half way to the middle.
- Labels are offered to the marks in this order: 0, −6, −12, −3, −18, −24, −30, −1, −2, −4, −8, −10, −15, −40. They are placed in two passes over all the waveform rows, top row first, and every label centre must be at least 9 from every centre already placed, in any row.
  1. Top halves. A label is placed if its centre, the mark's position, is from 0.5 above the row's top to 5 above its middle.
  2. Bottom halves, for the marks the row has not labelled in its top half. The centre must be from 5 below the row's middle to 0.5 below its bottom.
- At 720 × 440 each stereo row shows 0 and −6 above the middle and −12 and −3 below. A mono row shows 0, −6, −12 and −3 above and −18, −1, −4 and −8 below.
- Label text: 8 pt, left-aligned, clipped, in a box 20 wide and 10 tall, 6 right of the plot, centred on the mark's height.
- Ticks are 1 tall, start at the plot's right edge, and are at the mark's position rounded to a whole point, but no lower than 1 above the row's bottom. A mark labelled on either half has a tick 4 wide on both halves. Any other mark has a tick 2 wide, left out on a half where it would be less than 2 from the middle or from a tick already drawn there. Labelled ticks are placed first, then the rest in mark order.
- Guide lines: for each labelled mark except 0, a line 1 tall across the whole row at the height of its ticks, on both halves, white at 10%. They are drawn under the waveform bars, so they show only on the black.

Meter scale, between the meter bars:
- Linear in dB, like the bars: the mark for −n dBFS is n × plot height ÷ 60 below the top of the plot, for n = 0 to 60.
- Ticks are 1 tall, at that height rounded to a whole point, but no lower than 1 above the bottom. Width 4 when n is a multiple of 6, 3 for other multiples of 3, and 2 for the rest. The 2 wide ticks are drawn only when 1 dB is at least 3 tall.
- Each tick points right from the left edge of the strip. With two lanes, a matching tick also points left from the right edge.
- Labels every 6 dB, 0 to −60: 8 pt, centred across the strip, clipped, in a box 10 tall centred on the mark's height. A label whose centre is less than 10 below the last one placed is left out.

### 6.9 Zoom and scrolling

The waveform and the spectrogram zoom together, in time only. The frequency and amplitude axes, the meters and the header do not change. At 1× the panel looks as it does unzoomed (unzoomed layout). Zoom changes neither dBFS scale.

- Zoom is a continuous factor from 1 to the largest zoom = frame count ÷ 1,024, held between 1 and 32. So at least 1,024 frames are always visible. A result below 1.0001 becomes exactly 1.
- The window is the visible part of the file: from start to start + span, where span = duration ÷ zoom. Start is held between 0 and duration − span.
- **Scrolling playback.** On each redraw, when follow is on (section 4.5), the view is zoomed, the file is playing and the mouse is not down: if the playhead is outside the window, the window is centred on it; otherwise start = the larger of start and time played − span ÷ 2. Then start is held in range. So the playhead travels right until it reaches the middle, then the audio scrolls under it. Near the end of the file the window stops and the playhead runs on to the right edge.
- **Position bar**, only when zoomed. In the gap between the waveform and spectrogram areas: y = waveform area bottom + 6, 3 tall, across the plot width. The track is white at 15% strength. The thumb is white at 60%, from plot left + plot width × start ÷ duration to plot left + plot width × (start + span) ÷ duration, at least 2 wide and kept inside the track.

The bars, picture, playhead and footer when zoomed are described in 6.4, 6.5 and 6.7.

### 6.10 Loudness box

A small box right of the meters, beside the waveform and spectrogram, showing the two values of section 5.6. It does not change with playback or zoom. It is a rounded rectangle (radius 5), grey, white 0.20. Each line is centred and clipped, in a rectangle from 2 inside the box's left edge to 2 inside its right edge. Drawing is clipped to the box.

| From the box's top | Height | Text | Font | Colour |
| --- | --- | --- | --- | --- |
| 6 | 10 | `LOUDNESS` | 8 pt semibold | `secondaryLabelColor` |
| 22 | 10 | `Integrated` | 8 pt | `secondaryLabelColor` |
| 33 | 16 | The integrated loudness | 13 pt bold, fixed-width digits | `labelColor` |
| 49 | 10 | `LUFS` | 8 pt | `secondaryLabelColor` |
| 65 | 10 | `Range` | 8 pt | `secondaryLabelColor` |
| 76 | 16 | The loudness range | 13 pt bold, fixed-width digits | `labelColor` |
| 92 | 10 | `LU` | 8 pt | `secondaryLabelColor` |

- Integrated: written like a meter readout (section 6.8): one decimal, U+2212 minus, `+` above 0, `0.0` for anything that rounds to zero, `−∞` for −∞ or below −99.95. `—` (U+2014) when there is no value (a file shorter than 400 ms).
- Range: one decimal. `—` when there is no value (a file shorter than 3 s). `0.0` when no 3 s block passes the gates.

## 7. Command-line modes

The app binary checks its arguments before starting the app. With exactly these arguments it does one job, shows no window, and exits. With anything else it starts the app.

| Command | Does |
| --- | --- |
| `WavSpec --check <audio> <png>` | Reads the file, plays 0.5 s of it at zero volume, draws the view into the PNG. Logarithmic scale. |
| `WavSpec --check <audio> <png> linear` | The same, with the linear scale. |
| `WavSpec --icon <folder>` | Writes the ten PNGs of an `.iconset` into the folder. |

### 7.1 `--check`

1. Read the file as in section 5. On failure print `FAIL read: <reason>` and exit 1.
2. Print `read: <details line>, <N> lane(s), <ms> ms`, where ms is how long the read took.
3. For each lane print one line: its name (or `all`), its slice count, its loudest sample (the larger of the highest high and minus the lowest low), and for the chosen scale the overview picture's size, the detail picture's size and number of pyramid levels (`detail 19200x256 (10 levels)`), its frequency range and its strongest level in whole dB.
   Then for each lane print `meter <name or all> at <t> s: peak <readout>, rms <readout> dBFS, clip <on|off>`: the once-a-second meter readout (section 6.8) at a third of the duration, with t to two decimals, and whether the clip indicator shows then. These lines do not affect the exit status.
   Then print `loudness: integrated <value> LUFS, range <value> LU`, the two texts of section 6.10. It does not affect the exit status.
4. Load the player (on failure print `FAIL play: <reason>` and exit 1), set its volume to 0, play, run the run loop for 0.5 s, and print whether it started and how far it got.
5. Make the view at 720 × 440 with the chosen scale, the default floor of −120 (saved choices are not read) and the playhead fixed at a third of the duration. Draw it into a bitmap and write the PNG. Print `draw: <png>`. Then zoom to 8× (or the largest zoom, if less) centred on the playhead, and write a second PNG named like the first without its extension, plus `-zoom.png`. Print `draw: <path> (zoom <z>×)`. If either PNG fails, exit 1.
6. Exit 0 only when all of these hold: the loudest sample of some lane is above 0, the strongest stored level of some lane is above 0 (that is, above −140 dB), playback started, and the playhead moved or the file is shorter than 0.6 s. Otherwise exit 1.

### 7.2 `--icon`

Ten PNGs, each a square bitmap with alpha:

| File | Pixels | File | Pixels |
| --- | --- | --- | --- |
| `icon_16x16.png` | 16 | `icon_16x16@2x.png` | 32 |
| `icon_32x32.png` | 32 | `icon_32x32@2x.png` | 64 |
| `icon_128x128.png` | 128 | `icon_128x128@2x.png` | 256 |
| `icon_256x256.png` | 256 | `icon_256x256@2x.png` | 512 |
| `icon_512x512.png` | 512 | `icon_512x512@2x.png` | 1024 |

With s the side in pixels:

- Tile: the square inset by 9% of s on every side, corner radius 19% of s, filled dark blue (red 0.10, green 0.13, blue 0.22). Outside it is transparent.
- Seven bars, teal (0.38, 0.86, 0.80), with heights 0.22, 0.48, 0.80, 0.56, 0.34, 0.64, 0.26.
- The bars share 72% of the tile's width, starting 14% of the tile's width in from its left. Each bar's step is that width ÷ 7. A bar is 60% of a step wide and starts 20% of a step into its step.
- A bar's height is the tile's height × 0.72 × its value, centred on the tile's middle. Its corners are rounded by 30% of a step.

## 8. Files

| File | Job |
| --- | --- |
| `Sources/main.swift` | Entry point: the command-line modes, else start the app |
| `Sources/AppDelegate.swift` | Menu-bar item, hotkey, what Option-Space does |
| `Sources/Hotkey.swift` | The system-wide hotkey |
| `Sources/FinderSelection.swift` | Asks Finder for the selected file |
| `Sources/AudioReader.swift` | Reads a file once into details and, per lane, waveform slices and spectrograms, and feeds the loudness measurement |
| `Sources/Spectrum.swift` | The transform behind one spectrogram column, the row tables, the marks |
| `Sources/Meter.swift` | Per-lane RMS and block-peak tables, reading them at the playhead, and the clip indicator's strength |
| `Sources/Loudness.swift` | Integrated loudness and loudness range for the whole file, and their text |
| `Sources/Zoom.swift` | The zoom and scroll window, and the spectrogram pyramid |
| `Sources/Player.swift` | Playback |
| `Sources/PanelController.swift` | The floating panel and its state |
| `Sources/GlanceView.swift` | All drawing, keys, clicks, scrolls and pinches |
| `Sources/Checks.swift` | `--check` and `--icon` |
| `Info.plist` | Bundle values (appendix B) |
| `build.sh` | The build (appendix A) |
| `README.md` | Build, keys, layout |

About 1,900 lines of Swift in all. All of it is plain AppKit code with no property-wrapper macros, so it compiles on CLT.

## 9. Build

Needs: a Mac with Apple's Command Line Tools (`xcode-select --install`). Nothing else. No Xcode, no package manager, no downloads.

One command: `./build.sh` (the file must be executable).

| Setting | Effect |
| --- | --- |
| `ARCHS=arm64 ./build.sh` | Builds one architecture. Default: `arm64 x86_64`. |
| `CHECK_AUDIO=<file> ./build.sh` | The file used by the check. Default: `/System/Library/Sounds/Glass.aiff`. |

What the script does in place of Xcode:

| Step | How |
| --- | --- |
| Tools | Stops with an install hint if the SDK, `swiftc`, `lipo`, `otool`, `codesign`, `iconutil` or `plutil` is missing. |
| Compile | For each architecture: `xcrun swiftc -sdk <macOS SDK> -target <arch>-apple-macos15.0 -swift-version 5 -O -whole-module-optimization -module-name WavSpec Sources/*.swift` |
| Universal | `lipo -create` joins the binaries. |
| Bundle | Makes `Contents/MacOS` and `Contents/Resources` by hand. Copies `Info.plist` and checks it with `plutil -lint`. Writes `PkgInfo` as `APPL????`. |
| Icon | Runs the new binary with `--icon`, then `iconutil -c icns`. No `actool`, which does not run on CLT. |
| Signing | `codesign --force --sign -`, then `codesign --verify --deep --strict`. |
| Check | For each architecture: confirms `minos 15.0` with `otool -l`, then runs `--check` with `arch -<arch>`. A slice this Mac can't run is skipped with a note: x86_64 on Apple silicon without Rosetta, or arm64 on an Intel Mac. |
| Output | The app is assembled in `build/work/` and moved to `build/WavSpec.app` only after every step passes. A failed build leaves the last good app in place. |

`-swift-version 5` is deliberate: the code is not written for Swift 6's strict concurrency checks.

Built with: Swift 6.4, macOS 27.0 SDK, on macOS 27.2.1 (Apple silicon, Rosetta installed). The build gave no warnings.

## 10. Pass criteria

| # | Check | Pass when | Result |
| --- | --- | --- | --- |
| 1 | Build | `./build.sh` exits 0 on a Mac where `xcode-select -p` is `/Library/Developer/CommandLineTools`. | Pass on this Mac. Not tried on a new Mac (section 11). |
| 2 | Universal | `lipo -archs` on the app binary prints `x86_64 arm64`. | Pass |
| 3 | Minimum OS | Both slices show `minos 15.0`. `LSMinimumSystemVersion` is 15.0. | Pass |
| 4 | Signature | `codesign --verify --deep --strict` passes. Ad-hoc, bundle ID `com.geoffbremner.wavspec`. | Pass |
| 5 | Self-check, arm64 | `--check` exits 0. | Pass (AIFF, WAV, M4A) |
| 6 | Self-check, x86_64 | `--check` exits 0 under `arch -x86_64`. | Pass under Rosetta |
| 7 | Frequency and time axes | Test file T1 shows each tone on its mark and at its time in the `--check` PNG, the same in both lanes. | Pass |
| 8 | Missing top band | Test file T2 shows a black strip above about 21 kHz in the linear `--check` PNG. Test file T3 shows none. | Pass |
| 9 | Stereo lanes | Test file T4 shows the 1 kHz tone only in the `L` rows and the sweep only in the `R` rows. T2, a mono file, shows one unnamed row. | Pass |
| 10 | Sensitivity | The faint 21 kHz tone in T4 is visible as a line in the `L` picture. | Pass (faint […] both scales) |
| 11 | Level scale | `--check` reports the left lane of T4 (a tone of amplitude 0.5, which is −6 dB) as about −6 dB. | Pass (reports −7) |
| 12 | Black only in plots | In the `--check` PNG of T4 the surround, the gap between the two spectrogram rows and the strip between waveform and spectrogram are grey. Black appears only in the waveform backing and inside spectrogram pictures. | Pass |
| 12a | 22k and 24k marks | T2 and T4 (48 kHz) show `24k` and `22k` in every spectrogram row, in both scales. T1 (44.1 kHz) shows `22k` and no `24k`. In the linear picture of T2 the black strip runs from just above `20k` up to `24k`, taking in the `22k` mark. | Pass |
| 13 | Bad input | `--check` on a non-audio file prints a failure and exits 1. | Pass |
| 14 | Hand: hotkey and panel | Option-Space shows the panel for a file selected in Finder, after the one-time permission prompt. Audio is heard. Space, arrows, L, click, drag and Esc work. − and + change the picture. | Final build run by hand and approved. The single items were not ticked off one by one. |
| 15 | Hand: Intel slice | Check 14 with the app started by `arch -x86_64 build/WavSpec.app/Contents/MacOS/WavSpec`. | Not run |
| 16 | Transfer | A zip of the app, copied to a second Mac, opens after the first-launch Gatekeeper step. | Deferred. No second Mac tried. |
| 17 | Meters | Hand: each lane's meter moves with playback, holds when paused, its peak restarts each second, and the waveform dBFS labels sit beside the waveform rows and the meter scale between the bars. | Not run |
| 18 | Zoom PNG | T1's `-zoom.png` shows only the 100 Hz tone in both lanes, the playhead in the middle, and the position bar thumb about 1/8 wide, its middle 1/3 of the way across. | Pass on x86_64 |
| 19 | Hand: zoom and scroll | On T5. Up three times while playing: the audio scrolls and the playhead sits in the middle. Down zooms out and `0` returns to 1×. Pinch and Command-scroll zoom at the pointer. A two-finger swipe pans and stops the follow; Space brings it back. Clicking or dragging while zoomed seeks to the time under the pointer. Near the end of the file the playhead runs to the right edge. | Not run |
| 20 | dBFS scales | In the `--check` PNG of T4 the waveform labels are 0 and −6 on the upper half and −3 and −12 on the lower half of each row, left of the meters, with faint guide lines at those levels. The meter scale between the bars is labelled 0 to −60 every 6 dB. T2 (mono) shows 0, −3, −6, −12 above the middle and −1, −4, −8, −18 below. | Pass on x86_64 |
| 21 | Meter readout | In the `--check` PNG of T4 the L meter shows about −6.0 above and −9.0 below, the R meter about −20.0 above and −23.0 below, clear of the waveform scale, the details line and the footer. `--check` prints the same numbers. Hand: the numbers change once a second; the peak number is amber and both are bold; they hold when paused. | PNG and printed numbers: pass on x86_64. Hand: not run. |
| 22 | Clip indicator | In the `--check` PNG of T6 the L peak readout has the red box with a white `0.0`, and the R readout has none. `--check` prints `clip on` for L and `clip off` for R. T4 prints `clip off` for both and looks unchanged. Hand: playing T6, L lights red at about 0.95 s, stays about 3 s including the fade, and holds when paused. | PNG and printed values: pass on x86_64. Hand: not run. |
| 23 | Loudness | `--check` prints `integrated −23.0 LUFS, range 0.0 LU` for T7 (each ±0.1) and `integrated −22.6 LUFS, range 10.0 LU` for T8 (integrated ±0.1, range ±1 per EBU Tech 3342). In the `--check` PNG of T7 the loudness box sits right of the R meter, clear of the meter readouts, showing `LOUDNESS`, `−23.0` `LUFS` and `0.0` `LU`. The box is dark grey, not black. Hand: the box shows in the panel and stays readable at 420 × 300. | PNG and printed values: pass on x86_64. Hand: not run. |

Zip for check 16: `ditto -c -k --keepParent build/WavSpec.app WavSpec.zip`.

Test files (any tool can make them):

| # | File |
| --- | --- |
| T1 | 44.1 kHz, 16-bit, stereo, both channels the same, 8 s. A 1 kHz sine for 2 s, a 100 Hz sine for 2 s, then a 4 s sweep from 100 Hz to 10 kHz, rising evenly in pitch. Amplitude rising from 0.15 to 0.5. |
| T2 | 4 s of white noise (peak 0.3) made at 44.1 kHz, 16-bit, mono, then converted to 48 kHz: `afconvert -f WAVE -d LEI16@48000 in.wav out.wav`. |
| T3 | 4 s of white noise (peak 0.3) made directly at 48 kHz, 16-bit, mono. |
| T4 | 48 kHz, 24-bit, stereo, 6 s. Left: a 1 kHz sine of amplitude 0.5 plus a 21 kHz sine 95 dB below full scale. Right: a sweep from 100 Hz to 10 kHz of amplitude 0.1. |
| T5 | T1 thirty times over (4:00), for timing the read and trying scrolling. |
| T6 | 48 kHz, 16-bit, stereo, 4 s. Both channels a 1 kHz sine of amplitude 0.25, except that the left has amplitude 1.5 from 0.95 s to 1.05 s, hard-clipped at full scale. |
| T7 | 48 kHz, 24-bit, stereo, 20 s. Both channels a 1 kHz sine at −23 dBFS peak (EBU Tech 3341, case 1). |
| T8 | 44.1 kHz, 24-bit, stereo, 40 s. Both channels a 1 kHz sine: 20 s at −20 dBFS peak, then 20 s at −30 dBFS (EBU Tech 3342, case 1). |

## 11. Risks and known limits

- **The build is proven on one Mac only.** It uses nothing outside the Command Line Tools and macOS itself, so a new Mac should need only `xcode-select --install`. Not tried: a Mac with older Command Line Tools (this one has Swift 6.4 and the macOS 27 SDK), and building on an Intel Mac.
- **A rebuild from this spec has not been tried.** The spec was checked against the code, not proven by writing the app a second time. Small differences in look are still possible where AppKit decides, such as text placement.
- **x86_64 is tested under Rosetta, not on real Intel hardware.** Rosetta is close but not identical, most of all for audio timing and Accelerate. Check 16 on an Intel Mac is the only full proof.
- **macOS 15 is declared, not tested.** An API newer than 15 that is not guarded would only fail on an older system.
- **Gatekeeper on other Macs.** A copied ad-hoc app is blocked on first launch. The fix is System Settings > Privacy & Security > Open Anyway, or `xattr -dr com.apple.quarantine WavSpec.app`.
- **Permission may be asked again after each rebuild.** The ad-hoc signature changes with every build, so macOS may treat it as a new app for Finder Automation.
- **Hotkey clash.** Any other app that holds Option-Space competes for it. Only one gets the key.
- **Coarse low frequencies.** One frame size (2,048) is used throughout, so below about 150 Hz the logarithmic spectrogram is blocky.
- **The linear scale squeezes the low end.** Everything below 1 kHz gets about 4% of the height on a 48 kHz file.
- **The logarithmic scale squeezes the top.** 22 to 24 kHz is about 1% of the height, so a narrow missing band at the very top is easier to see in the linear scale.
- **In the logarithmic scale the `22k` label is not level with its tick.** 22 and 24 kHz are about 3 points apart there, so the label is moved down to stay readable. The tick is exact. The linear scale shows both at their true heights.
- **Stereo lanes are half height.** Each shows less frequency detail on screen than a mono file does. Making the panel taller helps.
- **High sensitivity shows the noise floor.** At −140 dB, dither and converter noise appear as a haze. That is the file's real content, not a fault.
- **More than two channels are mixed.** A 5.1 file shows one lane.
- **Surround loudness assumes the channel order.** For 5 and 6 channels the order is taken to be WAV / SMPTE (section 5.6) and is not read from the file, so a differently ordered surround file is weighted wrongly. Files with 3, 4, or 7 or more channels weight every channel 1.0.

- **Finder is asked on the main thread.** While the first-run permission prompt is up, or if Finder is slow, the app waits.
- **Messages are left-aligned while the header is centred.**

## 12. Open questions for Geoff

1. Install WavSpec into `/Applications`? Another app holding Option-Space would compete with it.
2. Should FLAC show its bit depth?
3. Is a finer low end in the spectrogram worth the extra work (a longer frame, or several frame sizes)?

## Appendix A — `build.sh`

The whole file, as built.

```bash
#!/bin/bash

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME="WavSpec"
MIN_MACOS="15.0"
ARCHS="${ARCHS:-arm64 x86_64}"
WORK="$ROOT/build/work"
STAGE="$WORK/$NAME.app"
OUT="$ROOT/build/$NAME.app"
CHECK_AUDIO="${CHECK_AUDIO:-/System/Library/Sounds/Glass.aiff}"

STEP="starting"
trap 'echo "build: failed at: $STEP. build/$NAME.app was not changed." >&2' ERR

die() {
    echo "build: $*" >&2
    exit 1
}

STEP="finding the toolchain"
INSTALL_HINT="Install Apple's Command Line Tools with 'xcode-select --install', then run this again."
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path 2> /dev/null)" || die "No macOS SDK. $INSTALL_HINT"
for tool in swiftc lipo otool codesign iconutil plutil; do
    xcrun --find "$tool" > /dev/null 2>&1 || command -v "$tool" > /dev/null || die "Can't find $tool. $INSTALL_HINT"
done

STEP="compiling"
rm -rf "$WORK"
mkdir -p "$WORK/ModuleCache"
SLICES=()
for arch in $ARCHS; do
    case "$arch" in
        arm64 | x86_64) ;;
        *) die "Unknown architecture '$arch' in ARCHS. Use arm64, x86_64 or both." ;;
    esac
    echo "Compiling for $arch..."
    xcrun swiftc \
        -sdk "$SDK_PATH" \
        -target "$arch-apple-macos$MIN_MACOS" \
        -swift-version 5 \
        -O -whole-module-optimization \
        -module-name "$NAME" \
        -module-cache-path "$WORK/ModuleCache" \
        "$ROOT"/Sources/*.swift \
        -o "$WORK/$NAME-$arch"
    SLICES+=("$WORK/$NAME-$arch")
done

STEP="assembling the app"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
xcrun lipo -create "${SLICES[@]}" -output "$STAGE/Contents/MacOS/$NAME"
cp "$ROOT/Info.plist" "$STAGE/Contents/Info.plist"
plutil -lint "$STAGE/Contents/Info.plist" > /dev/null
printf 'APPL????' > "$STAGE/Contents/PkgInfo"

STEP="making the app icon"
mkdir -p "$WORK/AppIcon.iconset"
"$STAGE/Contents/MacOS/$NAME" --icon "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$STAGE/Contents/Resources/AppIcon.icns"

STEP="signing"
codesign --force --sign - "$STAGE"
codesign --verify --deep --strict "$STAGE"

STEP="checking the built app"
for arch in $ARCHS; do
    recorded="$(xcrun otool -arch "$arch" -l "$STAGE/Contents/MacOS/$NAME" | awk '/LC_BUILD_VERSION/{f=1} f&&$1=="minos"{print $2;exit}')"
    [ "$recorded" = "$MIN_MACOS" ] || die "The $arch slice records minimum macOS '$recorded' instead of $MIN_MACOS."
    if ! arch "-$arch" /usr/bin/true 2> /dev/null; then
        echo "Skipping the $arch run check: this Mac can't run $arch programs."
        continue
    fi
    echo "Checking the $arch slice with $(basename "$CHECK_AUDIO")..."
    arch "-$arch" "$STAGE/Contents/MacOS/$NAME" --check "$CHECK_AUDIO" "$WORK/check-$arch.png"
done

STEP="moving the app into build/"
rm -rf "$OUT"
mv "$STAGE" "$OUT"

trap - ERR
echo ""
echo "Built build/$NAME.app ($(xcrun lipo -archs "$OUT/Contents/MacOS/$NAME"), macOS $MIN_MACOS or later)."
```

## Appendix B — `Info.plist`

The whole file, as built.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>WavSpec</string>
    <key>CFBundleExecutable</key>
    <string>WavSpec</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.geoffbremner.wavspec</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>WavSpec</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>WavSpec asks Finder which file is selected so it can show and play it.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Audio</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.audio</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
```
