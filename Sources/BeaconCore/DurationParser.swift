import Foundation

public enum DurationParserError: Error, LocalizedError, Equatable {
    case invalidDuration(String)
    case nonPositiveDuration
    case durationTooLarge(String)
    case invalidTimeFormat(String)

    public var errorDescription: String? {
        switch self {
        case .invalidDuration(let input):
            return "Duración inválida '\(input)'. Usa unidades como 30s, 45m, 1h o 1h30m."
        case .nonPositiveDuration:
            return "La duración debe ser mayor que 0."
        case .durationTooLarge(let input):
            return "La duración '\(input)' excede el máximo permitido (30 días)."
        case .invalidTimeFormat(let input):
            return "Hora inválida '\(input)'. Usa el formato 24h HH:MM (ej. 18:00)."
        }
    }
}

public enum DurationParser {
    public static let maxDurationSeconds = 30 * 24 * 3600

    /// Parses a duration string such as "30s", "45m", "1h", "1h30m", "2h15m10s" into seconds.
    public static func parseDurationSeconds(_ raw: String) throws -> Int {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            throw DurationParserError.invalidDuration(raw)
        }

        var index = trimmed.startIndex
        var totalSeconds = 0
        var seenUnits: Set<Character> = []

        while index < trimmed.endIndex {
            let numStart = index
            while index < trimmed.endIndex, trimmed[index].isNumber {
                index = trimmed.index(after: index)
            }
            guard index > numStart, index < trimmed.endIndex else {
                throw DurationParserError.invalidDuration(raw)
            }
            guard let value = Int(trimmed[numStart..<index]) else {
                throw DurationParserError.durationTooLarge(raw)
            }

            let unit = trimmed[index]
            index = trimmed.index(after: index)

            guard !seenUnits.contains(unit) else {
                throw DurationParserError.invalidDuration(raw)
            }
            seenUnits.insert(unit)

            let multiplier: Int
            switch unit {
            case "h":
                multiplier = 3600
            case "m":
                multiplier = 60
            case "s":
                multiplier = 1
            default:
                throw DurationParserError.invalidDuration(raw)
            }

            let (addedSeconds, mulOverflow) = value.multipliedReportingOverflow(by: multiplier)
            guard !mulOverflow else {
                throw DurationParserError.durationTooLarge(raw)
            }
            let (newTotal, addOverflow) = totalSeconds.addingReportingOverflow(addedSeconds)
            guard !addOverflow, newTotal <= maxDurationSeconds else {
                throw DurationParserError.durationTooLarge(raw)
            }
            totalSeconds = newTotal
        }

        guard totalSeconds > 0 else {
            throw DurationParserError.nonPositiveDuration
        }
        return totalSeconds
    }

    /// Parses "HH:MM" (24h) and returns the next upcoming Date matching that local wall-clock time.
    public static func parseNextClockTime(
        _ raw: String,
        relativeTo now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> Date {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[0].count >= 1, parts[0].count <= 2,
              parts[1].count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            throw DurationParserError.invalidTimeFormat(raw)
        }

        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = hour
        components.minute = minute
        components.second = 0

        guard let todayTarget = calendar.date(from: components) else {
            throw DurationParserError.invalidTimeFormat(raw)
        }

        if todayTarget > now {
            return todayTarget
        }

        guard let tomorrowTarget = calendar.date(byAdding: .day, value: 1, to: todayTarget) else {
            throw DurationParserError.invalidTimeFormat(raw)
        }
        return tomorrowTarget
    }

    public static func formatRemaining(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    public static func formatCompactRemaining(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)h\(minutes)m" : "\(hours)h"
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        return "\(clamped)s"
    }
}
