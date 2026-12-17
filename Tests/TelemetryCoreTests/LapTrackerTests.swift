import XCTest
@testable import TelemetryCore

final class LapTrackerTests: XCTestCase {
    private let decoder = PacketDecoder()

    private func telemetry(
        sequence: UInt8,
        timestampMs: UInt32,
        gameState: GameState = .inGamePlaying,
        currentTime: Float?,
        lastLapTime: Float? = nil,
        bestLapTime: Float? = nil,
        flags: UInt8 = 0x02,
        sector: Int = 1,
        currentLap: Int = 1,
        lapsCompleted: Int = 0,
        participantInvalidated: Bool = false,
        s1: Float = -1,
        s2: Float = -1,
        s3: Float = -1,
        speed: Float = 50,
        rpm: UInt16 = 5000,
        gear: UInt8 = 4
    ) -> TelemetryPacket {
        var builder = PacketBuilder.telemetry()
        builder.setTelemetryType(sequence: sequence)
        builder.setGameState(gameState, session: .practice)
        builder.setViewedParticipant(index: 0, count: 1)
        builder.setRaceStateFlags(flags)
        builder.setCurrentTime(currentTime)
        builder.setLastLapTime(lastLapTime)
        builder.setBestLapTime(bestLapTime)
        builder.setCurrentSectorTimes(s1: s1, s2: s2, s3: s3)
        builder.setSpeed(speed, rpm: rpm, gear: gear)
        builder.setParticipant(
            sector: sector,
            currentLap: currentLap,
            lapsCompleted: lapsCompleted,
            lapInvalidated: participantInvalidated
        )
        let decoded = decoder.decode(builder.build())
        guard case .telemetry(let packet) = decoded else {
            fatalError("synthetic builder produced non-telemetry packet")
        }
        return packet
    }

    func testUntimedOutLapThenValidLap() {
        var tracker = LapTracker()

        // On track, timing not started (currentTime nil / -1), raceState NOT_STARTED + invalidated.
        tracker.consume(
            telemetry: telemetry(sequence: 1, timestampMs: 1000, currentTime: nil, flags: 0x09, participantInvalidated: true),
            timestampMs: 1000
        )
        tracker.consume(
            telemetry: telemetry(sequence: 2, timestampMs: 4000, currentTime: nil, flags: 0x09, participantInvalidated: true),
            timestampMs: 4000
        )
        XCTAssertTrue(tracker.isOnTrack)
        XCTAssertTrue(tracker.laps.isEmpty)
        XCTAssertTrue(tracker.incompleteLaps.isEmpty)

        // First line crossing: timing starts at 0.03 s.
        tracker.consume(
            telemetry: telemetry(
                sequence: 3, timestampMs: 5000, currentTime: 0.03,
                flags: 0x02, sector: 1, currentLap: 1, s1: 0.03
            ),
            timestampMs: 5000
        )
        XCTAssertEqual(tracker.timingStartedTimestampMs, 5000)
        XCTAssertEqual(tracker.outLapDurationMs, 3000)

        // Sector 1 running; last frame of sector 1 is not frozen yet.
        tracker.consume(
            telemetry: telemetry(
                sequence: 4, timestampMs: 15000, currentTime: 10.03,
                sector: 1, currentLap: 1, s1: 10.05, s2: -1, s3: -1
            ),
            timestampMs: 15000
        )
        // First frame of sector 2: frozen S1 arrives, S2 starts (previous lap value stale).
        tracker.consume(
            telemetry: telemetry(
                sequence: 5, timestampMs: 30000, currentTime: 25.03,
                sector: 2, currentLap: 1, s1: 25.000, s2: 0.01, s3: -1
            ),
            timestampMs: 30000
        )
        // Last frame of sector 2 before freeze.
        tracker.consume(
            telemetry: telemetry(
                sequence: 6, timestampMs: 55000, currentTime: 50.04,
                sector: 2, currentLap: 1, s1: 25.000, s2: 25.02, s3: -1
            ),
            timestampMs: 55000
        )
        // First frame of sector 3: frozen S2 arrives.
        tracker.consume(
            telemetry: telemetry(
                sequence: 7, timestampMs: 65000, currentTime: 60.04,
                sector: 3, currentLap: 1, s1: 25.000, s2: 25.000, s3: 0.02
            ),
            timestampMs: 65000
        )
        // ABS toggles (0x12) during the lap; must not invalidate it.
        tracker.consume(
            telemetry: telemetry(
                sequence: 8, timestampMs: 90000, currentTime: 85.0,
                flags: 0x12, sector: 3, currentLap: 1, s1: 25.000, s2: 25.000, s3: 25.0
            ),
            timestampMs: 90000
        )
        tracker.consume(
            telemetry: telemetry(
                sequence: 9, timestampMs: 100000, currentTime: 95.03,
                flags: 0x02, sector: 3, currentLap: 1, s1: 25.000, s2: 25.000, s3: 30.00
            ),
            timestampMs: 100000
        )

        // Crossing frame: currentTime collapses, lastLapTime arrives in the same frame.
        tracker.consume(
            telemetry: telemetry(
                sequence: 10, timestampMs: 105000, currentTime: 0.03,
                lastLapTime: 100.0, bestLapTime: 100.0,
                sector: 1, currentLap: 2, lapsCompleted: 1,
                s1: 0.03, s2: 25.000, s3: 30.01
            ),
            timestampMs: 105000
        )

        XCTAssertEqual(tracker.laps.count, 1)
        let lap = tracker.laps[0]
        XCTAssertEqual(lap.lapNumber, 1)
        XCTAssertEqual(lap.time, 100.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(lap.sector1), 25.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(lap.sector2), 25.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(lap.sector3), 30.01, accuracy: 0.001)
        XCTAssertTrue(lap.isValid)
        XCTAssertNil(lap.invalidatedAtMs)
        XCTAssertEqual(lap.startTimestampMs, 5000)
        XCTAssertEqual(lap.endTimestampMs, 105000)
        XCTAssertEqual(lap.frameCount, 7)
        XCTAssertEqual(lap.maxSpeedMS, 50, accuracy: 0.001)
        XCTAssertEqual(lap.maxRpm, 5000)
        XCTAssertEqual(lap.gearsUsed, [4])
    }

