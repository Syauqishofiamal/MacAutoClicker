import Foundation
import AppKit
import CoreGraphics
import ApplicationServices
import Combine

/// Snapshot pushed from the high-priority click worker to the UI at a throttled rate (~16 Hz).
private struct WorkerProgress: Sendable {
    let clickCount: Int
    let completedLoops: Int
    let currentReplayIndex: Int
    let statusMessage: String?
}

/// High-performance background click worker isolated on a dedicated `.userInteractive` queue.
/// Avoids main-thread hops per click, reuses a single `CGEventSource`, compensates timer drift,
/// and supports per-app isolated delivery (`postToPid`) without hijacking the user's cursor.
private final class ClickWorker {
    private let queue = DispatchQueue(label: "com.macautoclicker.engine.worker", qos: .userInteractive)
    private var generation: UInt64 = 0
    private var isActive: Bool = false

    private var clickCount: Int = 0
    private var completedLoops: Int = 0
    private var currentReplayIndex: Int = 0
    private var lastUISyncNanos: UInt64 = 0
    private let uiSyncIntervalNanos: UInt64 = 60_000_000 // ~16 Hz UI refresh ceiling

    private var eventSource: CGEventSource?
    private var nextScheduledDeadline: DispatchTime = .now()
    private var protectedAppFrame: CGRect = .zero

    var onProgress: ((WorkerProgress) -> Void)?
    var onAutoPause: ((WorkerProgress, String) -> Void)?
    var onComplete: ((WorkerProgress, String) -> Void)?

    func updateProtectedAppFrame(_ frame: CGRect) {
        queue.async { [weak self] in
            self?.protectedAppFrame = frame
        }
    }

    func start(
        config: ClickerConfig,
        sequence: [RecordedClick],
        initialClickCount: Int,
        initialLoops: Int,
        initialReplayIndex: Int
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.generation &+= 1
            let currentGen = self.generation
            self.isActive = true
            self.clickCount = initialClickCount
            self.completedLoops = initialLoops
            self.currentReplayIndex = sequence.isEmpty ? 0 : (initialReplayIndex % sequence.count)
            self.lastUISyncNanos = 0

            // Use an isolated `.privateState` source for background PID clicking so the user's
            // real cursor is never hijacked, and set suppression interval to 0 so physical mouse/trackpad
            // movement is never frozen between synthetic clicks.
            let isBackground = (config.isolationMode == .backgroundPID && config.targetAppPID != nil)
            let source = CGEventSource(stateID: isBackground ? .privateState : .hidSystemState)
            source?.localEventsSuppressionInterval = 0.0
            self.eventSource = source
            self.nextScheduledDeadline = .now()

            switch config.mode {
            case .standard:
                self.runStandardStep(generation: currentGen, config: config)
            case .recordReplay:
                self.runReplayStep(generation: currentGen, config: config, sequence: sequence)
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.generation &+= 1
            self.isActive = false
            self.eventSource = nil
        }
    }

    private func runStandardStep(generation: UInt64, config: ClickerConfig) {
        guard isActive, self.generation == generation else { return }

        if checkCornerFailsafe(enabled: config.cornerFailsafeEnabled) {
            triggerAutoPause("Paused by top-left corner failsafe")
            return
        }

        // Handle App Isolation checks
        if let waitReason = checkIsolationGate(config: config) {
            if waitReason == "__TERMINATED__" {
                triggerAutoPause("Target app closed — paused")
                return
            }
            emitProgressIfDue(status: waitReason)
            queue.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
                self?.runStandardStep(generation: generation, config: config)
            }
            return
        }

        let targetPoint: CGPoint
        switch config.locationMode {
        case .currentCursor:
            targetPoint = CGEvent(source: nil)?.location ?? .zero
        case .fixedPoint:
            targetPoint = CGPoint(x: config.fixedX, y: config.fixedY)
        }

        let isBackgroundIsolated = (config.isolationMode == .backgroundPID && config.targetAppPID != nil)

