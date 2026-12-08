# MacAutoClicker — Prototype Spec & Architecture (v0.3)

## 1. Architecture Overview

| Module | File | Responsibility |
| --- | --- | --- |
| App Entry | `Sources/MacAutoClicker/MacAutoClickerApp.swift` | SwiftUI `@main` lifecycle, clean teardown via `AppDelegate.applicationWillTerminate` |
| Data Models | `Sources/MacAutoClicker/Models.swift` | `Sendable` configuration state, `RecordedClick`, `AppIsolationMode`, `TargetAppInfo`, hotkey mappings |
| Click Engine | `Sources/MacAutoClicker/ClickEngine.swift` | Lock-free background `ClickWorker` (`.userInteractive` queue), reused `CGEventSource`, drift-compensated scheduling, `CGEvent.postToPid` app isolation, `CGWindowListCopyWindowInfo` app detection, throttled ~16 Hz UI sync |
| Global Hotkey | `Sources/MacAutoClicker/GlobalHotkeyManager.swift` | Carbon `RegisterEventHotKey` bridge (`M`, `F6`, `⌘⇧K`, `⌥⇧C`) with zero polling |
| UI | `Sources/MacAutoClicker/ContentView.swift` | Native SwiftUI control panel with Auto Click, Record & Replay, App Isolation, and app icon header |
| Packaging & Signing | `scripts/build_app.sh`, `scripts/notarize.sh` | Universal (`arm64` + `x86_64`) WMO release build, symbol stripping, `AppIcon.icns`, SHA-256 checksums, Apple Notary support |

## 2. Per-App Isolation Design
- **Background (`CGEvent.postToPid`)**: Delivers `mouseDown` / `mouseUp` directly to the target `pid_t` without posting `.mouseMoved` to the global HID tap, keeping the user's cursor free. Works best with native/Electron/Chromium apps in their own visible window.
- **Only When Focused**: Checks `NSWorkspace.shared.frontmostApplication?.processIdentifier` before each click, auto-pausing while the user works in any other app and auto-resuming when focused again.
- **Safety & Privacy**: Zero network sockets, zero file writes outside user-triggered builds, zero third-party libraries, top-left corner `(0, 0)` emergency failsafe, and instant `M` pause hotkey.
