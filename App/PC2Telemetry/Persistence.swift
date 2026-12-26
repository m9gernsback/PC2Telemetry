import Foundation
import SwiftData
import TelemetryCore

/// One downsampled point of a lap's telemetry curve.
struct TracePoint: Identifiable, Equatable, Sendable {
    let id: Int
    /// Metres from the start line.
    let distance: Double
    let speedKPH: Double
    let rpm: Double
    let throttle: Double
    let brake: Double
    let steering: Double
    let gear: Int
}

/// Downsampled (~10 Hz) curve of one lap, stored as JSON next to the lap.
struct LapTrace: Codable, Equatable, Sendable {
    var distance: [Double] = []
    var speed: [Double] = []
    var rpm: [Double] = []
    var throttle: [Double] = []
    var brake: [Double] = []
    var steering: [Double] = []
    var gear: [Int] = []

    var count: Int { distance.count }

    var points: [TracePoint] {
        (0..<count).map { index in
            TracePoint(
                id: index,
                distance: distance[index],
                speedKPH: speed[index],
                rpm: rpm[index],
                throttle: throttle[index],
                brake: brake[index],
                steering: steering[index],
                gear: gear[index]
            )
        }
    }
}

@Model
final class SessionRecord {
    var startedAt: Date = Date()
    var endedAt: Date?
    var trackLocation: String = ""
    var trackVariation: String = ""
    var trackLengthMeters: Double = 0
    var carName: String = ""
    var carClassName: String = ""
    var driverName: String = ""
    var buildVersion: Int = 0
    var sourceAddress: String = ""
    @Relationship(deleteRule: .cascade, inverse: \LapRecord.session)
    var laps: [LapRecord] = []

    init(startedAt: Date = Date(), sourceAddress: String = "") {
        self.startedAt = startedAt
        self.sourceAddress = sourceAddress
    }

    var trackTitle: String {
        let parts = [trackLocation, trackVariation].filter { !$0.isEmpty }
        return parts.isEmpty ? "未知赛道" : parts.joined(separator: " · ")
    }

    var carTitle: String {
        let parts = [carName, carClassName].filter { !$0.isEmpty }
        return parts.isEmpty ? "未知车型" : parts.joined(separator: " · ")
    }

    /// Track layout identity, used to filter and overlay laps.
    var trackKey: String {
        "\(trackLocation)|\(trackVariation)"
    }

    /// Car identity used by history filters.
    var carKey: String {
        carName
    }

    /// Track + car identity, used to group personal bests.
    var comboKey: String {
        "\(trackLocation)|\(trackVariation)|\(carName)"
    }

    var validLaps: [LapRecord] {
        laps.filter(\.isValid)
    }

    var bestLap: LapRecord? {
        validLaps.min { $0.timeSeconds < $1.timeSeconds }
    }
}

@Model
final class LapRecord {
    var lapNumber: Int = 0
    var timeSeconds: Double = 0
    var sector1: Double?
    var sector2: Double?
    var sector3: Double?
    var isValid: Bool = true
    var maxSpeedMS: Double = 0
    var minSpeedMS: Double = 0
    var maxRpm: Int = 0
    var frameCount: Int = 0
    var completedAt: Date = Date()
    var session: SessionRecord?
    @Attribute(.externalStorage) var traceData: Data?

    init(lap: Lap, trace: LapTrace?, completedAt: Date = Date()) {
        lapNumber = lap.lapNumber
        timeSeconds = lap.time
        sector1 = lap.sector1
        sector2 = lap.sector2
        sector3 = lap.sector3
        isValid = lap.isValid
        maxSpeedMS = Double(lap.maxSpeedMS)
        minSpeedMS = Double(lap.minSpeedMS)
        maxRpm = Int(lap.maxRpm)
        frameCount = lap.frameCount
        self.completedAt = completedAt
        traceData = trace.flatMap { try? JSONEncoder().encode($0) }
    }

    var trace: LapTrace? {
        guard let traceData else { return nil }
        return try? JSONDecoder().decode(LapTrace.self, from: traceData)
    }

    var sectorText: String {
        "S1 \(LapFormatter.sector(sector1)) | S2 \(LapFormatter.sector(sector2)) | S3 \(LapFormatter.sector(sector3))"
    }

    /// Label used when picking a lap to overlay, including session context.
    var compareTitle: String {
        var parts = ["第 \(lapNumber) 圈", LapFormatter.time(timeSeconds)]
        if let session {
            parts.append(session.startedAt.formatted(date: .abbreviated, time: .omitted))
            if !session.carName.isEmpty {
                parts.append(session.carName)
            }
        }
        if !isValid {
            parts.append("无效")
        }
        return parts.joined(separator: " · ")
    }
}