        // Never hijack the cursor while the user is hovering over MacAutoClicker's own window
        if !isBackgroundIsolated, isCursorOverControlWindow() {
            emitProgressIfDue(status: "Yielding — cursor over MacAutoClicker")
            queue.asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
                self?.runStandardStep(generation: generation, config: config)
            }
            return
        }

        performClick(
            at: targetPoint,
            button: config.mouseButton,
            clickType: config.clickType,
            moveCursorFirst: !isBackgroundIsolated && config.locationMode == .fixedPoint,
            targetPID: isBackgroundIsolated ? config.targetAppPID : nil
        )

        clickCount += 1

        if config.repeatMode == .fixedCount && clickCount >= max(1, config.maxClicks) {
            self.generation &+= 1
            self.isActive = false
            let reason = "Completed \(clickCount) clicks"
            let snap = makeProgress(status: reason)
            DispatchQueue.main.async { [weak self] in
                self?.onComplete?(snap, reason)
            }
            return
        }

        let liveStatus: String? = isBackgroundIsolated
            ? "Background clicking \(config.targetAppName) (\(config.baseIntervalMs) ms)"
            : nil
        emitProgressIfDue(status: liveStatus)

        let delayMs = computeNextDelayMs(baseMs: config.baseIntervalMs, jitterMs: config.randomJitterMs)
        let now = DispatchTime.now()
        let driftedTarget = nextScheduledDeadline + .milliseconds(delayMs)
        nextScheduledDeadline = driftedTarget > now ? driftedTarget : (now + .milliseconds(delayMs))

        queue.asyncAfter(deadline: nextScheduledDeadline) { [weak self] in
            self?.runStandardStep(generation: generation, config: config)
        }
    }

    private func runReplayStep(generation: UInt64, config: ClickerConfig, sequence: [RecordedClick]) {
        guard isActive, self.generation == generation, !sequence.isEmpty else { return }

        if checkCornerFailsafe(enabled: config.cornerFailsafeEnabled) {
            triggerAutoPause("Paused by top-left corner failsafe")
            return
        }

        // Handle App Isolation checks
        if let waitReason = checkIsolationGate(config: config) {
            if waitReason == "__TERMINATED__" {
                triggerAutoPause("Target app closed — paused")
                return
            }
            emitProgressIfDue(status: waitReason)
            queue.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
                self?.runReplayStep(generation: generation, config: config, sequence: sequence)
            }
            return
        }

        let stepIndex = currentReplayIndex % sequence.count
        let step = sequence[stepIndex]
        let isBackgroundIsolated = (config.isolationMode == .backgroundPID && config.targetAppPID != nil)

        // Never hijack the cursor while the user is hovering over MacAutoClicker's own window
        if !isBackgroundIsolated, isCursorOverControlWindow() {
            emitProgressIfDue(status: "Yielding — cursor over MacAutoClicker")
            queue.asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
                self?.runReplayStep(generation: generation, config: config, sequence: sequence)
            }
            return
        }

        performClick(
            at: step.point,
            button: step.button,
            clickType: .single,
            moveCursorFirst: !isBackgroundIsolated,
            targetPID: isBackgroundIsolated ? config.targetAppPID : nil
        )

        clickCount += 1
        let targetPrefix = isBackgroundIsolated ? "[\(config.targetAppName)] " : ""
        let statusText = "\(targetPrefix)Step \(stepIndex + 1)/\(sequence.count) (Loop \(completedLoops + 1))"

        let nextIndex = stepIndex + 1
        let delayMs: Int

        if nextIndex < sequence.count {
            currentReplayIndex = nextIndex
            let nextStep = sequence[nextIndex]
            let rawDelay = config.useRecordedTiming ? nextStep.delayBeforeMs : config.baseIntervalMs
            delayMs = config.useRecordedTiming
                ? max(1, Int(round(Double(rawDelay) / max(0.1, config.replaySpeedMultiplier))))
                : max(1, rawDelay)
        } else {
            completedLoops += 1
            currentReplayIndex = 0

            if config.replayRepeatMode == .fixedCount && completedLoops >= max(1, config.replayMaxLoops) {
                self.generation &+= 1
                self.isActive = false
                let reason = "Completed \(completedLoops) loop(s) (\(clickCount) clicks)"
                let snap = makeProgress(status: reason)
                DispatchQueue.main.async { [weak self] in
                    self?.onComplete?(snap, reason)
                }
                return
            }

            delayMs = max(1, config.replayLoopDelayMs)
        }

        emitProgressIfDue(status: statusText)

        queue.asyncAfter(deadline: .now() + .milliseconds(delayMs)) { [weak self] in
            self?.runReplayStep(generation: generation, config: config, sequence: sequence)
        }
    }

    /// Returns nil when ready to click, `"__TERMINATED__"` if target app closed, or a waiting status message.
    private func checkIsolationGate(config: ClickerConfig) -> String? {
        guard config.isolationMode != .disabled, let pid = config.targetAppPID else {
            return nil
        }

        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            return "__TERMINATED__"
        }

        if config.isolationMode == .activeOnlyGuard {
            let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if frontPID != pid {
                let name = config.targetAppName.isEmpty ? "target app" : config.targetAppName
                return "Waiting — switch back to \(name)"
            }
        }

        return nil
    }

    private func triggerAutoPause(_ reason: String) {
        self.generation &+= 1
        self.isActive = false
        let snap = makeProgress(status: reason)
        DispatchQueue.main.async { [weak self] in
            self?.onAutoPause?(snap, reason)
        }
    }

    private func emitProgressIfDue(status: String?) {
        let nowNanos = DispatchTime.now().uptimeNanoseconds
        guard nowNanos &- lastUISyncNanos >= uiSyncIntervalNanos else { return }
        lastUISyncNanos = nowNanos
        let snap = makeProgress(status: status)
        DispatchQueue.main.async { [weak self] in
            self?.onProgress?(snap)
        }
    }

    private func makeProgress(status: String?) -> WorkerProgress {
        WorkerProgress(
            clickCount: clickCount,
            completedLoops: completedLoops,
            currentReplayIndex: currentReplayIndex,
            statusMessage: status
        )
    }

    private func checkCornerFailsafe(enabled: Bool) -> Bool {
        guard enabled, let cursor = CGEvent(source: nil)?.location else { return false }
        return cursor.x <= 4 && cursor.y <= 4
    }

    private func isCursorOverControlWindow() -> Bool {
        guard !protectedAppFrame.isEmpty, let cursor = CGEvent(source: nil)?.location else {
            return false
        }
        return protectedAppFrame.insetBy(dx: -8, dy: -8).contains(cursor)
    }

    private func computeNextDelayMs(baseMs: Int, jitterMs: Int) -> Int {
        guard jitterMs > 0 else { return max(1, baseMs) }
        let delta = Int.random(in: -jitterMs...jitterMs)
        return max(1, baseMs + delta)
    }

    private func performClick(
        at point: CGPoint,
        button: MouseButtonType,
        clickType: ClickType,
        moveCursorFirst: Bool,
        targetPID: pid_t?
    ) {
        let fallbackState: CGEventSourceStateID = (targetPID != nil) ? .privateState : .hidSystemState
        let source = eventSource ?? CGEventSource(stateID: fallbackState)
        source?.localEventsSuppressionInterval = 0.0

        // Remember real cursor location before background postToPid in case WindowServer nudges it
        let preClickCursor: CGPoint? = (targetPID != nil) ? CGEvent(source: nil)?.location : nil

        if moveCursorFirst && targetPID == nil {
            if let moveEvent = CGEvent(
                mouseEventSource: source,
                mouseType: .mouseMoved,
                mouseCursorPosition: point,
                mouseButton: .left
            ) {
                moveEvent.post(tap: .cghidEventTap)
            }
        }

        let clicksToSend = (clickType == .double) ? 2 : 1

        for clickState in 1...clicksToSend {
            guard
                let down = CGEvent(
                    mouseEventSource: source,
                    mouseType: button.downEventType,
                    mouseCursorPosition: point,
                    mouseButton: button.cgMouseButton
                ),
                let up = CGEvent(
                    mouseEventSource: source,
                    mouseType: button.upEventType,
                    mouseCursorPosition: point,
                    mouseButton: button.cgMouseButton
                )
            else {
                return
            }

            down.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))

            if let pid = targetPID {
                // App-isolated delivery via private event source
                down.postToPid(pid)
                up.postToPid(pid)
            } else {
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
        }

        // If macOS still shifted the visible pointer during postToPid, snap it back immediately
        // without detaching mouse/trackpad movement.
        if let saved = preClickCursor, let after = CGEvent(source: nil)?.location {
            if hypot(after.x - saved.x, after.y - saved.y) > 2.0 {
                CGWarpMouseCursorPosition(saved)
                CGAssociateMouseAndMouseCursorPosition(1)
            }
        }
    }
}

