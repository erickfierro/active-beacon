import AppKit
import Foundation
import IOKit.ps
import Observation
import notify

@MainActor
@Observable
public final class BeaconEngine {
    public private(set) var config: BeaconConfig
    public private(set) var isActive: Bool = false
    public private(set) var isScreenLocked: Bool = false
    public private(set) var isTeamsRunning: Bool
    public private(set) var batteryState: BatteryState?
    public private(set) var startedAt: Date?
    public private(set) var expiresAt: Date?
    public private(set) var totalDurationSeconds: Int?
    public private(set) var activePreset: DurationPreset?
    public private(set) var currentIdleSeconds: Double = 0
    public private(set) var nextTargetIdleSeconds: Double?
    public private(set) var pulseCount: Int = 0
    public private(set) var lastPulseAt: Date?
    public private(set) var lastTickDate: Date
    public private(set) var accessibilityGranted: Bool

    public var isPausedForScreenLock: Bool {
        isActive && isScreenLocked && config.pauseWhenScreenLocked
    }

    public var isPausedForTeamsNotRunning: Bool {
        isActive && config.onlyWhenTeamsRunning && !isTeamsRunning
    }

    public var isEffectivelyPaused: Bool {
        isPausedForScreenLock || isPausedForTeamsNotRunning
    }

    public var onQuitRequested: (@MainActor () -> Void)?
    public var onStateChanged: (@MainActor () -> Void)?
    public var onTick: (@MainActor () -> Void)?

    private let idleMonitor: IdleMonitoring
    private let powerAssertion: PowerAsserting
    private let activityEmitter: ActivityEmitting
    private let teamsMonitor: TeamsMonitoring
    private let batteryMonitor: BatteryMonitoring
    private let configStore: ConfigStore
    private let now: @Sendable () -> Date
    private let targetSelector: @Sendable (Int, Int) -> Double

    /// Safety invariant: `@unchecked Sendable` is safe because all mutable state
    /// (`tickTask`, distributed observers, workspace observers) is strictly guarded by `lock`.
    private final class LifecycleResources: @unchecked Sendable {
        private let lock = NSLock()
        var tickTask: Task<Void, Never>?
        var distributedObservers: [NSObjectProtocol] = []
        var workspaceObservers: [NSObjectProtocol] = []
        var powerSourceNotifyToken: Int32 = NOTIFY_TOKEN_INVALID

        func setTickTask(_ task: Task<Void, Never>?) {
            lock.lock()
            let previous = tickTask
            tickTask = task
            lock.unlock()
            previous?.cancel()
        }

        func hasTickTask() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return tickTask != nil
        }

        func setObservers(
            distributed: [NSObjectProtocol],
            workspace: [NSObjectProtocol],
            powerSourceNotifyToken: Int32 = NOTIFY_TOKEN_INVALID
        ) {
            lock.lock()
            self.distributedObservers = distributed
            self.workspaceObservers = workspace
            self.powerSourceNotifyToken = powerSourceNotifyToken
            lock.unlock()
        }

