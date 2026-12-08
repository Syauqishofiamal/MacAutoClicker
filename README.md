# MacAutoClicker (macOS Prototype v0.3)

A lightweight, high-performance native macOS SwiftUI auto-clicker with **Click Recording**, **Per-App Isolation**, **`M` Start/Pause**, and a custom macOS squircle app icon. Zero third-party dependencies, zero network access, zero telemetry.

## What's New in v0.3
- **Custom macOS App Icon**: Multi-resolution Retina `AppIcon.icns` (`16×16` to `1024×1024`) embedded in the bundle and displayed in the app header.
- **Per-App Isolation (Multitask Safely)**:
  - **Background (Free Mouse)**: Sends clicks directly to your chosen app's process (`CGEvent.postToPid`) without hijacking your cursor, so you can keep working in another app or window!
  - **Only When Focused**: Automatically pauses whenever you switch away from the target app and resumes as soon as you switch back (100% compatible with every app/game).
  - **Auto-Detect on Record**: Recording clicks automatically identifies which app you clicked and lets you isolate to it in one click.
  - *Note on browser tabs*: Switching to a different tab inside the **same** browser window hides the original tab's page. To click a webpage while browsing another tab, drag the target tab into its **own separate window** (keep it un-minimized) or use a second browser!
- **Performance Optimizations**:
  - Dedicated `.userInteractive` background `ClickWorker` with **zero main-thread hops per click**.
  - Reuses a single `CGEventSource` per session and uses **drift-compensated scheduling**.
  - Throttled SwiftUI updates (~16 Hz max) and idle-aware polling (near 0% idle CPU).
  - Compiled with `-O -whole-module-optimization`, stripped symbols, and Universal Binary (`arm64` + `x86_64`).
- **Record & Replay + `M` Key**:
  - Record exact click coordinates, mouse buttons, and timing; replay at `0.5x`–`2x` speed or fixed intervals.
  - Press **`M`** anytime to Start, Pause, or Resume (also supports `F6`, `⌘⇧K`, `⌥⇧C`).

## Security & macOS Gatekeeper Verification

- **Why macOS warns on downloaded builds**: Apple requires a paid **Apple Developer Program** certificate (\$99/yr) + **Apple Notarization** to remove the internet download warning on macOS 15+.
- **Zero-warning option on your own Mac**: Build locally with `./scripts/build_app.sh` — locally compiled apps do not carry the browser quarantine flag and open with **zero Gatekeeper warnings**.
- **Opening a downloaded `.zip` release**:
  1. Download and unzip `MacAutoClicker-Prototype-macOS.zip` from Releases.
  2. Open **System Settings → Privacy & Security** → click **Open Anyway** (or run `xattr -dr com.apple.quarantine ~/Downloads/MacAutoClicker.app`).
  3. Enable **MacAutoClicker** under **System Settings → Privacy & Security → Accessibility**.
- **Official Apple Notarization**: If you have an Apple Developer ID certificate, run `scripts/notarize.sh` to sign, notarize, and staple the app for Gatekeeper-free distribution to any Mac.
- **Integrity Check**: Verify your download against `SHA256SUMS.txt` (`shasum -a 256 -c SHA256SUMS.txt`).

## Building from Source

```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh
open dist/MacAutoClicker.app
```
