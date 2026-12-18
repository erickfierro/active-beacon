import Darwin
import Foundation
import Testing
@testable import BeaconCore

private final class MockIdleMonitor: IdleMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _idleSeconds: Double = 0

    var idleSeconds: Double {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _idleSeconds
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _idleSeconds = newValue
        }
    }

    func secondsSinceLastInput() -> Double {
        idleSeconds
    }
}

private final class MockPowerAssertion: PowerAsserting, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var acquireCount = 0
    private(set) var releaseCount = 0
    private(set) var declareUserActivityCount = 0
    private(set) var isHeld = false

    func acquire() {
        lock.lock()
        defer { lock.unlock() }
        acquireCount += 1
        isHeld = true
    }

    func release() {
        lock.lock()
        defer { lock.unlock() }
        releaseCount += 1
        isHeld = false
    }

    func declareUserActivity() {
        lock.lock()
        defer { lock.unlock() }
        declareUserActivityCount += 1
    }
}

private final class MockActivityEmitter: ActivityEmitting, @unchecked Sendable {
    private let lock = NSLock()
    var granted = true
    var shouldSucceed = true
    var simulatedDelay: Duration = .zero
    private(set) var emittedModes: [PulseMode] = []

    func isAccessibilityGranted() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return granted
    }

    func requestAccessibilityPrompt() -> Bool {
        isAccessibilityGranted()
    }

    func emitPulse(mode: PulseMode) async -> Bool {
        let delay = lock.withLock { simulatedDelay }

        if delay > .zero {
            try? await Task.sleep(for: delay)
        }

        return lock.withLock {
            emittedModes.append(mode)
            return shouldSucceed
        }
    }
}

private final class MockTeamsMonitor: TeamsMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _running = true

    var running: Bool {
        get { lock.withLock { _running } }
        set { lock.withLock { _running = newValue } }
    }

    func isTeamsRunning() -> Bool {
        running
    }
}

private final class MockBatteryMonitor: BatteryMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _state: BatteryState?

    init(_ initial: BatteryState? = nil) {
        self._state = initial
    }

    var state: BatteryState? {
        get { lock.withLock { _state } }
        set { lock.withLock { _state = newValue } }
    }

    func currentBatteryState() -> BatteryState? {
        state
    }
}

private final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Date

    init(_ initial: Date) {
        self._now = initial
    }

    var now: Date {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _now
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _now = newValue
        }
    }

    func advance(seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        _now = _now.addingTimeInterval(seconds)
    }
}

@Suite("BeaconCore Tests")
struct BeaconCoreTests {
    private func makeTempConfigStore() -> (store: ConfigStore, directory: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("active-beacon-tests-\(UUID().uuidString)", isDirectory: true)
        return (ConfigStore(fileURL: dir.appendingPathComponent("config.json")), dir)
    }

    @Test("DurationParser parses valid durations", arguments: [
        ("30s", 30),
        ("45m", 2700),
        ("1h", 3600),
        ("1h30m", 5400),
        ("2h15m10s", 8110)
    ])
    func durationParserValidDurations(input: String, expectedSeconds: Int) throws {
        #expect(try DurationParser.parseDurationSeconds(input) == expectedSeconds)
    }

