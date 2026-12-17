import Foundation

/// Session metadata assembled from `ParticipantStringsPacket`s and telemetry.
public struct SessionMetadata: Equatable, Sendable {
    public var buildVersion: UInt16?
    public var carName: String?
    public var carClassName: String?
    public var trackLocation: String?
    public var trackVariation: String?
    public var driverNames: [String] = []
    public var trackLengthMeters: Float?
    public var participantCount: Int?

    public init() {}
}

/// A completed, timed lap.
public struct Lap: Equatable, Sendable {
    /// Lap number reported by the game (`sCurrentLap`, starts at 1).
    public let lapNumber: Int
    /// Official lap time (`sLastLapTime` on the crossing frame).
    public let time: TimeInterval
    public let sector1: TimeInterval?
    public let sector2: TimeInterval?
    public let sector3: TimeInterval?
    public let isValid: Bool
    /// Capture timestamp at which invalidation was first observed, if any.
    public let invalidatedAtMs: UInt32?
    public let startTimestampMs: UInt32
    public let endTimestampMs: UInt32
    public let frameCount: Int
    public let maxSpeedMS: Float
    public let minSpeedMS: Float
    public let maxRpm: UInt16
    public let gearsUsed: [Int]

    /// Sum of the three sector times, if all are available.
    public var sectorsSum: TimeInterval? {
        guard let s1 = sector1, let s2 = sector2, let s3 = sector3 else { return nil }
        return s1 + s2 + s3
    }
}

/// A timed lap that did not finish because the session ended, the car returned
/// to the menu, or the capture stopped before the line.
public struct IncompleteLap: Equatable, Sendable {
    public let lapNumber: Int
    public let elapsedTime: TimeInterval
    public let wasInvalidated: Bool
    public let startTimestampMs: UInt32
    public let endTimestampMs: UInt32
}

/// Tracks practice sessions and laps from decoded telemetry.
///
/// The state machine implements the behavior verified against the real
/// Practice capture (see `docs/captures/2026-12-17-practice-sakitto.md`):
///
/// * On track = `gameState == .inGamePlaying` with a valid viewed participant.
/// * Before the first start-line crossing `currentTime == nil` (the game sends
///   `-1.0`): an untimed out-lap, never turned into a lap record.
/// * Lap boundary = `currentTime` collapses from a lap-sized value (> 3 s) to
///   near zero (< 2 s and at least 1 s lower than the previous frame).
/// * Official lap time = `lastLapTime`, which the game updates on the crossing
///   frame itself.
/// * Sector timers freeze one frame late: S1 is sampled on the first frame of
///   sector 2, S2 on the first frame of sector 3, S3 on the crossing frame.
///   The new lap initially carries the previous lap's stale S2/S3 values, so
///   only the active sector's field is sampled.
/// * Inválidation: `raceStateFlags & 0x08` or `participants[i].lapsCompleted & 0x80`.
public struct LapTracker: Sendable {
    public private(set) var metadata = SessionMetadata()
    public private(set) var laps: [Lap] = []
    public private(set) var incompleteLaps: [IncompleteLap] = []
    public private(set) var outLapDurationMs: Int?
    public private(set) var trackEnterTimestampMs: UInt32?
    public private(set) var trackExitTimestampMs: UInt32?
    public private(set) var timingStartedTimestampMs: UInt32?

    // Packet diagnostics.
    public private(set) var telemetryPacketCount = 0
    public private(set) var stringsPacketCount = 0
    public private(set) var sequenceRepeats = 0
    public private(set) var sequenceGaps = 0
    public private(set) var estimatedLostPackets = 0
    public private(set) var lastTelemetryTimestampMs: UInt32?

    // Session state.
    public private(set) var isOnTrack = false
    private var previous: TelemetryPacket?

