import SwiftUI
import AppKit

struct ContentView: View {
    @ObservedObject var engine: ClickEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if !engine.isAccessibilityGranted {
                accessibilityBanner
            }

            Picker("Mode", selection: $engine.config.mode) {
                ForEach(AppMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .disabled(engine.isActiveSession || engine.isRecording)

            if engine.config.mode == .standard {
                standardModeView
            } else {
                recordReplayModeView
            }

            GroupBox("App Isolation (Multitask Safely)") {
                appIsolationSection
                    .padding(.vertical, 4)
            }

            GroupBox("Start / Pause Hotkey & Safety") {
                safetySection
                    .padding(.vertical, 4)
            }

            footerControls
        }
        .padding(16)
        .frame(width: 490)
        .onAppear {
            engine.applyAlwaysOnTop()
            engine.refreshRunningApps()
        }
    }

    // MARK: - Header & Permissions

    private var headerBar: some View {
        HStack(spacing: 10) {
            if let appIcon = NSApp.applicationIconImage {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 38, height: 38)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("MacAutoClicker")
                        .font(.title3.weight(.semibold))
                    Text("v0.3.1")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15))
                        .foregroundColor(.accentColor)
                        .clipShape(Capsule())
                }
                Text(engine.statusMessage)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                    Text(engine.state.label)
                        .font(.caption.weight(.medium))
                }
                if engine.config.mode == .recordReplay && (engine.completedLoops > 0 || engine.isActiveSession) {
                    Text("\(engine.clickCount) clicks • \(engine.completedLoops) loops")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                } else {
                    Text("\(engine.clickCount) clicks")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var statusDotColor: Color {
        switch engine.state {
        case .idle: return Color.secondary.opacity(0.4)
        case .recording: return .red
        case .running: return .green
        case .paused: return .orange
        }
    }

    private var accessibilityBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Accessibility Permission Needed")
                    .font(.caption.weight(.semibold))
                Text("Enable MacAutoClicker in System Settings → Privacy & Security → Accessibility.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Open Settings") {
                engine.openAccessibilitySettings()
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
        .cornerRadius(8)
    }

    // MARK: - App Isolation Section

    private var appIsolationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Isolation Mode", selection: $engine.config.isolationMode) {
                ForEach(AppIsolationMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .disabled(engine.isActiveSession)

            if engine.config.isolationMode != .disabled {
                HStack(spacing: 8) {
                    Text("Target App:")
                        .font(.caption)

                    Picker("Target App", selection: targetAppBinding) {
                        Text("Auto-detect on record / select...").tag(Optional<pid_t>.none)
                        ForEach(engine.runningApps) { app in
                            Text(app.name).tag(Optional(app.pid))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(engine.isActiveSession)

                    Button(action: { engine.refreshRunningApps() }) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Refresh running apps")
                    .disabled(engine.isActiveSession)
                }

                if engine.config.isolationMode == .backgroundPID {
                    Text("Sends clicks directly to the target app process without moving your mouse. Keep the target tab in its own visible window (not minimized) while using another window or app.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                } else {
                    Text("Automatically pauses whenever you switch to another app and resumes when you switch back. Works with every macOS app and game.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            } else if let detected = engine.lastDetectedApp {
                HStack(spacing: 6) {
                    Text("Detected clicks on **\(detected.name)**.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Isolate to \(detected.name)") {
                        engine.selectTargetApp(detected, enableBackgroundMode: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(engine.isActiveSession)
                }
            }
        }
    }

    private var targetAppBinding: Binding<pid_t?> {
        Binding(
            get: { engine.config.targetAppPID },
            set: { newPID in
                if let newPID, let app = engine.runningApps.first(where: { $0.pid == newPID }) {
                    engine.config.targetAppPID = app.pid
                    engine.config.targetAppName = app.name
                } else {
                    engine.config.targetAppPID = nil
                    engine.config.targetAppName = ""
                }
            }
        )
    }

    // MARK: - Standard Mode

    private var standardModeView: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("Click Interval") {
                intervalSection
                    .padding(.vertical, 4)
            }

            HStack(alignment: .top, spacing: 12) {
                GroupBox("Click Options") {
                    clickOptionsSection
                        .padding(.vertical, 4)
                }

                GroupBox("Repeat") {
                    repeatSection
                        .padding(.vertical, 4)
                }
            }

            GroupBox("Click Location") {
                locationSection
                    .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Record & Replay Mode

    private var recordReplayModeView: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("Record Your Clicks") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Button(action: { engine.toggleRecording() }) {
                            Label(
                                engine.isRecording ? "Stop Recording" : "Record Clicks",
                                systemImage: engine.isRecording ? "stop.circle.fill" : "record.circle"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(engine.isRecording ? .red : .pink)
                        .disabled(engine.isRunning)

                        if !engine.recordedClicks.isEmpty && !engine.isRecording {
                            Button("+ Append") {
                                engine.startRecording(append: true)
                            }
                            .buttonStyle(.bordered)
                            .disabled(engine.isActiveSession)
                        }

                        Spacer()

                        if !engine.recordedClicks.isEmpty {
                            Button("Clear") {
                                engine.clearRecordedClicks()
                            }
                            .buttonStyle(.bordered)
                            .disabled(engine.isRunning || engine.isRecording)
                        }
                    }

                    if engine.isRecording {
                        HStack(spacing: 6) {
                            Image(systemName: "hand.tap.fill")
                                .foregroundColor(.red)
                            Text("Click anywhere outside this window to record positions, target app & timing. Press \(engine.config.hotkey.rawValue) when done.")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    recordedStepsList
                }
                .padding(.vertical, 4)
            }

            GroupBox("Replay Options") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Toggle("Use recorded timing", isOn: $engine.config.useRecordedTiming)
                            .toggleStyle(.checkbox)
                            .disabled(engine.isActiveSession || engine.isRecording)

                        Spacer()

                        if engine.config.useRecordedTiming {
                            HStack(spacing: 4) {
                                Text("Speed:")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { mult in
                                    Button(mult == 1.0 ? "1x" : String(format: "%.1fx", mult)) {
                                        engine.config.replaySpeedMultiplier = mult
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(engine.config.replaySpeedMultiplier == mult ? .accentColor : .secondary)
                                    .controlSize(.mini)
                                    .disabled(engine.isActiveSession || engine.isRecording)
                                }
                            }
                        } else {
                            HStack(spacing: 4) {
                                Text("Interval (ms):")
                                    .font(.caption)
                                TextField("100", value: $engine.config.intervalMilliseconds, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 64)
                                    .disabled(engine.isActiveSession || engine.isRecording)
                            }
                        }
                    }

                    HStack(spacing: 12) {
                        HStack(spacing: 4) {
                            Text("Loop delay (ms):")
                                .font(.caption)
                            TextField("300", value: $engine.config.replayLoopDelayMs, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 64)
                                .disabled(engine.isActiveSession || engine.isRecording)
                        }

                        Spacer()

                        Picker("Loops", selection: $engine.config.replayRepeatMode) {
                            ForEach(RepeatMode.allCases) { mode in
                                Text(mode == .fixedCount ? "Fixed Loops" : mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 115)
                        .disabled(engine.isActiveSession || engine.isRecording)

                        if engine.config.replayRepeatMode == .fixedCount {
                            TextField("5", value: $engine.config.replayMaxLoops, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 48)
                                .disabled(engine.isActiveSession || engine.isRecording)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var recordedStepsList: some View {
        Group {
            if engine.recordedClicks.isEmpty {
                VStack(spacing: 4) {
                    Text("No clicks recorded yet")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                    Text("Click \"Record Clicks\", perform your clicks on the target app, then press \(engine.config.hotkey.rawValue) to replay.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 84)
                .background(Color.secondary.opacity(0.06))
                .cornerRadius(6)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(engine.recordedClicks.enumerated()), id: \.element.id) { index, step in
                            let isCurrent = engine.isActiveSession && index == engine.currentReplayIndex
                            HStack(spacing: 6) {
                                Text("#\(index + 1)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundColor(isCurrent ? .accentColor : .secondary)
                                    .frame(width: 26, alignment: .leading)

                                Text(step.button.rawValue)
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.15))
                                    .cornerRadius(4)

                                Text("(\(Int(step.x)), \(Int(step.y)))")
                                    .font(.caption.monospacedDigit())

                                if let appName = step.targetAppName {
                                    Text(appName)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Text("+\(step.delayBeforeMs) ms")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)

                                Button(action: { engine.deleteRecordedClick(id: step.id) }) {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                                .disabled(engine.isRunning)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(isCurrent ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.06))
                            .cornerRadius(5)
                        }
                    }
                    .padding(4)
                }
                .frame(height: 108)
                .background(Color.secondary.opacity(0.04))
                .cornerRadius(6)
            }
        }
    }

    // MARK: - Standard Mode Subsections

    private var intervalSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                numericField(title: "Hours", value: $engine.config.intervalHours, range: 0...24)
                numericField(title: "Mins", value: $engine.config.intervalMinutes, range: 0...59)
                numericField(title: "Secs", value: $engine.config.intervalSeconds, range: 0...59)
                numericField(title: "Ms", value: $engine.config.intervalMilliseconds, range: 0...999)
            }
            .disabled(engine.isActiveSession)

            HStack(spacing: 6) {
                Text("Presets:")
                    .font(.caption)
                    .foregroundColor(.secondary)
                ForEach([10, 50, 100, 500, 1000], id: \.self) { ms in
                    Button(ms >= 1000 ? "\(ms / 1000)s" : "\(ms)ms") {
                        applyIntervalPreset(ms: ms)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(engine.isActiveSession)
                }

                Spacer()

                Text(String(format: "%.1f CPS", engine.config.clicksPerSecond))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            HStack {
                Text("Random jitter (± ms):")
                    .font(.caption)
                TextField("0", value: $engine.config.randomJitterMs, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 64)
                    .disabled(engine.isActiveSession)
                Spacer()
                if engine.config.baseIntervalMs < 10 {
                    Text("Very fast (<10ms)")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }
            }
        }
    }

    private var clickOptionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Button", selection: $engine.config.mouseButton) {
                ForEach(MouseButtonType.allCases) { button in
                    Text(button.rawValue).tag(button)
                }
            }
            .pickerStyle(.menu)

            Picker("Click", selection: $engine.config.clickType) {
                ForEach(ClickType.allCases) { type in
                    Text(type.rawValue).tag(type)
                }
            }
            .pickerStyle(.segmented)
        }
        .disabled(engine.isActiveSession)
    }

    private var repeatSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Mode", selection: $engine.config.repeatMode) {
                ForEach(RepeatMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.radioGroup)

            if engine.config.repeatMode == .fixedCount {
                HStack {
                    Text("Count:")
                        .font(.caption)
                    TextField("100", value: $engine.config.maxClicks, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 72)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(engine.isActiveSession)
    }

    private var locationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Location", selection: $engine.config.locationMode) {
                    ForEach(LocationMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .disabled(engine.isActiveSession)

                Spacer()

                Text("Cursor: \(Int(engine.liveCursorPosition.x)), \(Int(engine.liveCursorPosition.y))")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            if engine.config.locationMode == .fixedPoint {
                HStack(spacing: 8) {
                    Text("X:")
                        .font(.caption)
                    TextField("X", value: $engine.config.fixedX, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 70)
                        .disabled(engine.isActiveSession)

                    Text("Y:")
                        .font(.caption)
                    TextField("Y", value: $engine.config.fixedY, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 70)
                        .disabled(engine.isActiveSession)

                    Spacer()

                    Button(captureButtonTitle) {
                        engine.startPositionCapture()
                    }
                    .controlSize(.small)
                    .disabled(engine.isActiveSession || engine.captureCountdown != nil)
                }
            }
        }
    }

    // MARK: - Safety & Footer

    private var safetySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Hotkey:", selection: $engine.config.hotkey) {
                    ForEach(HotkeyOption.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 270)

                Spacer()

                Toggle("Always on Top", isOn: $engine.config.alwaysOnTop)
                    .toggleStyle(.checkbox)
            }

            if engine.config.hotkey == .mKey {
                Text("Tip: 'M' toggles Start/Pause globally while open. Switch hotkey or quit when typing.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Toggle("Top-left corner failsafe (move cursor to 0,0 to pause immediately)", isOn: $engine.config.cornerFailsafeEnabled)
                .toggleStyle(.checkbox)
                .font(.caption)
        }
    }

    private var footerControls: some View {
        HStack(spacing: 8) {
            Text("Start / Pause key: \(engine.config.hotkey.rawValue)")
                .font(.caption)
                .foregroundColor(.secondary)

            Spacer()

            if engine.isActiveSession {
                Button("Stop & Reset") {
                    engine.stopAndReset()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            Button(action: { engine.toggleStartPause() }) {
                Label(primaryActionTitle, systemImage: primaryActionIcon)
                    .frame(minWidth: 145)
            }
            .buttonStyle(.borderedProminent)
            .tint(primaryActionTint)
            .controlSize(.large)
            .disabled(engine.isRecording)
            .keyboardShortcut(.return, modifiers: [.command])
        }
    }

    private var primaryActionTitle: String {
        switch engine.state {
        case .idle:
            return "Start (\(engine.config.hotkey.rawValue))"
        case .running:
            return "Pause (\(engine.config.hotkey.rawValue))"
        case .paused:
            return "Resume (\(engine.config.hotkey.rawValue))"
        case .recording:
            return "Recording..."
        }
    }

    private var primaryActionIcon: String {
        switch engine.state {
        case .idle, .paused:
            return "play.fill"
        case .running:
            return "pause.fill"
        case .recording:
            return "record.circle"
        }
    }

    private var primaryActionTint: Color {
        switch engine.state {
        case .idle: return .accentColor
        case .running: return .orange
        case .paused: return .green
        case .recording: return .red
        }
    }

    private var captureButtonTitle: String {
        if let countdown = engine.captureCountdown {
            return "Capturing in \(countdown)s..."
        }
        return "Capture in 3s"
    }

    private func numericField(title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            TextField(title, value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .onChange(of: value.wrappedValue) { newVal in
                    let clamped = min(max(newVal, range.lowerBound), range.upperBound)
                    if clamped != newVal {
                        value.wrappedValue = clamped
                    }
                }
        }
    }

    private func applyIntervalPreset(ms: Int) {
        engine.config.intervalHours = 0
        engine.config.intervalMinutes = 0
        engine.config.intervalSeconds = ms / 1000
        engine.config.intervalMilliseconds = ms % 1000
    }
}
