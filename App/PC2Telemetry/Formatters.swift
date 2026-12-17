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

    static func gear(_ gear: Int) -> String {
        switch gear {
        case -1: return "R"
        case 0: return "N"
        default: return "\(gear)"
        }
    }
}