    // Running lap accumulator.
    private var lapActive = false
    private var lapStartTimestampMs: UInt32 = 0
    private var lapNumber = 0
    private var lapFrameCount = 0
    private var lapInvalidSeen = false
    private var lapInvalidatedAtMs: UInt32?
    private var lapSector1: TimeInterval?
    private var lapSector2: TimeInterval?
    private var lapProvisionalSector1: TimeInterval?
    private var lapProvisionalSector2: TimeInterval?
    private var lapProvisionalSector3: TimeInterval?
    private var lapMaxSpeed: Float = 0
    private var lapMinSpeed: Float = .greatestFiniteMagnitude
    private var lapMaxRpm: UInt16 = 0
    private var lapGears: Set<Int> = []

    private var lastSequence: UInt8?

    public init() {}

    // MARK: Strings

    /// Merges a strings packet into the session metadata. Empty car/track
    /// fields (sent around menu transitions) do not erase known values.
    public mutating func consume(strings packet: ParticipantStringsPacket) {
        stringsPacketCount += 1
        metadata.buildVersion = packet.buildVersion
        if !packet.carName.isEmpty { metadata.carName = packet.carName }
        if !packet.carClassName.isEmpty { metadata.carClassName = packet.carClassName }
        if !packet.trackLocation.isEmpty { metadata.trackLocation = packet.trackLocation }
        if !packet.trackVariation.isEmpty { metadata.trackVariation = packet.trackVariation }
        if !packet.driverNames.isEmpty { metadata.driverNames = packet.driverNames }
    }

    // MARK: Telemetry

    public mutating func consume(telemetry packet: TelemetryPacket, timestampMs: UInt32) {
        telemetryPacketCount += 1
        lastTelemetryTimestampMs = timestampMs

        // 6-bit sequence shared with strings packets; telemetry increments it.
        if let last = lastSequence {
            let delta = Int(packet.sequence & 0x3F) - Int(last & 0x3F)
            let wrapped = (delta + 64) % 64
            if wrapped == 0 {
                sequenceRepeats += 1
            } else if wrapped != 1 {
                sequenceGaps += 1
                estimatedLostPackets += wrapped - 1
            }
        }
        lastSequence = packet.sequence

        if packet.buildVersion != 0 {
            metadata.buildVersion = packet.buildVersion
        }
        if packet.trackLength > 0 {
            metadata.trackLengthMeters = packet.trackLength
        }
        if packet.numParticipants > 0 {
            metadata.participantCount = Int(packet.numParticipants)
        }

        let playing = packet.gameState == .inGamePlaying
            && packet.viewedParticipantIndex >= 0
            && packet.numParticipants > 0

        if playing && !isOnTrack {
            isOnTrack = true
            trackEnterTimestampMs = timestampMs
            previous = nil
        } else if !playing && isOnTrack {
            isOnTrack = false
            trackExitTimestampMs = timestampMs
            abandonRunningLap(timestampMs: timestampMs)
            previous = nil
            return
        }

        guard playing else {
            previous = nil
            return
        }

        // Out-lap / timing not started yet: currentTime is nil (game sends -1).
        guard let currentTime = packet.currentTime, currentTime > 0 else {
            if lapActive {
                abandonRunningLap(timestampMs: timestampMs)
            }
            if let enter = trackEnterTimestampMs {
                outLapDurationMs = Int(timestampMs) - Int(enter)
            }
            previous = packet
            return
        }

        if timingStartedTimestampMs == nil {
            timingStartedTimestampMs = timestampMs
        }

        // Lap boundary: current time collapses from a lap-sized value to ~0.
        if lapActive,
           let prev = previous,
           let prevTime = prev.currentTime,
           prevTime > 3.0,
           currentTime < 2.0,
           currentTime < prevTime - 1.0 {
            finishRunningLap(crossing: packet, timestampMs: timestampMs)
            beginLap(with: packet, timestampMs: timestampMs)
        }

        if !lapActive {
            beginLap(with: packet, timestampMs: timestampMs)
        }

        accumulate(packet, timestampMs: timestampMs)
        previous = packet
    }

    // MARK: Lap accumulation