@MainActor
final class ClickEngine: ObservableObject {
    @Published var config = ClickerConfig() {
        didSet {
            if oldValue.hotkey != config.hotkey {
                registerHotkey()
            }
            if oldValue.alwaysOnTop != config.alwaysOnTop {
                applyAlwaysOnTop()
            }
        }
    }

    @Published private(set) var state: EngineState = .idle
    @Published private(set) var clickCount: Int = 0
    @Published private(set) var completedLoops: Int = 0
    @Published private(set) var currentReplayIndex: Int = 0
    @Published var recordedClicks: [RecordedClick] = []
    @Published private(set) var runningApps: [TargetAppInfo] = []
    @Published private(set) var lastDetectedApp: TargetAppInfo? = nil

    @Published private(set) var isAccessibilityGranted: Bool = false
    @Published private(set) var statusMessage: String = "Ready — press M to Start / Pause"
    @Published private(set) var captureCountdown: Int? = nil
    @Published private(set) var liveCursorPosition: CGPoint = .zero

    var isRunning: Bool { state == .running }
    var isPaused: Bool { state == .paused }
    var isRecording: Bool { state == .recording }
    var isActiveSession: Bool { state == .running || state == .paused }

    private let hotkeyManager = GlobalHotkeyManager()
    private let worker = ClickWorker()
    private var uiRefreshTimer: Timer?
    private var captureTimer: Timer?
    private var globalMouseMonitor: Any?
    private var lastRecordTimestamp: Date?