    func testInvalidatedLapKeepsRecordButMarksInvalid() {
        var tracker = LapTracker()
        tracker.consume(
            telemetry: telemetry(sequence: 1, timestampMs: 1000, currentTime: 0.02, sector: 1, currentLap: 1),
            timestampMs: 1000
        )
        tracker.consume(
            telemetry: telemetry(sequence: 2, timestampMs: 5000, currentTime: 4.02, sector: 1, currentLap: 1),
            timestampMs: 5000
        )
        // Lap invalidated mid-lap: flags 0x0A = RACING + lapInvalidated.
        tracker.consume(
            telemetry: telemetry(
                sequence: 3, timestampMs: 10000, currentTime: 9.02,
                flags: 0x0A, sector: 1, currentLap: 1
            ),
            timestampMs: 10000
        )
        tracker.consume(
            telemetry: telemetry(
                sequence: 4, timestampMs: 20000, currentTime: 19.02,
                flags: 0x0A, sector: 2, currentLap: 1, s1: 19.0, s2: 0.02
            ),
            timestampMs: 20000
        )
        tracker.consume(
            telemetry: telemetry(
                sequence: 5, timestampMs: 40000, currentTime: 0.02,
                lastLapTime: 40.0, bestLapTime: -1, flags: 0x02,
                sector: 1, currentLap: 2, lapsCompleted: 1, participantInvalidated: true,
                s1: 0.02, s2: 19.0, s3: 21.0
            ),
            timestampMs: 40000
        )

        XCTAssertEqual(tracker.laps.count, 1)
        let lap = tracker.laps[0]
        XCTAssertFalse(lap.isValid)
        XCTAssertEqual(lap.invalidatedAtMs, 10000)
        XCTAssertEqual(lap.time, 40.0, accuracy: 0.0001)
    }

    func testParticipantInvalidatedBitAlsoInvalidatesLap() {
        var tracker = LapTracker()
        tracker.consume(
            telemetry: telemetry(sequence: 1, timestampMs: 1000, currentTime: 0.02),
            timestampMs: 1000
        )
        tracker.consume(
            telemetry: telemetry(
                sequence: 2, timestampMs: 5000, currentTime: 4.02,
                participantInvalidated: true
            ),
            timestampMs: 5000
        )
        tracker.consume(
            telemetry: telemetry(
                sequence: 3, timestampMs: 10000, currentTime: 0.02,
                lastLapTime: 10.0, sector: 1, currentLap: 2
            ),
            timestampMs: 10000
        )
        XCTAssertEqual(tracker.laps.count, 1)
        XCTAssertFalse(tracker.laps[0].isValid)
        XCTAssertEqual(tracker.laps[0].invalidatedAtMs, 5000)
    }

