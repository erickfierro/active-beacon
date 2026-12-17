import Foundation

public enum PulseMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case mouse
    case key

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mouse:
            return "Ratón (±1px)"
        case .key:
            return "Tecla F18"
        }
    }
}

public enum DurationPreset: String, Codable, Sendable, Equatable {
    case indefinite
    case minutes30
    case hours1
    case hours2
    case hours4
    case endOfDay
    case custom
}

public struct BeaconConfig: Codable, Sendable, Equatable {
    public var pulseMode: PulseMode
    public var minIdleSeconds: Int
    public var maxIdleSeconds: Int
    public var preventDisplaySleep: Bool
    public var pauseWhenScreenLocked: Bool
    public var endOfDayTime: String
    public var onlyWhenTeamsRunning: Bool
    public var disableOnLowBattery: Bool
    public var lowBatteryThresholdPercent: Int

    private enum CodingKeys: String, CodingKey {
        case pulseMode
        case minIdleSeconds
        case maxIdleSeconds
        case preventDisplaySleep
        case pauseWhenScreenLocked
        case endOfDayTime
        case onlyWhenTeamsRunning
        case disableOnLowBattery
        case lowBatteryThresholdPercent
    }

    public init(
        pulseMode: PulseMode = .mouse,
        minIdleSeconds: Int = 60,
        maxIdleSeconds: Int = 150,
        preventDisplaySleep: Bool = true,
        pauseWhenScreenLocked: Bool = true,
        endOfDayTime: String = "18:00",
        onlyWhenTeamsRunning: Bool = false,
        disableOnLowBattery: Bool = false,
        lowBatteryThresholdPercent: Int = 20
    ) {
        self.pulseMode = pulseMode
        self.minIdleSeconds = minIdleSeconds
        self.maxIdleSeconds = maxIdleSeconds
        self.preventDisplaySleep = preventDisplaySleep
        self.pauseWhenScreenLocked = pauseWhenScreenLocked
        self.endOfDayTime = endOfDayTime
        self.onlyWhenTeamsRunning = onlyWhenTeamsRunning
        self.disableOnLowBattery = disableOnLowBattery
        self.lowBatteryThresholdPercent = lowBatteryThresholdPercent
        self.clampBounds()
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.pulseMode = try container.decodeIfPresent(PulseMode.self, forKey: .pulseMode) ?? .mouse
        self.minIdleSeconds = try container.decodeIfPresent(Int.self, forKey: .minIdleSeconds) ?? 60
        self.maxIdleSeconds = try container.decodeIfPresent(Int.self, forKey: .maxIdleSeconds) ?? 150
        self.preventDisplaySleep = try container.decodeIfPresent(Bool.self, forKey: .preventDisplaySleep) ?? true
        self.pauseWhenScreenLocked = try container.decodeIfPresent(Bool.self, forKey: .pauseWhenScreenLocked) ?? true
        self.endOfDayTime = try container.decodeIfPresent(String.self, forKey: .endOfDayTime) ?? "18:00"
        self.onlyWhenTeamsRunning = try container.decodeIfPresent(Bool.self, forKey: .onlyWhenTeamsRunning) ?? false
        self.disableOnLowBattery = try container.decodeIfPresent(Bool.self, forKey: .disableOnLowBattery) ?? false
        self.lowBatteryThresholdPercent = try container.decodeIfPresent(Int.self, forKey: .lowBatteryThresholdPercent) ?? 20
        self.clampBounds()
    }

    public mutating func clampBounds() {
        minIdleSeconds = max(10, min(minIdleSeconds, 270))
        maxIdleSeconds = max(minIdleSeconds, min(maxIdleSeconds, 270))
        lowBatteryThresholdPercent = max(5, min(lowBatteryThresholdPercent, 50))
        if let parsed = try? DurationParser.parseNextClockTime(endOfDayTime) {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: parsed)
            if let hour = comps.hour, let minute = comps.minute {
                endOfDayTime = String(format: "%02d:%02d", hour, minute)
            } else {
                endOfDayTime = "18:00"
            }
        } else {
            endOfDayTime = "18:00"
        }
    }

    public func clamped() -> BeaconConfig {
        var copy = self
        copy.clampBounds()
        return copy
    }
}

public struct BeaconStatus: Codable, Sendable, Equatable {
    public var isActive: Bool
    public var isPausedForScreenLock: Bool
    public var isPausedForTeamsNotRunning: Bool
    public var isTeamsRunning: Bool
    public var onlyWhenTeamsRunning: Bool
    public var disableOnLowBattery: Bool
    public var lowBatteryThresholdPercent: Int
    public var batteryPercent: Int?
    public var isOnBatteryPower: Bool
    public var pulseMode: PulseMode
    public var preventDisplaySleep: Bool
    public var pauseWhenScreenLocked: Bool
    public var minIdleSeconds: Int
    public var maxIdleSeconds: Int
    public var startedAt: Date?
    public var expiresAt: Date?
    public var remainingSeconds: Int?
    public var sessionElapsedSeconds: Int?
    public var totalDurationSeconds: Int?
    public var activePreset: DurationPreset?
    public var idleSeconds: Double
    public var nextTargetIdleSeconds: Double?
    public var pulseCount: Int
    public var lastPulseAt: Date?
    public var accessibilityGranted: Bool

