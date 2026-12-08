import Foundation
import CoreGraphics
import Carbon

enum AppMode: String, CaseIterable, Identifiable {
    case standard = "Auto Click"
    case recordReplay = "Record & Replay"

    var id: String { rawValue }
}

enum EngineState: Equatable {
    case idle
    case recording
    case running
    case paused

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .recording: return "Recording"
        case .running: return "Running"
        case .paused: return "Paused"
        }
    }
}

enum MouseButtonType: String, CaseIterable, Identifiable, Codable, Sendable {
    case left = "Left"
    case right = "Right"
    case middle = "Middle"

    var id: String { rawValue }

    var cgMouseButton: CGMouseButton {
        switch self {
        case .left: return .left
        case .right: return .right
        case .middle: return .center
        }
    }

    var downEventType: CGEventType {
        switch self {
        case .left: return .leftMouseDown
        case .right: return .rightMouseDown
        case .middle: return .otherMouseDown
        }
    }

    var upEventType: CGEventType {
        switch self {
        case .left: return .leftMouseUp
        case .right: return .rightMouseUp
        case .middle: return .otherMouseUp
        }
    }
}

enum ClickType: String, CaseIterable, Identifiable, Sendable {
    case single = "Single"
    case double = "Double"

    var id: String { rawValue }
}

enum LocationMode: String, CaseIterable, Identifiable, Sendable {
    case currentCursor = "Current Cursor"
    case fixedPoint = "Fixed Coordinates"

    var id: String { rawValue }
}

enum RepeatMode: String, CaseIterable, Identifiable, Sendable {
    case untilStopped = "Until Paused"
    case fixedCount = "Fixed Count"

    var id: String { rawValue }
}

/// How clicks are isolated when targeting a single macOS application.
enum AppIsolationMode: String, CaseIterable, Identifiable, Sendable {
    case disabled = "Off (Global)"
    case backgroundPID = "Background (Free Mouse)"
    case activeOnlyGuard = "Only When Focused"

    var id: String { rawValue }
}

struct TargetAppInfo: Identifiable, Hashable, Sendable {
    let pid: pid_t
    let name: String
    let bundleIdentifier: String

    var id: pid_t { pid }
}

enum HotkeyOption: String, CaseIterable, Identifiable, Sendable {
    case mKey = "M"
    case f6 = "F6"
    case cmdShiftK = "⌘⇧K"
    case optShiftC = "⌥⇧C"

    var id: String { rawValue }

    var keyCode: UInt32 {
        switch self {
        case .mKey: return UInt32(kVK_ANSI_M)
        case .f6: return UInt32(kVK_F6)
        case .cmdShiftK: return UInt32(kVK_ANSI_K)
        case .optShiftC: return UInt32(kVK_ANSI_C)
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .mKey: return 0
        case .f6: return 0
        case .cmdShiftK: return UInt32(cmdKey | shiftKey)
        case .optShiftC: return UInt32(optionKey | shiftKey)
        }
    }
}

struct RecordedClick: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    var x: Double
    var y: Double
    var button: MouseButtonType
    var delayBeforeMs: Int
    var targetAppName: String?

    init(
        id: UUID = UUID(),
        x: Double,
        y: Double,
        button: MouseButtonType,
        delayBeforeMs: Int,
        targetAppName: String? = nil
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.button = button
        self.delayBeforeMs = max(0, delayBeforeMs)
        self.targetAppName = targetAppName
    }

    var point: CGPoint {
        CGPoint(x: x, y: y)
    }
}

struct ClickerConfig: Equatable, Sendable {
    var mode: AppMode = .standard

    // Standard auto-click settings
    var intervalHours: Int = 0
    var intervalMinutes: Int = 0
    var intervalSeconds: Int = 0
    var intervalMilliseconds: Int = 100

    var randomJitterMs: Int = 0
    var mouseButton: MouseButtonType = .left
    var clickType: ClickType = .single
    var locationMode: LocationMode = .currentCursor
    var fixedX: Double = 500
    var fixedY: Double = 500

    var repeatMode: RepeatMode = .untilStopped
    var maxClicks: Int = 100

    // Record & Replay settings
    var useRecordedTiming: Bool = true
    var replaySpeedMultiplier: Double = 1.0
    var replayLoopDelayMs: Int = 300
    var replayRepeatMode: RepeatMode = .untilStopped
    var replayMaxLoops: Int = 5

    // Per-App Isolation settings
    var isolationMode: AppIsolationMode = .disabled
    var targetAppPID: pid_t? = nil
    var targetAppName: String = ""

    // Global hotkey & safety
    var hotkey: HotkeyOption = .mKey
    var cornerFailsafeEnabled: Bool = true
    var alwaysOnTop: Bool = true

    var baseIntervalMs: Int {
        let total = (((intervalHours * 60) + intervalMinutes) * 60 + intervalSeconds) * 1000 + intervalMilliseconds
        return max(1, total)
    }

    var clicksPerSecond: Double {
        1000.0 / Double(baseIntervalMs)
    }
}