    init() {
        wireWorkerCallbacks()
        refreshAccessibilityStatus(prompt: false)
        refreshRunningApps()
        registerHotkey()
        startUIRefreshTimer()
    }

    deinit {
        uiRefreshTimer?.invalidate()
        captureTimer?.invalidate()
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func shutdown() {
        worker.stop()
        removeMouseMonitor()
        hotkeyManager.cleanup()
        uiRefreshTimer?.invalidate()
        captureTimer?.invalidate()
    }

    func refreshAccessibilityStatus(prompt: Bool = false) {
        if prompt {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let options = [key: true] as CFDictionary
            isAccessibilityGranted = AXIsProcessTrustedWithOptions(options)
        } else {
            isAccessibilityGranted = AXIsProcessTrusted()
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Target App Discovery & Isolation

    func refreshRunningApps() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != ownPID && !$0.isTerminated }
            .compactMap { app -> TargetAppInfo? in
                guard let name = app.localizedName, !name.isEmpty else { return nil }
                return TargetAppInfo(
                    pid: app.processIdentifier,
                    name: name,
                    bundleIdentifier: app.bundleIdentifier ?? ""
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        runningApps = apps

        // Clear stale selection if target app quit
        if let pid = config.targetAppPID, !apps.contains(where: { $0.pid == pid }) {
            config.targetAppPID = nil
            config.targetAppName = ""
        }
    }

    func selectTargetApp(_ app: TargetAppInfo?, enableBackgroundMode: Bool = false) {
        if let app {
            config.targetAppPID = app.pid
            config.targetAppName = app.name
            if enableBackgroundMode || config.isolationMode == .disabled {
                config.isolationMode = .backgroundPID
            }
            statusMessage = "Isolated to \(app.name) (\(config.isolationMode.rawValue))"
        } else {
            config.targetAppPID = nil
            config.targetAppName = ""
            config.isolationMode = .disabled
            statusMessage = "App isolation disabled"
        }
    }

    /// Finds the topmost regular application window under a CoreGraphics screen coordinate.
    private static func detectAppUnderPoint(_ point: CGPoint) -> TargetAppInfo? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        for info in windowList {
            let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == 0 else { continue }

            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != ownPID,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.contains(point) else {
                continue
            }

            if let runningApp = NSRunningApplication(processIdentifier: ownerPID),
               runningApp.activationPolicy == .regular {
                let name = runningApp.localizedName ?? (info[kCGWindowOwnerName as String] as? String) ?? "App"
                return TargetAppInfo(
                    pid: ownerPID,
                    name: name,
                    bundleIdentifier: runningApp.bundleIdentifier ?? ""
                )
            }
        }
        return nil
    }

    // MARK: - Start / Pause / Resume / Stop

    func toggleStartPause() {
        switch state {
        case .recording:
            stopRecording()
        case .idle:
            start()
        case .running:
            pause(reason: "Paused — press \(config.hotkey.rawValue) to resume")
        case .paused:
            resume()
        }
    }

    func start() {
        guard state == .idle else { return }

        refreshAccessibilityStatus(prompt: true)
        guard isAccessibilityGranted else {
            statusMessage = "Accessibility permission required"
            return
        }

        if config.mode == .recordReplay && recordedClicks.isEmpty {
            statusMessage = "Record at least 1 click before starting replay"
            return
        }

        if config.isolationMode != .disabled && config.targetAppPID == nil {
            statusMessage = "Select a Target App to isolate (or set Isolation to Off)"
            return
        }

        if config.mode == .standard && config.isolationMode == .backgroundPID && config.locationMode == .currentCursor {
            statusMessage = "Tip: Use Fixed Coordinates for Background mode so your cursor stays free"
        }

        clickCount = 0
        completedLoops = 0
        currentReplayIndex = 0
        beginExecution(resuming: false)
    }

    func resume() {
        guard state == .paused else { return }

        if config.mode == .recordReplay && recordedClicks.isEmpty {
            stopAndReset(reason: "No recorded clicks to replay")
            return
        }

        beginExecution(resuming: true)
    }

    func pause(reason: String = "Paused") {
        guard state == .running else { return }
        worker.stop()
        state = .paused
        statusMessage = reason
    }

    func stopAndReset(reason: String = "Stopped") {
        if state == .recording {
            stopRecording()
            return
        }
        worker.stop()
        state = .idle
        clickCount = 0
        completedLoops = 0
        currentReplayIndex = 0
        statusMessage = reason
    }

    // MARK: - Click Recording

    func toggleRecording() {
        if state == .recording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    func startRecording(append: Bool = false) {
        if state == .running || state == .paused {
            stopAndReset(reason: "Stopped to record")
        }

        refreshAccessibilityStatus(prompt: true)
        guard isAccessibilityGranted else {
            statusMessage = "Accessibility permission required to record clicks"
            return
        }

        refreshRunningApps()
        config.mode = .recordReplay
        if !append {
            recordedClicks.removeAll()
            lastDetectedApp = nil
        }
        lastRecordTimestamp = nil
        state = .recording
        statusMessage = "Recording clicks outside this window... Press \(config.hotkey.rawValue) when done"

        removeMouseMonitor()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            let cgLocation = CGEvent(source: nil)?.location ?? .zero
            let button: MouseButtonType
            switch event.type {
            case .leftMouseDown:
                button = .left
            case .rightMouseDown:
                button = .right
            default:
                button = .middle
            }

            Task { @MainActor [weak self] in
                self?.recordCapturedClick(at: cgLocation, button: button)
            }
        }
    }

    func stopRecording() {
        guard state == .recording else { return }
        removeMouseMonitor()
        lastRecordTimestamp = nil
        state = .idle
        if recordedClicks.isEmpty {
            statusMessage = "Recording stopped (no clicks captured)"
        } else {
            let appSuffix = config.isolationMode != .disabled && !config.targetAppName.isEmpty
                ? " • isolated to \(config.targetAppName)"
                : ""
            statusMessage = "Recorded \(recordedClicks.count) click(s)\(appSuffix) — press \(config.hotkey.rawValue)"
        }
    }

    func clearRecordedClicks() {
        guard state != .running else { return }
        recordedClicks.removeAll()
        currentReplayIndex = 0
        completedLoops = 0
        lastDetectedApp = nil
        statusMessage = "Cleared recorded clicks"
    }

    func deleteRecordedClick(id: UUID) {
        guard state != .running else { return }
        recordedClicks.removeAll { $0.id == id }
        if currentReplayIndex >= recordedClicks.count {
            currentReplayIndex = 0
        }
    }

    private func recordCapturedClick(at point: CGPoint, button: MouseButtonType) {
        guard state == .recording else { return }
        let now = Date()
        let delayMs: Int
        if let last = lastRecordTimestamp {
            delayMs = max(1, Int(round(now.timeIntervalSince(last) * 1000.0)))
        } else {
            delayMs = 0
        }
        lastRecordTimestamp = now

        let detectedApp = Self.detectAppUnderPoint(point)
        if let detectedApp {
            lastDetectedApp = detectedApp
            // Auto-assign target app if isolation is enabled without a target chosen yet
            if config.isolationMode != .disabled && config.targetAppPID == nil {
                config.targetAppPID = detectedApp.pid
                config.targetAppName = detectedApp.name
            }
        }

        let step = RecordedClick(
            x: round(point.x),
            y: round(point.y),
            button: button,
            delayBeforeMs: delayMs,
            targetAppName: detectedApp?.name
        )
        recordedClicks.append(step)
        let appTag = detectedApp.map { " on \($0.name)" } ?? ""
        statusMessage = "Recording... \(recordedClicks.count) click(s)\(appTag)"
    }

    private func removeMouseMonitor() {
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
    }

    // MARK: - Position Capture (Standard Mode)

    func startPositionCapture() {
        captureTimer?.invalidate()
        captureCountdown = 3
        statusMessage = "Move cursor to target position..."

        captureTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else {
                    timer.invalidate()
                    return
                }
                guard let remaining = self.captureCountdown else {
                    timer.invalidate()
                    return
                }
                if remaining > 1 {
                    self.captureCountdown = remaining - 1
                } else {
                    timer.invalidate()
                    self.captureCountdown = nil
                    if let pos = CGEvent(source: nil)?.location {
                        self.config.fixedX = round(pos.x)
                        self.config.fixedY = round(pos.y)
                        self.config.locationMode = .fixedPoint
                        if let detected = Self.detectAppUnderPoint(pos) {
                            self.lastDetectedApp = detected
                            if self.config.isolationMode != .disabled && self.config.targetAppPID == nil {
                                self.config.targetAppPID = detected.pid
                                self.config.targetAppName = detected.name
                            }
                            self.statusMessage = "Captured (\(Int(self.config.fixedX)), \(Int(self.config.fixedY))) on \(detected.name)"
                        } else {
                            self.statusMessage = "Captured (\(Int(self.config.fixedX)), \(Int(self.config.fixedY)))"
                        }
                    }
                }
            }
        }
    }