        deinit {
            lock.lock()
            let task = tickTask
            let distObs = distributedObservers
            let wsObs = workspaceObservers
            let powerToken = powerSourceNotifyToken
            tickTask = nil
            distributedObservers = []
            workspaceObservers = []
            powerSourceNotifyToken = NOTIFY_TOKEN_INVALID
            lock.unlock()

            task?.cancel()
            let dCenter = DistributedNotificationCenter.default()
            for obs in distObs { dCenter.removeObserver(obs) }
            let wsCenter = NSWorkspace.shared.notificationCenter
            for obs in wsObs { wsCenter.removeObserver(obs) }
            if powerToken != NOTIFY_TOKEN_INVALID {
                notify_cancel(powerToken)
            }
        }
    }

    private let lifecycle = LifecycleResources()
    private var isEmittingPulse = false
    private var isForegroundUIActive = false
    private let hasSystemObservers: Bool
    private var hasPowerSourceObserver = false
    private var lastBackgroundStatusSyncAt: Date?

    public init(
        idleMonitor: IdleMonitoring = MacIdleMonitor(),
        powerAssertion: PowerAsserting = MacPowerAssertion(),
        activityEmitter: ActivityEmitting = MacActivityEmitter(),
        teamsMonitor: TeamsMonitoring = MacTeamsMonitor(),
        batteryMonitor: BatteryMonitoring = MacBatteryMonitor(),
        configStore: ConfigStore = ConfigStore(),
        observeScreenLockNotifications: Bool = true,
        now: @escaping @Sendable () -> Date = { Date() },
        targetSelector: @escaping @Sendable (Int, Int) -> Double = { minSec, maxSec in
            if minSec >= maxSec {
                return Double(minSec)
            }
            return Double.random(in: Double(minSec)...Double(maxSec))
        }
    ) {
        self.idleMonitor = idleMonitor
        self.powerAssertion = powerAssertion
        self.activityEmitter = activityEmitter
        self.teamsMonitor = teamsMonitor
        self.batteryMonitor = batteryMonitor
        self.configStore = configStore
        self.now = now
        self.targetSelector = targetSelector

        self.config = configStore.load()
        self.accessibilityGranted = activityEmitter.isAccessibilityGranted()
        self.currentIdleSeconds = idleMonitor.secondsSinceLastInput()
        self.isTeamsRunning = teamsMonitor.isTeamsRunning()
        self.batteryState = batteryMonitor.currentBatteryState()
        self.lastTickDate = now()
        self.hasSystemObservers = observeScreenLockNotifications

        if observeScreenLockNotifications {
            setupSystemObservers()
        }
    }

    deinit {}

    public func setForegroundUIActive(_ active: Bool) {
        guard isForegroundUIActive != active else { return }
        isForegroundUIActive = active
        if isActive {
            restartLoopIfActive()
        }
    }

    private func setupSystemObservers() {
        let distCenter = DistributedNotificationCenter.default()
        let lockObs = distCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.setScreenLocked(true)
            }
        }
        let unlockObs = distCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.setScreenLocked(false)
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        let wakeObs = wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshStatus()
                await self?.tick()
            }
        }
        let launchObs = wsCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleRunningAppsChanged()
            }
        }
        let terminateObs = wsCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleRunningAppsChanged()
            }
        }

        var powerToken: Int32 = NOTIFY_TOKEN_INVALID
        let notifyStatus = notify_register_dispatch(kIOPSNotifyPowerSource, &powerToken, .main) { [weak self] _ in
            Task { @MainActor in
                self?.handlePowerSourceChanged()
            }
        }
        hasPowerSourceObserver = (notifyStatus == NOTIFY_STATUS_OK)
        if !hasPowerSourceObserver {
            powerToken = NOTIFY_TOKEN_INVALID
        }

        lifecycle.setObservers(
            distributed: [lockObs, unlockObs],
            workspace: [wakeObs, launchObs, terminateObs],
            powerSourceNotifyToken: powerToken
        )
    }

    internal func handlePowerSourceChanged() {
        let previous = batteryState
        syncBatteryStatus()
        if isActive,
           config.disableOnLowBattery,
           let batteryState,
           batteryState.isOnBattery,
           batteryState.percent <= config.lowBatteryThresholdPercent {
            deactivate()
            return
        }
        if batteryState != previous {
            onStateChanged?()
        }
    }

    private func handleRunningAppsChanged() {
        let wasPaused = isEffectivelyPaused
        syncTeamsStatus()
        guard isActive else { return }

        reconcilePowerAssertion()
        if wasPaused && !isEffectivelyPaused {
            nextTargetIdleSeconds = targetSelector(config.minIdleSeconds, config.maxIdleSeconds)
        }
        onStateChanged?()
    }

    public func setScreenLocked(_ locked: Bool) {
        guard isScreenLocked != locked else { return }
        let wasPaused = isEffectivelyPaused
        isScreenLocked = locked
        if isActive {
            reconcilePowerAssertion()
            if wasPaused && !isEffectivelyPaused {
                nextTargetIdleSeconds = targetSelector(config.minIdleSeconds, config.maxIdleSeconds)
            }
        }
        onStateChanged?()
    }

    public func refreshStatus() {
        syncAccessibilityStatus()
        syncIdleSeconds()
        syncTeamsStatus()
        syncBatteryStatus()
        if isActive {
            lastTickDate = now()
        }
    }

    public func refreshAccessibilityStatus() {
        let previous = accessibilityGranted
        syncAccessibilityStatus()
        if accessibilityGranted != previous {
            onStateChanged?()
        }
    }

    public func requestAccessibilityPermission() {
        _ = activityEmitter.requestAccessibilityPrompt()
        syncAccessibilityStatus()
        onStateChanged?()
    }

    private func syncAccessibilityStatus() {
        let granted = activityEmitter.isAccessibilityGranted()
        if accessibilityGranted != granted {
            accessibilityGranted = granted
        }
    }

    private func syncIdleSeconds() {
        let newIdle = idleMonitor.secondsSinceLastInput()
        if abs(currentIdleSeconds - newIdle) >= 0.05 || newIdle < currentIdleSeconds {
            currentIdleSeconds = newIdle
        }
    }

    private func syncTeamsStatus() {
        let running = teamsMonitor.isTeamsRunning()
        if isTeamsRunning != running {
            isTeamsRunning = running
        }
    }

    private func syncBatteryStatus() {
        let state = batteryMonitor.currentBatteryState()
        if batteryState != state {
            batteryState = state
        }
    }

    private func reconcilePowerAssertion() {
        if isActive && config.preventDisplaySleep && !isEffectivelyPaused {
            powerAssertion.acquire()
        } else {
            powerAssertion.release()
        }
    }

    public func activate(forSeconds: Int? = nil, until: Date? = nil, preset: DurationPreset? = nil) {
        let currentDate = now()
        lastTickDate = currentDate
        if let forSeconds, forSeconds > 0 {
            expiresAt = currentDate.addingTimeInterval(TimeInterval(forSeconds))
            totalDurationSeconds = forSeconds
        } else if let until {
            expiresAt = until
            totalDurationSeconds = max(1, Int(ceil(until.timeIntervalSince(currentDate))))
        } else {
            expiresAt = nil
            totalDurationSeconds = nil
        }

        activePreset = resolvePreset(explicit: preset, forSeconds: forSeconds, until: until, relativeTo: currentDate)

        if !isActive {
            startedAt = currentDate
            pulseCount = 0
            lastPulseAt = nil
        }

        isActive = true
        refreshStatus()
        nextTargetIdleSeconds = targetSelector(config.minIdleSeconds, config.maxIdleSeconds)

        reconcilePowerAssertion()
        startLoopIfNeeded()
        onStateChanged?()
    }

    public func extend(bySeconds seconds: Int) throws {
        guard seconds > 0 else {
            throw DurationParserError.nonPositiveDuration
        }
        guard seconds <= DurationParser.maxDurationSeconds else {
            throw DurationParserError.durationTooLarge("\(seconds)s")
        }

        let currentDate = now()
        lastTickDate = currentDate
        if !isActive {
            activate(forSeconds: seconds, preset: .custom)
            return
        }

        if let currentExpires = expiresAt {
            let newExpires = currentExpires.addingTimeInterval(TimeInterval(seconds))
            let maxExpires = currentDate.addingTimeInterval(TimeInterval(DurationParser.maxDurationSeconds))
            guard newExpires <= maxExpires else {
                throw DurationParserError.durationTooLarge("\(seconds)s")
            }
            expiresAt = newExpires
            totalDurationSeconds = max(1, Int(ceil(newExpires.timeIntervalSince(currentDate))))
        } else {
            expiresAt = currentDate.addingTimeInterval(TimeInterval(seconds))
            totalDurationSeconds = seconds
        }

        activePreset = .custom
        restartLoopIfActive()
        onStateChanged?()
    }

    public func deactivate() {
        lifecycle.setTickTask(nil)
        powerAssertion.release()

        isActive = false
        startedAt = nil
        expiresAt = nil
        totalDurationSeconds = nil
        activePreset = nil
        nextTargetIdleSeconds = nil
        onStateChanged?()
    }

    private func resolvePreset(
        explicit: DurationPreset?,
        forSeconds: Int?,
        until: Date?,
        relativeTo currentDate: Date
    ) -> DurationPreset {
        if let explicit {
            return explicit
        }
        if let forSeconds, forSeconds > 0 {
            switch forSeconds {
            case 1800: return .minutes30
            case 3600: return .hours1
            case 7200: return .hours2
            case 14400: return .hours4
            default: return .custom
            }
        }
        if let until {
            if let endOfDayDate = try? DurationParser.parseNextClockTime(config.endOfDayTime, relativeTo: currentDate),
               abs(until.timeIntervalSince(endOfDayDate)) <= 60 {
                return .endOfDay
            }
            return .custom
        }
        return .indefinite
    }

    public func toggle(forSeconds: Int? = nil, until: Date? = nil) {
        if isActive {
            deactivate()
        } else {
            activate(forSeconds: forSeconds, until: until)
        }
    }

    public func updateConfig(_ newConfig: BeaconConfig) {
        let clamped = newConfig.clamped()
        config = clamped
        try? configStore.save(clamped)

        if isActive {
            reconcilePowerAssertion()
            nextTargetIdleSeconds = targetSelector(clamped.minIdleSeconds, clamped.maxIdleSeconds)
        }
        onStateChanged?()
    }

    public func remainingSeconds(at date: Date? = nil) -> Int? {
        guard isActive, let expiresAt else { return nil }
        let reference = date ?? now()
        return max(0, Int(ceil(expiresAt.timeIntervalSince(reference))))
    }

    public func sessionElapsedSeconds(at date: Date? = nil) -> Int? {
        guard isActive, let startedAt else { return nil }
        let reference = date ?? now()
        return max(0, Int(floor(reference.timeIntervalSince(startedAt))))
    }

    public func tick() async {
        let currentDate = now()
        guard isActive else { return }
        lastTickDate = currentDate

        if !accessibilityGranted {
            syncAccessibilityStatus()
        }
        syncIdleSeconds()

        let needsPeriodicFallback = !hasSystemObservers
            || lastBackgroundStatusSyncAt.map { currentDate.timeIntervalSince($0) >= 30 } ?? true

        if config.onlyWhenTeamsRunning && (!hasSystemObservers || needsPeriodicFallback) {
            syncTeamsStatus()
        }
        if config.disableOnLowBattery && (!hasPowerSourceObserver || needsPeriodicFallback) {
            syncBatteryStatus()
        }
        if needsPeriodicFallback {
            lastBackgroundStatusSyncAt = currentDate
        }

        if let expiresAt, currentDate >= expiresAt {
            deactivate()
            return
        }

        if config.disableOnLowBattery,
           let batteryState,
           batteryState.isOnBattery,
           batteryState.percent <= config.lowBatteryThresholdPercent {
            deactivate()
            return
        }

        reconcilePowerAssertion()

        if isEffectivelyPaused {
            return
        }

        guard !isEmittingPulse else { return }

        let target = nextTargetIdleSeconds ?? targetSelector(config.minIdleSeconds, config.maxIdleSeconds)
        if nextTargetIdleSeconds == nil {
            nextTargetIdleSeconds = target
        }

        if currentIdleSeconds >= target {
            isEmittingPulse = true
            defer { isEmittingPulse = false }

            let emitted = await activityEmitter.emitPulse(mode: config.pulseMode)
            guard isActive else { return }

            if emitted {
                if config.preventDisplaySleep && !isEffectivelyPaused {
                    powerAssertion.declareUserActivity()
                }
                pulseCount += 1
                lastPulseAt = now()
                syncIdleSeconds()
            }
            nextTargetIdleSeconds = targetSelector(config.minIdleSeconds, config.maxIdleSeconds)
            onStateChanged?()
        }
    }

    public func statusSnapshot() -> BeaconStatus {
        refreshStatus()
        let currentDate = now()
        return BeaconStatus(
            isActive: isActive,
            isPausedForScreenLock: isPausedForScreenLock,
            isPausedForTeamsNotRunning: isPausedForTeamsNotRunning,
            isTeamsRunning: isTeamsRunning,
            onlyWhenTeamsRunning: config.onlyWhenTeamsRunning,
            disableOnLowBattery: config.disableOnLowBattery,
            lowBatteryThresholdPercent: config.lowBatteryThresholdPercent,
            batteryPercent: batteryState?.percent,
            isOnBatteryPower: batteryState?.isOnBattery ?? false,
            pulseMode: config.pulseMode,
            preventDisplaySleep: config.preventDisplaySleep,
            pauseWhenScreenLocked: config.pauseWhenScreenLocked,
            minIdleSeconds: config.minIdleSeconds,
            maxIdleSeconds: config.maxIdleSeconds,
            startedAt: startedAt,
            expiresAt: expiresAt,
            remainingSeconds: remainingSeconds(at: currentDate),
            sessionElapsedSeconds: sessionElapsedSeconds(at: currentDate),
            totalDurationSeconds: totalDurationSeconds,
            activePreset: activePreset,
            idleSeconds: currentIdleSeconds,
            nextTargetIdleSeconds: nextTargetIdleSeconds,
            pulseCount: pulseCount,
            lastPulseAt: lastPulseAt,
            accessibilityGranted: accessibilityGranted
        )
    }

    public func handleControlRequest(_ request: ControlRequest) -> ControlResponse {
        switch request.command {
        case .status:
            return ControlResponse(ok: true, status: statusSnapshot())

        case .on:
            do {
                try validateDurationSeconds(request.durationSeconds)
                let untilDate = try parseUntilDate(request.untilISO8601)
                applyOptionalConfigOverrides(from: request)
                activate(forSeconds: request.durationSeconds, until: untilDate)
                return ControlResponse(ok: true, message: "Active Beacon activado.", status: statusSnapshot())
            } catch {
                return ControlResponse(ok: false, message: error.localizedDescription, status: statusSnapshot())
            }

        case .off:
            deactivate()
            return ControlResponse(ok: true, message: "Active Beacon desactivado.", status: statusSnapshot())

        case .toggle:
            do {
                try validateDurationSeconds(request.durationSeconds)
                let untilDate = try parseUntilDate(request.untilISO8601)
                applyOptionalConfigOverrides(from: request)
                toggle(forSeconds: request.durationSeconds, until: untilDate)
                let msg = isActive ? "Active Beacon activado." : "Active Beacon desactivado."
                return ControlResponse(ok: true, message: msg, status: statusSnapshot())
            } catch {
                return ControlResponse(ok: false, message: error.localizedDescription, status: statusSnapshot())
            }

        case .extend:
            do {
                guard let seconds = request.durationSeconds else {
                    throw DurationParserError.nonPositiveDuration
                }
                try extend(bySeconds: seconds)
                return ControlResponse(ok: true, message: "Sesión extendida.", status: statusSnapshot())
            } catch {
                return ControlResponse(ok: false, message: error.localizedDescription, status: statusSnapshot())
            }

        case .config:
            applyOptionalConfigOverrides(from: request)
            return ControlResponse(ok: true, message: "Configuración actualizada.", status: statusSnapshot())

        case .quit:
            deactivate()
            let snapshot = statusSnapshot()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                self?.onQuitRequested?()
            }
            return ControlResponse(ok: true, message: "Cerrando Active Beacon.", status: snapshot)
        }
    }

    private func applyOptionalConfigOverrides(from request: ControlRequest) {
        var updated = config
        var changed = false
        if let pulseMode = request.pulseMode {
            updated.pulseMode = pulseMode
            changed = true
        }
        if let preventDisplaySleep = request.preventDisplaySleep {
            updated.preventDisplaySleep = preventDisplaySleep
            changed = true
        }
        if let pauseWhenScreenLocked = request.pauseWhenScreenLocked {
            updated.pauseWhenScreenLocked = pauseWhenScreenLocked
            changed = true
        }
        if let minIdleSeconds = request.minIdleSeconds {
            updated.minIdleSeconds = minIdleSeconds
            changed = true
        }
        if let maxIdleSeconds = request.maxIdleSeconds {
            updated.maxIdleSeconds = maxIdleSeconds
            changed = true
        }
        if let onlyWhenTeamsRunning = request.onlyWhenTeamsRunning {
            updated.onlyWhenTeamsRunning = onlyWhenTeamsRunning
            changed = true
        }
        if let disableOnLowBattery = request.disableOnLowBattery {
            updated.disableOnLowBattery = disableOnLowBattery
            changed = true
        }
        if let lowBatteryThresholdPercent = request.lowBatteryThresholdPercent {
            updated.lowBatteryThresholdPercent = lowBatteryThresholdPercent
            changed = true
        }
        if changed {
            updateConfig(updated)
        }
    }

    private func validateDurationSeconds(_ durationSeconds: Int?) throws {
        guard let durationSeconds else { return }
        guard durationSeconds > 0 else {
            throw DurationParserError.nonPositiveDuration
        }
        guard durationSeconds <= DurationParser.maxDurationSeconds else {
            throw DurationParserError.durationTooLarge("\(durationSeconds)s")
        }
    }

    private func parseUntilDate(_ raw: String?) throws -> Date? {
        guard let raw else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) {
            return date
        }
        let fallbackFormatter = ISO8601DateFormatter()
        if let date = fallbackFormatter.date(from: raw) {
            return date
        }
        throw DurationParserError.invalidTimeFormat(raw)
    }

    private func restartLoopIfActive() {
        lifecycle.setTickTask(nil)
        startLoopIfNeeded()
    }

    private func startLoopIfNeeded() {
        guard !lifecycle.hasTickTask() else { return }
        let task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let intervalSeconds: Int
                if let self, self.isForegroundUIActive || (self.remainingSeconds() ?? Int.max) <= 65 {
                    intervalSeconds = 1
                } else {
                    intervalSeconds = 5
                }
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                await self?.tick()
                self?.onTick?()
            }
        }
        lifecycle.setTickTask(task)
    }
}
