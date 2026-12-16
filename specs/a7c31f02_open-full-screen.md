# Plan: The panel opens filling the screen

## Request

"the app just automatically opens full screen. That's the only change."

## Decision (made so the builder needs no answers)

"Full screen" means **fill the screen**, not native macOS full screen (no separate Space, no animation).
Confirmed with Geoff.

- Each time the panel goes from hidden to shown, its frame is set to the `visibleFrame` of the screen
  (the area without the menu bar and Dock).
- Screen: `NSScreen.main`, falling back to the panel's own screen. (`main` is the screen with the
  menu bar's key focus, which is where the user is working.)
- When the panel is already visible (the hotkey or `open -a` shows another file), its frame is left
  as it is, so a size the user chose by hand stays until the panel closes.
- Everything else is unchanged: floating level, resizable, minimum 420 × 300, Esc closes.
  The `--check` run draws offscreen at 720 × 440 and does not touch the panel.

## Files to change

### 1. `Sources/PanelController.swift` — `show()`

Before `panel?.makeKeyAndOrderFront(nil)`, when the panel exists and is not visible, set its frame to
the screen's visible frame:

```swift
if let panel = panel, !panel.isVisible, let screen = NSScreen.main ?? panel.screen {
    panel.setFrame(screen.visibleFrame, display: false)
}
```

Leave `preparedView()` as it is (it still makes the panel 720 × 440 and centres it; `show()` then
resizes it). Match the file's style; no other code changes.

### 2. `product-spec.md` — section 4.5 Panel

Replace the line

`- Opens 720 × 440, centred on the screen. Minimum size 420 × 300.`

with

`- Made 720 × 440, centred on the screen. Each time it goes from hidden to shown, it is sized to fill the visible frame of the main screen (\`NSScreen.main\`, else its own screen): the whole screen less the menu bar and Dock. While it is visible its size is left alone. Minimum size 420 × 300.`

Grep the spec for other statements of the opening size ("720 × 440", "opens") and make them agree;
the `--check` PNG size (720 × 440) is a separate thing and stays.

### Not touched

`GlanceView.swift`, `Checks.swift`, `README.md` (it states no window size), `build.sh`, `Info.plist`.

## Verify

1. `./build.sh` (or `ARCHS=x86_64 ./build.sh` on this Intel Mac) exits 0.
2. `git diff --stat` shows only `Sources/PanelController.swift`, `product-spec.md` and this spec.
3. Hand check (Geoff): select a file in Finder, Option-Space: the panel fills the screen below the
   menu bar and above the Dock. Resize it smaller, Option-Space on another file: size kept. Esc,
   then Option-Space again: fills the screen again. Esc still closes and hands focus back to Finder.