    func applyAlwaysOnTop() {
        let level: NSWindow.Level = config.alwaysOnTop ? .floating : .normal
        for window in NSApp.windows {
            window.level = level
        }
    }

    // MARK: - Private Wiring

    private func wireWorkerCallbacks() {
        worker.onProgress = { [weak self] progress in
            Task { @MainActor [weak self] in
                guard let self, self.state == .running else { return }
                self.clickCount = progress.clickCount
                self.completedLoops = progress.completedLoops
                self.currentReplayIndex = progress.currentReplayIndex
                if let msg = progress.statusMessage {
                    self.statusMessage = msg
                }
            }
        }

        worker.onAutoPause = { [weak self] progress, reason in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.clickCount = progress.clickCount
                self.completedLoops = progress.completedLoops
                self.currentReplayIndex = progress.currentReplayIndex
                self.state = .paused
                self.statusMessage = reason
            }
        }

        worker.onComplete = { [weak self] progress, reason in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.clickCount = progress.clickCount
                self.completedLoops = progress.completedLoops
                self.currentReplayIndex = 0
                self.state = .idle
                self.statusMessage = reason
            }
        }
    }

    private func beginExecution(resuming: Bool) {
        let snapshot = config
        let sequence = recordedClicks
        state = .running

        let targetTag = (snapshot.isolationMode != .disabled && !snapshot.targetAppName.isEmpty)
            ? " → \(snapshot.targetAppName)"
            : ""

        switch snapshot.mode {
        case .standard:
            statusMessage = resuming
                ? "Resumed\(targetTag) (\(snapshot.baseIntervalMs) ms)"
                : "Clicking\(targetTag) (\(snapshot.baseIntervalMs) ms)"
        case .recordReplay:
            guard !sequence.isEmpty else {
                stopAndReset(reason: "No recorded clicks")
                return
            }
            if currentReplayIndex >= sequence.count {
                currentReplayIndex = 0
            }
            statusMessage = resuming
                ? "Resumed replay\(targetTag) at step \(currentReplayIndex + 1)/\(sequence.count)"
                : "Replaying \(sequence.count) click(s)\(targetTag)..."
        }

        worker.start(
            config: snapshot,
            sequence: sequence,
            initialClickCount: clickCount,
            initialLoops: completedLoops,
            initialReplayIndex: currentReplayIndex
        )
    }

    private func registerHotkey() {
        hotkeyManager.register(option: config.hotkey) { [weak self] in
            Task { @MainActor in
                self?.toggleStartPause()
            }
        }
    }

    private func startUIRefreshTimer() {
        // Low-overhead 2 Hz refresh, skipped when window is minimized/hidden
        uiRefreshTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let hasVisibleWindow = NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized }
                guard hasVisibleWindow else { return }

                let trusted = AXIsProcessTrusted()
                if trusted != self.isAccessibilityGranted {
                    self.isAccessibilityGranted = trusted
                }

                // Sync MacAutoClicker's window rect (converted from AppKit bottom-left to CoreGraphics top-left)
                if let win = NSApp.windows.first(where: { $0.isVisible && !$0.isMiniaturized }),
                   let primaryScreenHeight = NSScreen.screens.first?.frame.height {
                    let f = win.frame
                    let cgFrame = CGRect(
                        x: f.origin.x,
                        y: primaryScreenHeight - (f.origin.y + f.height),
                        width: f.width,
                        height: f.height
                    )
                    self.worker.updateProtectedAppFrame(cgFrame)
                }

                if self.config.mode == .standard || self.captureCountdown != nil {
                    if let pos = CGEvent(source: nil)?.location {
                        let rounded = CGPoint(x: round(pos.x), y: round(pos.y))
                        if rounded != self.liveCursorPosition {
                            self.liveCursorPosition = rounded
                        }
                    }
                }
            }
        }
    }
}
