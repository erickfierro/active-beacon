import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

public struct BatteryState: Sendable, Equatable {
    public let percent: Int
    public let isOnBattery: Bool

    public init(percent: Int, isOnBattery: Bool) {
        self.percent = percent
        self.isOnBattery = isOnBattery
    }
}

public protocol IdleMonitoring: Sendable {
    func secondsSinceLastInput() -> Double
}

public protocol PowerAsserting: Sendable {
    func acquire()
    func release()
    func declareUserActivity()
}

public protocol ActivityEmitting: Sendable {
    func isAccessibilityGranted() -> Bool
    func requestAccessibilityPrompt() -> Bool
    @discardableResult
    func emitPulse(mode: PulseMode) async -> Bool
}

public protocol TeamsMonitoring: Sendable {
    func isTeamsRunning() -> Bool
}

public protocol BatteryMonitoring: Sendable {
    func currentBatteryState() -> BatteryState?
}

public final class MacTeamsMonitor: TeamsMonitoring {
    private static let teamsBundleIdentifiers = [
        "com.microsoft.teams2",
        "com.microsoft.teams"
    ]

    public init() {}

    public func isTeamsRunning() -> Bool {
        Self.teamsBundleIdentifiers.contains { bundleID in
            !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        }
    }
}

public final class MacBatteryMonitor: BatteryMonitoring {
    public init() {}

    public func currentBatteryState() -> BatteryState? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }

        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  let type = desc["Type"] as? String,
                  type == "InternalBattery",
                  let current = desc["Current Capacity"] as? Int,
                  let maxCap = desc["Max Capacity"] as? Int,
                  maxCap > 0 else {
                continue
            }

            let percent = max(0, min(100, Int((Double(current) / Double(maxCap) * 100.0).rounded())))
            let sourceState = desc["Power Source State"] as? String
            let isOnBattery = (sourceState == "Battery Power")
            return BatteryState(percent: percent, isOnBattery: isOnBattery)
        }

        return nil
    }
}

public final class MacIdleMonitor: IdleMonitoring {
    private static let trackedEventTypes: [CGEventType] = [
        .mouseMoved,
        .leftMouseDown,
        .rightMouseDown,
        .otherMouseDown,
        .keyDown,
        .flagsChanged,
        .scrollWheel
    ]

    public init() {}

    public func secondsSinceLastInput() -> Double {
        var minimumIdle = Double.greatestFiniteMagnitude
        for eventType in Self.trackedEventTypes {
            let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: eventType)
            if seconds.isFinite, seconds >= 0, seconds < minimumIdle {
                minimumIdle = seconds
            }
        }
        return minimumIdle == Double.greatestFiniteMagnitude ? 0 : minimumIdle
    }
}

/// Safety invariant: `@unchecked Sendable` is safe because all mutable state
/// (`assertionID`, `isHoldingAssertion`, `userActivityAssertionID`) is strictly guarded by `lock`.
public final class MacPowerAssertion: PowerAsserting, @unchecked Sendable {
    private let lock = NSLock()
    private var assertionID: IOPMAssertionID = 0
    private var isHoldingAssertion = false
    private var userActivityAssertionID: IOPMAssertionID = 0

    public init() {}

    deinit {
        release()
    }

    public func acquire() {
        lock.lock()
        defer { lock.unlock() }
        guard !isHoldingAssertion else { return }

        var newID: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            "PreventUserIdleDisplaySleep" as CFString,
            IOPMAssertionLevel(255),
            "ActiveBeacon keeping session active" as CFString,
            &newID
        )
        if result == kIOReturnSuccess {
            assertionID = newID
            isHoldingAssertion = true
        }
    }

    public func release() {
        lock.lock()
        defer { lock.unlock() }

        if isHoldingAssertion {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
            isHoldingAssertion = false
        }

        if userActivityAssertionID != 0 {
            IOPMAssertionRelease(userActivityAssertionID)
            userActivityAssertionID = 0
        }
    }

    public func declareUserActivity() {
        lock.lock()
        defer { lock.unlock() }

        var activityID = userActivityAssertionID
        let result = IOPMAssertionDeclareUserActivity(
            "ActiveBeacon activity pulse" as CFString,
            kIOPMUserActiveLocal,
            &activityID
        )
        if result == kIOReturnSuccess {
            userActivityAssertionID = activityID
        }
    }
}

public final class MacActivityEmitter: ActivityEmitting {
    // Virtual keycode 79 = F18 on macOS (harmless: does not change brightness or volume).
    private static let f18KeyCode: CGKeyCode = 79

    public init() {}

    public func isAccessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public func requestAccessibilityPrompt() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    public func emitPulse(mode: PulseMode) async -> Bool {
        switch mode {
        case .mouse:
            return await emitMouseMicroMove()
        case .key:
            return await emitHarmlessKey()
        }
    }

    private func displayBounds(containing point: CGPoint) -> CGRect {
        var displayID: CGDirectDisplayID = 0
        var matchingCount: UInt32 = 0
        let err = CGGetDisplaysWithPoint(point, 1, &displayID, &matchingCount)
        if err == .success && matchingCount > 0 {
            return CGDisplayBounds(displayID)
        }
        return CGDisplayBounds(CGMainDisplayID())
    }

    private func emitMouseMicroMove() async -> Bool {
        guard let currentPos = CGEvent(source: nil)?.location else {
            return false
        }

        let bounds = displayBounds(containing: currentPos)
        let deltaX: CGFloat = (currentPos.x + 2.0 <= bounds.maxX) ? 1.0 : -1.0
        let offsetPos = CGPoint(x: currentPos.x + deltaX, y: currentPos.y)

        guard let moveOut = CGEvent(
            mouseEventSource: nil,
            mouseType: .mouseMoved,
            mouseCursorPosition: offsetPos,
            mouseButton: .left
        ) else {
            return false
        }
        moveOut.setIntegerValueField(.mouseEventDeltaX, value: Int64(deltaX))
        moveOut.setIntegerValueField(.mouseEventDeltaY, value: 0)
        moveOut.post(tap: .cghidEventTap)

        try? await Task.sleep(for: .milliseconds(20))

        // Only return cursor if the user hasn't moved it in the meantime.
        if let afterPos = CGEvent(source: nil)?.location {
            let movedAway = abs(afterPos.x - offsetPos.x) > 0.5 || abs(afterPos.y - offsetPos.y) > 0.5
            if movedAway {
                return true
            }
        }

        guard let moveBack = CGEvent(
            mouseEventSource: nil,
            mouseType: .mouseMoved,
            mouseCursorPosition: currentPos,
            mouseButton: .left
        ) else {
            return true
        }
        moveBack.setIntegerValueField(.mouseEventDeltaX, value: Int64(-deltaX))
        moveBack.setIntegerValueField(.mouseEventDeltaY, value: 0)
        moveBack.post(tap: .cghidEventTap)
        return true
    }

    private func emitHarmlessKey() async -> Bool {
        guard let keyDown = CGEvent(
            keyboardEventSource: nil,
            virtualKey: Self.f18KeyCode,
            keyDown: true
        ),
        let keyUp = CGEvent(
            keyboardEventSource: nil,
            virtualKey: Self.f18KeyCode,
            keyDown: false
        ) else {
            return false
        }

        keyDown.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(15))
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