    public init(
        isActive: Bool,
        isPausedForScreenLock: Bool,
        isPausedForTeamsNotRunning: Bool = false,
        isTeamsRunning: Bool = false,
        onlyWhenTeamsRunning: Bool = false,
        disableOnLowBattery: Bool = false,
        lowBatteryThresholdPercent: Int = 20,
        batteryPercent: Int? = nil,
        isOnBatteryPower: Bool = false,
        pulseMode: PulseMode,
        preventDisplaySleep: Bool,
        pauseWhenScreenLocked: Bool,
        minIdleSeconds: Int,
        maxIdleSeconds: Int,
        startedAt: Date?,
        expiresAt: Date?,
        remainingSeconds: Int?,
        sessionElapsedSeconds: Int? = nil,
        totalDurationSeconds: Int? = nil,
        activePreset: DurationPreset? = nil,
        idleSeconds: Double,
        nextTargetIdleSeconds: Double?,
        pulseCount: Int,
        lastPulseAt: Date?,
        accessibilityGranted: Bool
    ) {
        self.isActive = isActive
        self.isPausedForScreenLock = isPausedForScreenLock
        self.isPausedForTeamsNotRunning = isPausedForTeamsNotRunning
        self.isTeamsRunning = isTeamsRunning
        self.onlyWhenTeamsRunning = onlyWhenTeamsRunning
        self.disableOnLowBattery = disableOnLowBattery
        self.lowBatteryThresholdPercent = lowBatteryThresholdPercent
        self.batteryPercent = batteryPercent
        self.isOnBatteryPower = isOnBatteryPower
        self.pulseMode = pulseMode
        self.preventDisplaySleep = preventDisplaySleep
        self.pauseWhenScreenLocked = pauseWhenScreenLocked
        self.minIdleSeconds = minIdleSeconds
        self.maxIdleSeconds = maxIdleSeconds
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.remainingSeconds = remainingSeconds
        self.sessionElapsedSeconds = sessionElapsedSeconds
        self.totalDurationSeconds = totalDurationSeconds
        self.activePreset = activePreset
        self.idleSeconds = idleSeconds
        self.nextTargetIdleSeconds = nextTargetIdleSeconds
        self.pulseCount = pulseCount
        self.lastPulseAt = lastPulseAt
        self.accessibilityGranted = accessibilityGranted
    }
}

public enum ControlCommand: String, Codable, Sendable {
    case status
    case on
    case off
    case toggle
    case extend
    case config
    case quit
}

public struct ControlRequest: Codable, Sendable, Equatable {
    public var command: ControlCommand
    public var durationSeconds: Int?
    public var untilISO8601: String?
    public var pulseMode: PulseMode?
    public var preventDisplaySleep: Bool?
    public var pauseWhenScreenLocked: Bool?
    public var minIdleSeconds: Int?
    public var maxIdleSeconds: Int?
    public var onlyWhenTeamsRunning: Bool?
    public var disableOnLowBattery: Bool?
    public var lowBatteryThresholdPercent: Int?

    public init(
        command: ControlCommand,
        durationSeconds: Int? = nil,
        untilISO8601: String? = nil,
        pulseMode: PulseMode? = nil,
        preventDisplaySleep: Bool? = nil,
        pauseWhenScreenLocked: Bool? = nil,
        minIdleSeconds: Int? = nil,
        maxIdleSeconds: Int? = nil,
        onlyWhenTeamsRunning: Bool? = nil,
        disableOnLowBattery: Bool? = nil,
        lowBatteryThresholdPercent: Int? = nil
    ) {
        self.command = command
        self.durationSeconds = durationSeconds
        self.untilISO8601 = untilISO8601
        self.pulseMode = pulseMode
        self.preventDisplaySleep = preventDisplaySleep
        self.pauseWhenScreenLocked = pauseWhenScreenLocked
        self.minIdleSeconds = minIdleSeconds
        self.maxIdleSeconds = maxIdleSeconds
        self.onlyWhenTeamsRunning = onlyWhenTeamsRunning
        self.disableOnLowBattery = disableOnLowBattery
        self.lowBatteryThresholdPercent = lowBatteryThresholdPercent
    }
}

public struct ControlResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var message: String?
    public var status: BeaconStatus?

    public init(ok: Bool, message: String? = nil, status: BeaconStatus? = nil) {
        self.ok = ok
        self.message = message
        self.status = status
    }
}

public final class ConfigStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.fileURL = appSupport
                .appendingPathComponent("ActiveBeacon", isDirectory: true)
                .appendingPathComponent("config.json", isDirectory: false)
        }
    }

    public func load() -> BeaconConfig {
        guard let data = try? Data(contentsOf: fileURL) else {
            return BeaconConfig()
        }
        let decoder = JSONDecoder()
        guard let decoded = try? decoder.decode(BeaconConfig.self, from: data) else {
            return BeaconConfig()
        }
        return decoded.clamped()
    }

    public func save(_ config: BeaconConfig) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config.clamped())
        try data.write(to: fileURL, options: .atomic)
    }
}
