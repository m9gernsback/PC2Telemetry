import XCTest
@testable import TelemetryCore

/// Replays the real Practice capture recorded on 2026-12-17.
///
/// The 27 MB capture is intentionally kept out of git. The test reads
/// `captures/practice.pc2rec` at the repository root, or the path in the
/// `PC2_CAPTURE` environment variable, and is skipped when the file is absent.
final class CaptureReplayTests: XCTestCase {
    private static func captureURL() -> URL {
        if let override = ProcessInfo.processInfo.environment["PC2_CAPTURE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // TelemetryCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repository root
        return repositoryRoot.appendingPathComponent("captures/practice.pc2rec")
    }

    func testPracticeCaptureReplay() throws {
        let url = Self.captureURL()
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("capture file not found at \(url.path); set PC2_CAPTURE to run this test")
        }

        let capture = try CaptureFile(contentsOf: url)
        let result = replay(capture)
        let decoder = PacketDecoder()

        // Packet inventory
        XCTAssertEqual(result.recordCount, 20_013)
        XCTAssertEqual(result.telemetryCount, 19_976)
        XCTAssertEqual(result.stringsCount, 37)
        XCTAssertEqual(result.additionalStringsCount, 0)
        XCTAssertEqual(result.unsupportedTotal, 0)
        XCTAssertTrue(result.unsupportedPacketCounts.isEmpty)
        XCTAssertEqual(result.durationMs, 338_425)

        // Session metadata (merged from 1347-byte strings packets; 2 empty ones ignored)
        let meta = result.tracker.metadata
        XCTAssertEqual(meta.buildVersion, 1108)
        XCTAssertEqual(meta.carName, "Porsche 911 Carrera S (992)")
        XCTAssertEqual(meta.carClassName, "Road B")
        XCTAssertEqual(meta.trackLocation, "Sakitto")
        XCTAssertEqual(meta.trackVariation, "Grand Prix")
        XCTAssertEqual(meta.driverNames, ["cailum"])
        XCTAssertEqual(meta.participantCount, 1)
        XCTAssertEqual(try XCTUnwrap(meta.trackLengthMeters), 5384.438, accuracy: 0.01)

        // Stream integrity
        XCTAssertEqual(result.tracker.sequenceRepeats, 0)
        XCTAssertEqual(result.tracker.sequenceGaps, 0)
        XCTAssertEqual(result.tracker.estimatedLostPackets, 0)
        XCTAssertFalse(result.tracker.isOnTrack, "capture ends in the front-end menu")
        XCTAssertEqual(result.tracker.trackEnterTimestampMs, 9_657)
        XCTAssertEqual(result.tracker.trackExitTimestampMs, 331_700)
        XCTAssertEqual(result.tracker.timingStartedTimestampMs, 175_742)
        XCTAssertEqual(result.tracker.outLapDurationMs, 166_081)

        // Lap 1: valid, 2:16.020, sectors 44.228 / 55.982 / 35.811
        XCTAssertEqual(result.tracker.laps.count, 1)
        let lap = try XCTUnwrap(result.tracker.laps.first)
        XCTAssertEqual(lap.lapNumber, 1)
        XCTAssertEqual(lap.time, 136.01998901367188, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(lap.sector1), 44.227569580078125, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(lap.sector2), 55.981689453125, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(lap.sector3), 35.81072998046875, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(lap.sectorsSum), 136.020, accuracy: 0.001)
        XCTAssertTrue(lap.isValid)
        XCTAssertNil(lap.invalidatedAtMs)
        XCTAssertEqual(lap.startTimestampMs, 175_742)
        XCTAssertEqual(lap.endTimestampMs, 311_757)
        XCTAssertEqual(lap.frameCount, 8_154)
        XCTAssertEqual(lap.maxSpeedMS * 3.6, 255.15, accuracy: 0.1)
        XCTAssertEqual(lap.minSpeedMS * 3.6, 55.85, accuracy: 0.1)
        XCTAssertEqual(lap.maxRpm, 7_996)
        XCTAssertEqual(lap.gearsUsed, [0, 1, 2, 3, 4, 5])

        // Lap 2: invalidated mid-lap and abandoned when returning to the menu
        XCTAssertEqual(result.tracker.incompleteLaps.count, 1)
        let incomplete = try XCTUnwrap(result.tracker.incompleteLaps.first)
        XCTAssertEqual(incomplete.lapNumber, 2)
        XCTAssertEqual(incomplete.elapsedTime, 17.843017578125, accuracy: 0.001)
        XCTAssertTrue(incomplete.wasInvalidated)
        XCTAssertEqual(incomplete.startTimestampMs, 311_757)
        XCTAssertEqual(incomplete.endTimestampMs, 331_700)

        // Frame-level checks over the whole capture
        var emptyStringsPackets = 0
        var antiLockFrames = 0
        var lap1InvalidatedFrames = 0
        var lap2InvalidatedFrames = 0
        var frontEndTelemetryFrames = 0
        for record in capture.records {
            switch decoder.decode(record.payload) {
            case .participantStrings(let strings):
                if strings.carName.isEmpty && strings.trackLocation.isEmpty {
                    emptyStringsPackets += 1
                }
            case .telemetry(let packet):
                if packet.isAntiLockActive {
                    antiLockFrames += 1
                }
                if record.timestampMs >= lap.startTimestampMs && record.timestampMs < lap.endTimestampMs {
                    if packet.isLapInvalidated {
                        lap1InvalidatedFrames += 1
                    }
                    XCTAssertEqual(packet.raceState, .racing)
                }
                if record.timestampMs >= lap.endTimestampMs && record.timestampMs < 331_700 {
                    if packet.isLapInvalidated {
                        lap2InvalidatedFrames += 1
                    }
                }
                if record.timestampMs >= 332_050 {
                    frontEndTelemetryFrames += 1
                    XCTAssertEqual(packet.gameState, .frontEnd)
                    XCTAssertEqual(packet.sessionState, .invalid)
                    XCTAssertNil(packet.currentTime)
                    XCTAssertNil(packet.lastLapTime)
                    XCTAssertLessThan(packet.viewedParticipantIndex, 0)
                }
            case .additionalParticipantStrings, .unsupported:
                XCTFail("unexpected packet at \(record.timestampMs) ms")
            }
        }
        XCTAssertEqual(emptyStringsPackets, 2)
        XCTAssertGreaterThan(antiLockFrames, 0, "ABS bit toggles during the lap")
        XCTAssertEqual(lap1InvalidatedFrames, 0, "ABS bit must not be mistaken for lap invalidation")
        XCTAssertGreaterThan(lap2InvalidatedFrames, 0)
        XCTAssertGreaterThan(frontEndTelemetryFrames, 0)

        // Report formatter produces the same headline numbers as pc2_analyze.py.
        let report = result.formattedReport()
        XCTAssertTrue(report.contains("lap 1: 2:16.020"))
        XCTAssertTrue(report.contains("S1 44.228 | S2 55.982 | S3 35.811 | sum 136.020"))
        XCTAssertTrue(report.contains("[VALID]"))
        XCTAssertTrue(report.contains("incomplete lap 2: discarded at 17.843 s (invalidated=true)"))
        XCTAssertTrue(report.contains("best valid lap: 2:16.020"))
    }
}