    private mutating func beginLap(with packet: TelemetryPacket, timestampMs: UInt32) {
        lapActive = true
        lapStartTimestampMs = timestampMs
        lapNumber = packet.viewedParticipant?.currentLap ?? (lapNumber + 1)
        lapFrameCount = 0
        lapInvalidSeen = false
        lapInvalidatedAtMs = nil
        lapSector1 = nil
        lapSector2 = nil
        lapProvisionalSector1 = nil
        lapProvisionalSector2 = nil
        lapProvisionalSector3 = nil
        lapMaxSpeed = 0
        lapMinSpeed = .greatestFiniteMagnitude
        lapMaxRpm = 0
        lapGears = []
    }

    private mutating func accumulate(_ packet: TelemetryPacket, timestampMs: UInt32) {
        lapFrameCount += 1
        lapMaxSpeed = max(lapMaxSpeed, packet.speed)
        lapMinSpeed = min(lapMinSpeed, packet.speed)
        lapMaxRpm = max(lapMaxRpm, packet.rpm)
        if packet.gear >= 0 {
            lapGears.insert(packet.gear)
        }

        let participant = packet.viewedParticipant
        let invalidated = packet.isLapInvalidated || (participant?.isLapInvalidated ?? false)
        if invalidated {
            if !lapInvalidSeen {
                lapInvalidatedAtMs = timestampMs
            }
            lapInvalidSeen = true
        }

        let sector = participant?.currentSector ?? 0
        switch sector {
        case 1:
            if let s1 = packet.currentSector1Time {
                lapProvisionalSector1 = s1
            }
        case 2:
            // First frame of sector 2 carries the frozen official S1.
            if lapSector1 == nil {
                lapSector1 = packet.currentSector1Time ?? lapProvisionalSector1
            }
            if let s2 = packet.currentSector2Time {
                lapProvisionalSector2 = s2
            }
        case 3:
            // First frame of sector 3 carries the frozen official S2.
            if lapSector2 == nil {
                lapSector2 = packet.currentSector2Time ?? lapProvisionalSector2
            }
            if let s3 = packet.currentSector3Time {
                lapProvisionalSector3 = s3
            }
        default:
            break
        }
    }

    private mutating func finishRunningLap(crossing packet: TelemetryPacket, timestampMs: UInt32) {
        guard let prev = previous else { return }

        let officialTime = packet.lastLapTime ?? prev.currentTime ?? 0
        let s1 = lapSector1 ?? lapProvisionalSector1
        let s2 = lapSector2 ?? lapProvisionalSector2
        var s3Candidates: [TimeInterval] = []
        if let provisional = lapProvisionalSector3 { s3Candidates.append(provisional) }
        if let crossingS3 = packet.currentSector3Time { s3Candidates.append(crossingS3) }
        let s3 = s3Candidates.max()

        laps.append(
            Lap(
                lapNumber: lapNumber,
                time: officialTime,
                sector1: s1,
                sector2: s2,
                sector3: s3,
                isValid: !lapInvalidSeen,
                invalidatedAtMs: lapInvalidatedAtMs,
                startTimestampMs: lapStartTimestampMs,
                endTimestampMs: timestampMs,
                frameCount: lapFrameCount,
                maxSpeedMS: lapMaxSpeed,
                minSpeedMS: lapMinSpeed == .greatestFiniteMagnitude ? 0 : lapMinSpeed,
                maxRpm: lapMaxRpm,
                gearsUsed: lapGears.sorted()
            )
        )
        lapActive = false
    }

    private mutating func abandonRunningLap(timestampMs: UInt32) {
        guard lapActive else { return }
        let elapsed = previous?.currentTime ?? 0
        incompleteLaps.append(
            IncompleteLap(
                lapNumber: lapNumber,
                elapsedTime: elapsed,
                wasInvalidated: lapInvalidSeen,
                startTimestampMs: lapStartTimestampMs,
                endTimestampMs: timestampMs
            )
        )
        lapActive = false
    }
}
