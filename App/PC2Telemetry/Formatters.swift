import Foundation

enum LapFormatter {
    /// m:ss.mmm, or a placeholder when the game reported no time.
    static func time(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds > 0 else { return "--:--.---" }
        let totalMs = Int((seconds * 1000).rounded())
        return String(format: "%d:%02d.%03d", totalMs / 60_000, (totalMs % 60_000) / 1000, totalMs % 1000)
    }

    static func sector(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds > 0 else { return "--.---" }
        return String(format: "%.3f", seconds)
    }

    /// Signed gap versus a reference lap, e.g. `+0.342` or `-1.205`.
    static func delta(_ seconds: TimeInterval) -> String {
        let sign = seconds >= 0 ? "+" : "-"
        return String(format: "%@%.3f", sign, abs(seconds))
    }

    static func gear(_ gear: Int) -> String {
        switch gear {
        case -1: return "R"
        case 0: return "N"
        default: return "\(gear)"
        }
    }

    static func percent(_ value: Float) -> String {
        String(format: "%.0f", min(max(value, 0), 1) * 100)
    }

    static func fuel(litres: Double, capacity: UInt8) -> String {
        if capacity > 0 {
            return String(format: "%.1f / %d L", litres, capacity)
        }
        return String(format: "%.1f L", litres)
    }
}