    func testLeavingTrackDiscardsIncompleteLap() {
        var tracker = LapTracker()
        tracker.consume(
            telemetry: telemetry(sequence: 1, timestampMs: 1000, currentTime: 0.02),
            timestampMs: 1000
        )
        tracker.consume(
            telemetry: telemetry(sequence: 2, timestampMs: 11000, currentTime: 10.02),
            timestampMs: 11000
        )
        // Back to front-end while a lap is running.
        tracker.consume(
            telemetry: telemetry(
                sequence: 3, timestampMs: 15000, gameState: .frontEnd,
                currentTime: nil, flags: 0x00, sector: 1, currentLap: 1
            ),
            timestampMs: 15000
        )

        XCTAssertFalse(tracker.isOnTrack)
        XCTAssertEqual(tracker.trackExitTimestampMs, 15000)
        XCTAssertTrue(tracker.laps.isEmpty)
        XCTAssertEqual(tracker.incompleteLaps.count, 1)
        let incomplete = tracker.incompleteLaps[0]
        XCTAssertEqual(incomplete.lapNumber, 1)
        XCTAssertEqual(incomplete.elapsedTime, 10.02, accuracy: 0.001)
        XCTAssertFalse(incomplete.wasInvalidated)
        XCTAssertEqual(incomplete.startTimestampMs, 1000)
        XCTAssertEqual(incomplete.endTimestampMs, 15000)
    }

    func testConsecutiveLapsAndSequenceDiagnostics() {
        var tracker = LapTracker()
        tracker.consume(
            telemetry: telemetry(sequence: 60, timestampMs: 1000, currentTime: 0.01, s1: 0.01),
            timestampMs: 1000
        )
        // Sequence jumps 60 -> 63: two packets lost.
        tracker.consume(
            telemetry: telemetry(sequence: 63, timestampMs: 3000, currentTime: 2.0, s1: 2.0),
            timestampMs: 3000
        )
        // Sequence wrap 63 -> 0 is continuous.
        tracker.consume(
            telemetry: telemetry(sequence: 0, timestampMs: 5000, currentTime: 4.0, s1: 4.0),
            timestampMs: 5000
        )
        tracker.consume(
            telemetry: telemetry(sequence: 1, timestampMs: 6000, currentTime: 5.0, s1: 5.0),
            timestampMs: 6000
        )
        // First crossing: 10.0 s lap.
        tracker.consume(
            telemetry: telemetry(
                sequence: 2, timestampMs: 11000, currentTime: 0.02,
                lastLapTime: 10.0, bestLapTime: 10.0,
                sector: 1, currentLap: 2, lapsCompleted: 1,
                s1: 0.02, s2: 4.0, s3: 5.0
            ),
            timestampMs: 11000
        )
        // Second lap: faster, 9.5 s.
        tracker.consume(
            telemetry: telemetry(sequence: 3, timestampMs: 15000, currentTime: 4.0, sector: 1, currentLap: 2, s1: 4.0),
            timestampMs: 15000
        )
        tracker.consume(
            telemetry: telemetry(
                sequence: 4, timestampMs: 20500, currentTime: 0.02,
                lastLapTime: 9.5, bestLapTime: 9.5,
                sector: 1, currentLap: 3, lapsCompleted: 2,
                s1: 0.02, s2: 4.0, s3: 5.5
            ),
            timestampMs: 20500
        )

        XCTAssertEqual(tracker.sequenceGaps, 1)
        XCTAssertEqual(tracker.estimatedLostPackets, 2)
        XCTAssertEqual(tracker.laps.count, 2)
        XCTAssertEqual(tracker.laps[0].lapNumber, 1)
        XCTAssertEqual(tracker.laps[0].time, 10.0, accuracy: 0.0001)
        XCTAssertEqual(tracker.laps[1].lapNumber, 2)
        XCTAssertEqual(tracker.laps[1].time, 9.5, accuracy: 0.0001)
        XCTAssertTrue(tracker.laps.allSatisfy { $0.isValid })
    }

    func testEmptyStringsDoNotEraseMetadata() {
        var tracker = LapTracker()
        let full = decoder.decode(PacketBuilder.strings().build())
        guard case .participantStrings(let fullPacket) = full else {
            return XCTFail("expected strings")
        }
        tracker.consume(strings: fullPacket)
        XCTAssertEqual(tracker.metadata.carName, "Test Car")
        XCTAssertEqual(tracker.metadata.trackLocation, "Test Track")

        var emptyBuilder = PacketBuilder(size: 1347)
        emptyBuilder.putU16(1108, at: 0)
        emptyBuilder.setTypeBits(1, sequence: 3)
        emptyBuilder.putString("Tester", at: 259, length: 64)
        guard case .participantStrings(let emptyPacket) = decoder.decode(emptyBuilder.build()) else {
            return XCTFail("expected strings")
        }
        tracker.consume(strings: emptyPacket)
        XCTAssertEqual(tracker.metadata.carName, "Test Car")
        XCTAssertEqual(tracker.metadata.carClassName, "Test Class")
        XCTAssertEqual(tracker.metadata.trackLocation, "Test Track")
        XCTAssertEqual(tracker.metadata.trackVariation, "Test Layout")
        XCTAssertEqual(tracker.metadata.driverNames, ["Tester"])
        XCTAssertEqual(tracker.stringsPacketCount, 2)
    }
}
