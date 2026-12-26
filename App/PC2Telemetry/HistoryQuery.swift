import Foundation
import SwiftData

enum HistoryBrowseMode: String, CaseIterable, Identifiable {
    case sessions
    case laps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sessions: return "场次"
        case .laps: return "圈速"
        }
    }
}

enum HistoryLapSort: String, CaseIterable, Identifiable {
    case fastest
    case newest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fastest: return "最快"
        case .newest: return "最新"
        }
    }
}

struct HistoryFilter: Equatable {
    var trackKey: String?
    var carKey: String?
    var validOnly = false

    var isActive: Bool {
        trackKey != nil || carKey != nil || validOnly
    }
}

struct HistoryTrackOption: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let title: String
}

struct HistoryCarOption: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let title: String
}

struct HistoryLapItem: Identifiable {
    var id: PersistentIdentifier { lap.persistentModelID }
    let lap: LapRecord
    let session: SessionRecord
}

enum HistoryQuery {
    static func tracks(in sessions: [SessionRecord]) -> [HistoryTrackOption] {
        var titles: [String: String] = [:]
        for session in sessions where titles[session.trackKey] == nil {
            titles[session.trackKey] = session.trackTitle
        }
        return titles
            .map { HistoryTrackOption(key: $0.key, title: $0.value) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func cars(in sessions: [SessionRecord], trackKey: String?) -> [HistoryCarOption] {
        var titles: [String: String] = [:]
        for session in sessions {
            if let trackKey, session.trackKey != trackKey { continue }
            if titles[session.carKey] == nil {
                titles[session.carKey] = session.carTitle
            }
        }
        return titles
            .map { HistoryCarOption(key: $0.key, title: $0.value) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func sessions(_ sessions: [SessionRecord], matching filter: HistoryFilter) -> [SessionRecord] {
        sessions.filter { session in
            if let trackKey = filter.trackKey, session.trackKey != trackKey { return false }
            if let carKey = filter.carKey, session.carKey != carKey { return false }
            if filter.validOnly && session.validLaps.isEmpty { return false }
            return true
        }
    }

    static func laps(
        in sessions: [SessionRecord],
        matching filter: HistoryFilter,
        sort: HistoryLapSort
    ) -> [HistoryLapItem] {
        var items: [HistoryLapItem] = []
        let sessionFilter = HistoryFilter(trackKey: filter.trackKey, carKey: filter.carKey)
        for session in Self.sessions(sessions, matching: sessionFilter) {
            for lap in session.laps {
                if filter.validOnly && !lap.isValid { continue }
                items.append(HistoryLapItem(lap: lap, session: session))
            }
        }

        switch sort {
        case .fastest:
            items.sort { lhs, rhs in
                if lhs.lap.isValid != rhs.lap.isValid {
                    return lhs.lap.isValid && !rhs.lap.isValid
                }
                if lhs.lap.timeSeconds != rhs.lap.timeSeconds {
                    return lhs.lap.timeSeconds < rhs.lap.timeSeconds
                }
                return lhs.lap.completedAt > rhs.lap.completedAt
            }
        case .newest:
            items.sort { lhs, rhs in
                if lhs.lap.completedAt != rhs.lap.completedAt {
                    return lhs.lap.completedAt > rhs.lap.completedAt
                }
                return lhs.lap.lapNumber > rhs.lap.lapNumber
            }
        }
        return items
    }

    static func personalBest(in items: [HistoryLapItem]) -> HistoryLapItem? {
        items
            .filter(\.lap.isValid)
            .min { $0.lap.timeSeconds < $1.lap.timeSeconds }
    }

    /// Laps that share a track layout, so distance-based traces can be overlaid.
    static func comparableLaps(
        to lap: LapRecord,
        in sessions: [SessionRecord],
        carKey: String? = nil
    ) -> [LapRecord] {
        guard let trackKey = lap.session?.trackKey else {
            return lap.session?.laps ?? [lap]
        }

        var result: [LapRecord] = []
        for session in sessions {
            guard session.trackKey == trackKey else { continue }
            if let carKey, session.carKey != carKey { continue }
            result.append(contentsOf: session.laps)
        }
        return result.sorted { lhs, rhs in
            if lhs.timeSeconds != rhs.timeSeconds {
                return lhs.timeSeconds < rhs.timeSeconds
            }
            return lhs.completedAt > rhs.completedAt
        }
    }
}