    @Test("DurationParser rejects invalid durations", arguments: ["", "0m", "abc", "30", "10m20m"])
    func durationParserInvalidDurations(input: String) {
        #expect(throws: DurationParserError.self) {
            try DurationParser.parseDurationSeconds(input)
        }
    }

    @Test("DurationParser rejects arithmetic overflow and oversized durations", arguments: [
        "9999999999999999999999h",
        "800h",
        "9000000s"
    ])
    func durationParserRejectsOverflow(input: String) {
        #expect(throws: DurationParserError.durationTooLarge(input)) {
            try DurationParser.parseDurationSeconds(input)
        }
    }

    @Test("DurationParser parses 24h clock times and wraps past times to tomorrow")
    func clockTimeParserFutureTodayAndTomorrowWrap() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 14, minute: 0, second: 0)))

        let sameDay = try DurationParser.parseNextClockTime("18:00", relativeTo: now, calendar: calendar)
        #expect(calendar.component(.day, from: sameDay) == 16)
        #expect(calendar.component(.hour, from: sameDay) == 18)
        #expect(calendar.component(.minute, from: sameDay) == 0)

        let nextDay = try DurationParser.parseNextClockTime("09:30", relativeTo: now, calendar: calendar)
        #expect(calendar.component(.day, from: nextDay) == 17)
        #expect(calendar.component(.hour, from: nextDay) == 9)
        #expect(calendar.component(.minute, from: nextDay) == 30)

        #expect(throws: DurationParserError.invalidTimeFormat("25:00")) {
            try DurationParser.parseNextClockTime("25:00", relativeTo: now, calendar: calendar)
        }
    }

    @Test("Engine emits pulse only when idle meets randomized target")
    @MainActor
    func engineEmitsPulseOnlyWhenIdleMeetsTargetAndRespectsJitter() async {
        let idleMonitor = MockIdleMonitor()
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        let clock = MutableClock(Date(timeIntervalSince1970: 1_000_000))
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BeaconEngine(
            idleMonitor: idleMonitor,
            powerAssertion: powerAssertion,
            activityEmitter: emitter,
            configStore: store,
            observeScreenLockNotifications: false,
            now: { clock.now },
            targetSelector: { minSec, maxSec in
                #expect(minSec >= 10)
                #expect(maxSec <= 270)
                return Double((minSec + maxSec) / 2)
            }
        )

        engine.updateConfig(BeaconConfig(pulseMode: .key, minIdleSeconds: 60, maxIdleSeconds: 120))
        engine.activate()
        #expect(powerAssertion.isHeld)
        #expect(engine.nextTargetIdleSeconds == 90)

        idleMonitor.idleSeconds = 45
        await engine.tick()
        #expect(engine.pulseCount == 0)
        #expect(emitter.emittedModes.isEmpty)

        idleMonitor.idleSeconds = 95
        await engine.tick()
        #expect(engine.pulseCount == 1)
        #expect(emitter.emittedModes == [.key])
        #expect(powerAssertion.declareUserActivityCount == 1)

        engine.deactivate()
        #expect(!powerAssertion.isHeld)
    }

    @Test("Engine guards against reentrant pulse emission during async tick")
    @MainActor
    func engineGuardsReentrantTick() async {
        let idleMonitor = MockIdleMonitor()
        idleMonitor.idleSeconds = 120
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        emitter.simulatedDelay = .milliseconds(80)
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BeaconEngine(
            idleMonitor: idleMonitor,
            powerAssertion: powerAssertion,
            activityEmitter: emitter,
            configStore: store,
            observeScreenLockNotifications: false,
            targetSelector: { minSec, _ in Double(minSec) }
        )

        engine.activate()

        async let tick1: Void = engine.tick()
        try? await Task.sleep(for: .milliseconds(10))
        async let tick2: Void = engine.tick()
        _ = await (tick1, tick2)

        #expect(engine.pulseCount == 1)
        #expect(emitter.emittedModes.count == 1)
        engine.deactivate()
    }

    @Test("Engine expires and releases power assertion")
    @MainActor
    func engineExpiresAndReleasesPowerAssertion() async {
        let idleMonitor = MockIdleMonitor()
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        let clock = MutableClock(Date(timeIntervalSince1970: 2_000_000))
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BeaconEngine(
            idleMonitor: idleMonitor,
            powerAssertion: powerAssertion,
            activityEmitter: emitter,
            configStore: store,
            observeScreenLockNotifications: false,
            now: { clock.now }
        )

        engine.activate(forSeconds: 300)
        #expect(engine.isActive)
        #expect(powerAssertion.isHeld)
        #expect(engine.remainingSeconds() == 300)

        clock.advance(seconds: 299)
        await engine.tick()
        #expect(engine.isActive)
        #expect(engine.remainingSeconds() == 1)

        clock.advance(seconds: 2)
        await engine.tick()
        #expect(!engine.isActive)
        #expect(!powerAssertion.isHeld)
    }

    @Test("Engine pauses while screen is locked and resumes on unlock")
    @MainActor
    func enginePausesWhileScreenLockedAndResumesOnUnlock() async {
        let idleMonitor = MockIdleMonitor()
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        let clock = MutableClock(Date(timeIntervalSince1970: 3_000_000))
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BeaconEngine(
            idleMonitor: idleMonitor,
            powerAssertion: powerAssertion,
            activityEmitter: emitter,
            configStore: store,
            observeScreenLockNotifications: false,
            now: { clock.now },
            targetSelector: { minSec, _ in Double(minSec) }
        )

        engine.updateConfig(BeaconConfig(pulseMode: .mouse, minIdleSeconds: 60, maxIdleSeconds: 120, preventDisplaySleep: true, pauseWhenScreenLocked: true))
        engine.activate()
        #expect(powerAssertion.isHeld)

        engine.setScreenLocked(true)
        #expect(engine.isPausedForScreenLock)
        #expect(!powerAssertion.isHeld)

        idleMonitor.idleSeconds = 180
        await engine.tick()
        #expect(engine.pulseCount == 0)

        engine.setScreenLocked(false)
        #expect(!engine.isPausedForScreenLock)
        #expect(powerAssertion.isHeld)

        await engine.tick()
        #expect(engine.pulseCount == 1)
        #expect(emitter.emittedModes == [.mouse])
        engine.deactivate()
    }

    @Test("BeaconConfig clamps bounds and decodes legacy JSON without new keys")
    func configBoundsAndBackwardCompatibleDecoding() throws {
        let clamped = BeaconConfig(
            pulseMode: .mouse,
            minIdleSeconds: 2,
            maxIdleSeconds: 999,
            endOfDayTime: "99:99",
            lowBatteryThresholdPercent: 95
        )
        #expect(clamped.minIdleSeconds == 10)
        #expect(clamped.maxIdleSeconds == 270)
        #expect(clamped.endOfDayTime == "18:00")
        #expect(clamped.lowBatteryThresholdPercent == 50)

        let lowClamped = BeaconConfig(lowBatteryThresholdPercent: 1)
        #expect(lowClamped.lowBatteryThresholdPercent == 5)

        let legacyJSON = try #require("""
        {
          "pulseMode": "key",
          "minIdleSeconds": 45,
          "maxIdleSeconds": 120,
          "preventDisplaySleep": false,
          "pauseWhenScreenLocked": true
        }
        """.data(using: .utf8))

        let decoded = try JSONDecoder().decode(BeaconConfig.self, from: legacyJSON)
        #expect(decoded.pulseMode == .key)
        #expect(decoded.minIdleSeconds == 45)
        #expect(decoded.maxIdleSeconds == 120)
        #expect(!decoded.preventDisplaySleep)
        #expect(decoded.pauseWhenScreenLocked)
        #expect(decoded.endOfDayTime == "18:00")
        #expect(!decoded.onlyWhenTeamsRunning)
        #expect(!decoded.disableOnLowBattery)
        #expect(decoded.lowBatteryThresholdPercent == 20)
    }

    @Test("Engine tracks activePreset and totalDurationSeconds")
    @MainActor
    func engineTracksActivePresetAndTotalDuration() throws {
        let idleMonitor = MockIdleMonitor()
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        let baseDate = Date(timeIntervalSince1970: 4_000_000)
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BeaconEngine(
            idleMonitor: idleMonitor,
            powerAssertion: powerAssertion,
            activityEmitter: emitter,
            configStore: store,
            observeScreenLockNotifications: false,
            now: { baseDate }
        )

        engine.activate()
        #expect(engine.activePreset == .indefinite)
        #expect(engine.totalDurationSeconds == nil)

        engine.activate(forSeconds: 3600)
        #expect(engine.activePreset == .hours1)
        #expect(engine.totalDurationSeconds == 3600)

        let endOfDay = try DurationParser.parseNextClockTime(engine.config.endOfDayTime, relativeTo: baseDate)
        engine.activate(until: endOfDay)
        #expect(engine.activePreset == .endOfDay)
        #expect(engine.totalDurationSeconds == max(1, Int(ceil(endOfDay.timeIntervalSince(baseDate)))))

        engine.deactivate()
        #expect(engine.activePreset == nil)
        #expect(engine.totalDurationSeconds == nil)
    }

    @Test("ControlSocket handles IPC commands, rejects invalid durations, and handles malformed JSON")
    func controlSocketRoundTripAndValidation() async throws {
        let idleMonitor = MockIdleMonitor()
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = await MainActor.run {
            BeaconEngine(
                idleMonitor: idleMonitor,
                powerAssertion: powerAssertion,
                activityEmitter: emitter,
                configStore: store,
                observeScreenLockNotifications: false
            )
        }

        let socketDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ab-sock-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let socketPath = socketDir.appendingPathComponent("c.sock").path
        defer { try? FileManager.default.removeItem(at: socketDir) }

        let server = ControlSocketServer(socketPath: socketPath) { request in
            await MainActor.run {
                engine.handleControlRequest(request)
            }
        }
        try server.start()
        defer { server.stop() }

        let client = ControlSocketClient(socketPath: socketPath)

        let status1 = try client.send(ControlRequest(command: .status))
        #expect(status1.ok)
        #expect(status1.status?.isActive == false)

        let invalidDuration = try client.send(ControlRequest(command: .on, durationSeconds: 0))
        #expect(!invalidDuration.ok)
        #expect(invalidDuration.status?.isActive == false)

        let negativeDuration = try client.send(ControlRequest(command: .on, durationSeconds: -10))
        #expect(!negativeDuration.ok)
        #expect(negativeDuration.status?.isActive == false)

        let onResp = try client.send(ControlRequest(command: .on, durationSeconds: 1800, pulseMode: .key))
        #expect(onResp.ok)
        #expect(onResp.status?.isActive == true)
        #expect(onResp.status?.pulseMode == .key)
        #expect(onResp.status?.expiresAt != nil)

        let toggleOff = try client.send(ControlRequest(command: .toggle))
        #expect(toggleOff.ok)
        #expect(toggleOff.status?.isActive == false)

        let extendInvalid = try client.send(ControlRequest(command: .extend, durationSeconds: 0))
        #expect(!extendInvalid.ok)

        let extendOn = try client.send(ControlRequest(command: .on, durationSeconds: 1800))
        #expect(extendOn.ok)
        let extended = try client.send(ControlRequest(command: .extend, durationSeconds: 900))
        #expect(extended.ok)
        #expect(extended.status?.activePreset == .custom)
        #expect((extended.status?.remainingSeconds ?? 0) >= 2690)

        let offResp = try client.send(ControlRequest(command: .off))
        #expect(offResp.ok)
        #expect(offResp.status?.isActive == false)

        // Verify malformed JSON receives structured ok=false response instead of crashing server
        let malformedResponse = try sendRawLine("{not-valid-json}\n", to: socketPath)
        #expect(!malformedResponse.ok)

        await MainActor.run {
            engine.deactivate()
        }
    }

    @Test("Engine pauses and releases assertion when onlyWhenTeamsRunning is enabled and Teams is closed")
    @MainActor
    func enginePausesWhenTeamsNotRunning() async {
        let idleMonitor = MockIdleMonitor()
        idleMonitor.idleSeconds = 180
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        let teamsMonitor = MockTeamsMonitor()
        teamsMonitor.running = false
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BeaconEngine(
            idleMonitor: idleMonitor,
            powerAssertion: powerAssertion,
            activityEmitter: emitter,
            teamsMonitor: teamsMonitor,
            configStore: store,
            observeScreenLockNotifications: false,
            targetSelector: { minSec, _ in Double(minSec) }
        )

        engine.updateConfig(BeaconConfig(minIdleSeconds: 60, maxIdleSeconds: 120, preventDisplaySleep: true, onlyWhenTeamsRunning: true))
        engine.activate()

        #expect(engine.isActive)
        #expect(engine.isPausedForTeamsNotRunning)
        #expect(!powerAssertion.isHeld)

        await engine.tick()
        #expect(engine.pulseCount == 0)
        #expect(emitter.emittedModes.isEmpty)

        teamsMonitor.running = true
        await engine.tick()
        #expect(!engine.isPausedForTeamsNotRunning)
        #expect(powerAssertion.isHeld)
        #expect(engine.pulseCount == 1)

        engine.deactivate()
    }

    @Test("Engine auto-deactivates on low battery only when unplugged at or below threshold")
    @MainActor
    func engineDisablesOnLowBattery() async {
        let idleMonitor = MockIdleMonitor()
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        let batteryMonitor = MockBatteryMonitor(BatteryState(percent: 15, isOnBattery: false))
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BeaconEngine(
            idleMonitor: idleMonitor,
            powerAssertion: powerAssertion,
            activityEmitter: emitter,
            batteryMonitor: batteryMonitor,
            configStore: store,
            observeScreenLockNotifications: false
        )

        engine.updateConfig(BeaconConfig(disableOnLowBattery: true, lowBatteryThresholdPercent: 20))
        engine.activate()

        // Plugged in at 15% -> stays active
        await engine.tick()
        #expect(engine.isActive)

        // On battery at 25% -> stays active
        batteryMonitor.state = BatteryState(percent: 25, isOnBattery: true)
        await engine.tick()
        #expect(engine.isActive)

        // On battery at 18% -> auto-deactivates and releases assertion
        batteryMonitor.state = BatteryState(percent: 18, isOnBattery: true)
        await engine.tick()
        #expect(!engine.isActive)
        #expect(!powerAssertion.isHeld)
    }

    @Test("Engine reacts to power source changes when inactive and when active")
    @MainActor
    func engineReactsToPowerSourceChanged() {
        let idleMonitor = MockIdleMonitor()
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        let batteryMonitor = MockBatteryMonitor(BatteryState(percent: 100, isOnBattery: false))
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BeaconEngine(
            idleMonitor: idleMonitor,
            powerAssertion: powerAssertion,
            activityEmitter: emitter,
            batteryMonitor: batteryMonitor,
            configStore: store,
            observeScreenLockNotifications: false
        )

        var stateChangedCount = 0
        engine.onStateChanged = {
            stateChangedCount += 1
        }

        // Inactive: unplugging updates batteryState immediately and notifies
        batteryMonitor.state = BatteryState(percent: 98, isOnBattery: true)
        engine.handlePowerSourceChanged()
        #expect(engine.batteryState == BatteryState(percent: 98, isOnBattery: true))
        #expect(stateChangedCount == 1)

        // Active with low battery auto-disable: dropping below threshold while unplugged deactivates immediately
        batteryMonitor.state = BatteryState(percent: 50, isOnBattery: false)
        engine.updateConfig(BeaconConfig(disableOnLowBattery: true, lowBatteryThresholdPercent: 20))
        engine.activate()
        #expect(engine.isActive)

        batteryMonitor.state = BatteryState(percent: 15, isOnBattery: true)
        engine.handlePowerSourceChanged()
        #expect(!engine.isActive)
        #expect(!powerAssertion.isHeld)
    }

    @Test("Engine extends timed and indefinite sessions and tracks sessionElapsedSeconds")
    @MainActor
    func engineExtendAndSessionElapsed() throws {
        let idleMonitor = MockIdleMonitor()
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        let clock = MutableClock(Date(timeIntervalSince1970: 5_000_000))
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BeaconEngine(
            idleMonitor: idleMonitor,
            powerAssertion: powerAssertion,
            activityEmitter: emitter,
            configStore: store,
            observeScreenLockNotifications: false,
            now: { clock.now }
        )

        #expect(engine.sessionElapsedSeconds() == nil)

        engine.activate()
        clock.advance(seconds: 125)
        #expect(engine.sessionElapsedSeconds() == 125)

        // Extending indefinite converts to timed custom session
        try engine.extend(bySeconds: 900)
        #expect(engine.activePreset == .custom)
        #expect(engine.remainingSeconds() == 900)

        // Extending timed session adds on top of existing expiresAt
        clock.advance(seconds: 100)
        try engine.extend(bySeconds: 900)
        #expect(engine.remainingSeconds() == 1700)

        #expect(throws: DurationParserError.nonPositiveDuration) {
            try engine.extend(bySeconds: 0)
        }

        engine.deactivate()
        #expect(engine.sessionElapsedSeconds() == nil)
    }

    @Test("Engine refreshAccessibilityStatus notifies only on transition")
    @MainActor
    func engineRefreshAccessibilityStatusNotifiesOnlyOnTransition() {
        let idleMonitor = MockIdleMonitor()
        let powerAssertion = MockPowerAssertion()
        let emitter = MockActivityEmitter()
        emitter.granted = false
        let (store, tempDir) = makeTempConfigStore()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = BeaconEngine(
            idleMonitor: idleMonitor,
            powerAssertion: powerAssertion,
            activityEmitter: emitter,
            configStore: store,
            observeScreenLockNotifications: false
        )

        var stateChangedCount = 0
        engine.onStateChanged = {
            stateChangedCount += 1
        }

        #expect(!engine.accessibilityGranted)
        engine.refreshAccessibilityStatus()
        #expect(stateChangedCount == 0)

        emitter.granted = true
        engine.refreshAccessibilityStatus()
        #expect(engine.accessibilityGranted)
        #expect(stateChangedCount == 1)

        engine.refreshAccessibilityStatus()
        #expect(stateChangedCount == 1)
    }

    @Test("ControlSocket rejects symlinks on client and server")
    func controlSocketRejectsSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ab-symlink-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let target = dir.appendingPathComponent("real-file").path
        FileManager.default.createFile(atPath: target, contents: Data())
        let symlinkPath = dir.appendingPathComponent("c.sock").path
        try FileManager.default.createSymbolicLink(atPath: symlinkPath, withDestinationPath: target)

        let client = ControlSocketClient(socketPath: symlinkPath)
        #expect(throws: ControlSocketError.insecureSocketPath) {
            try client.send(ControlRequest(command: .status))
        }

        let server = ControlSocketServer(socketPath: symlinkPath) { _ in
            ControlResponse(ok: true)
        }
        #expect(throws: ControlSocketError.insecureSocketPath) {
            try server.start()
        }
    }

    private func sendRawLine(_ raw: String, to socketPath: String) throws -> ControlResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(fd >= 0)
        defer { Darwin.close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8CString)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            let rawPtr = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: CChar.self)
            for (idx, b) in bytes.enumerated() {
                rawPtr[idx] = b
            }
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)

        let connRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sPtr in
                Darwin.connect(fd, sPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(connRes == 0)

        let data = Data(raw.utf8)
        _ = data.withUnsafeBytes { buf in
            Darwin.write(fd, buf.baseAddress, buf.count)
        }

        var responseBuf = [UInt8](repeating: 0, count: 4096)
        let readCount = Darwin.read(fd, &responseBuf, responseBuf.count)
        #expect(readCount > 0)
        let lineData = Data(responseBuf[0..<readCount].prefix(while: { $0 != 0x0A }))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ControlResponse.self, from: lineData)
    }
}
