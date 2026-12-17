import XCTest
@testable import TelemetryCore

final class DecoderTests: XCTestCase {
    private let decoder = PacketDecoder()

    func testTelemetryOffsetsAndFlags() throws {
        var builder = PacketBuilder.telemetry()
        builder.setTelemetryType(sequence: 25)
        builder.setGameState(.inGamePlaying, session: .practice)
        builder.setViewedParticipant(index: 0, count: 1)
        builder.setRaceStateFlags(0x12) // RACING (2) + ABS active (0x10)
        builder.putU8(255, at: 6) // unfiltered throttle
        builder.putU8(128, at: 7) // unfiltered brake
        builder.putI8(-127, at: 8) // unfiltered steering
        builder.putU8(64, at: 9) // unfiltered clutch
        builder.putU8(3, at: 11) // laps in event
        builder.putF32(136.02, at: 12) // best lap
        builder.putF32(136.02, at: 16) // last lap
        builder.putF32(44.25, at: 20) // current time
        builder.putF32(44.228, at: 48)
        builder.putF32(-1.0, at: 52)
        builder.putF32(-1.0, at: 56)
        builder.putF32(44.228, at: 60)
        builder.putU16(0xBEEF, at: 96) // joypad
        builder.putU8(0x25, at: 98) // flag colour 5, reason 2
        builder.putU8(0x43, at: 99) // pit mode 3, schedule 4
        builder.putU8(10, at: 110) // car flags
        builder.putU8(200, at: 112) // brake
        builder.putU8(255, at: 113) // throttle
        builder.putU8(0, at: 114) // clutch
        builder.putI8(-64, at: 115) // steering
        builder.putF32(0.44, at: 116) // fuel
        builder.putF32(66.7275, at: 120) // speed m/s
        builder.putU16(6336, at: 124) // rpm
        builder.putU16(8000, at: 126) // max rpm
        builder.putU8(0x84, at: 128) // gear 4 of 8
        builder.putU8(0, at: 129)
        builder.putI8(-1, at: 130)
        builder.putU8(2, at: 131) // crash state
        builder.putF32(12.5, at: 132) // odometer
        builder.putF32(0.1, at: 136) // orientation x
        builder.putF32(0.2, at: 140)
        builder.putF32(0.3, at: 144)
        builder.putF32(1.5, at: 184) // local acceleration x
        builder.putF32(-2.5, at: 188)
        builder.putF32(0.25, at: 192)
        builder.putU8(7, at: 220) // tyre flags FL
        builder.putU8(8, at: 221)
        builder.putU8(9, at: 222)
        builder.putU8(10, at: 223)
        builder.putU8(1, at: 276) // tyre temp FL
        builder.putU8(2, at: 277)
        builder.putU8(3, at: 278)
        builder.putU8(4, at: 279)
        builder.putI16(-15, at: 328) // brake temp FL
        builder.putF32(1234.5, at: 448) // engine speed
        builder.putF32(300.25, at: 452) // engine torque
        builder.putI8(21, at: 458) // ambient temp
        builder.putI8(31, at: 459) // track temp
        builder.putU8(100, at: 460) // rain
        builder.putF32(5384.438, at: 1360)
        builder.putU8(0x11, at: 1364)
        builder.putU8(0x22, at: 1365)
        builder.putU8(0x33, at: 1366)
        builder.setParticipant(
            sector: 1,
            currentLap: 2,
            lapsCompleted: 1,
            lapInvalidated: true,
            lapDistance: 950,
            lastSectorTime: 35.811
        )
        builder.putU8(0x80 | 1, at: 464 + 8) // race position 1, active
        builder.putI16(-123, at: 464)
        builder.putI16(45, at: 466)
        builder.putI16(678, at: 468)
        let data = builder.build()
        XCTAssertEqual(data.count, 1367)

        let decoded = decoder.decode(data)
        guard case .telemetry(let packet) = decoded else {
            return XCTFail("expected telemetry, got \(decoded)")
        }

        XCTAssertEqual(packet.buildVersion, 1108)
        XCTAssertEqual(packet.packetTypeBits, 0)
        XCTAssertEqual(packet.sequence, 25)
        XCTAssertEqual(packet.gameState, .inGamePlaying)
        XCTAssertEqual(packet.sessionState, .practice)
        XCTAssertEqual(packet.viewedParticipantIndex, 0)
        XCTAssertEqual(packet.numParticipants, 1)
        XCTAssertEqual(packet.unfilteredThrottle, 1.0, accuracy: 0.0001)
        XCTAssertEqual(packet.unfilteredBrake, 128.0 / 255.0, accuracy: 0.0001)
        XCTAssertEqual(packet.unfilteredSteering, -1.0, accuracy: 0.0001)
        XCTAssertEqual(packet.unfilteredClutch, 64.0 / 255.0, accuracy: 0.0001)

        XCTAssertEqual(packet.raceState, .racing)
        XCTAssertTrue(packet.isAntiLockActive)
        XCTAssertFalse(packet.isLapInvalidated)
        XCTAssertFalse(packet.isBoostActive)
        XCTAssertEqual(packet.lapsInEvent, 3)

        XCTAssertEqual(try XCTUnwrap(packet.bestLapTime), 136.02, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(packet.lastLapTime), 136.02, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(packet.currentTime), 44.25, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(packet.currentSector1Time), 44.228, accuracy: 0.0001)
        XCTAssertNil(packet.currentSector2Time)
        XCTAssertNil(packet.currentSector3Time)
        XCTAssertEqual(try XCTUnwrap(packet.fastestSector1Time), 44.228, accuracy: 0.0001)

        XCTAssertEqual(packet.joyPad, 0xBEEF)
        XCTAssertEqual(packet.flagColour, 5)
        XCTAssertEqual(packet.flagReason, 2)
        XCTAssertEqual(packet.pitMode, 3)
        XCTAssertEqual(packet.pitSchedule, 4)
        XCTAssertEqual(packet.carFlags, 10)
        XCTAssertEqual(packet.brake, 200.0 / 255.0, accuracy: 0.0001)
        XCTAssertEqual(packet.throttle, 1.0, accuracy: 0.0001)
        XCTAssertEqual(packet.steering, -64.0 / 127.0, accuracy: 0.0001)
        XCTAssertEqual(packet.fuelLevel, 0.44, accuracy: 0.0001)
        XCTAssertEqual(packet.speed, 66.7275, accuracy: 0.001)
        XCTAssertEqual(packet.speedKPH, 66.7275 * 3.6, accuracy: 0.01)
        XCTAssertEqual(packet.rpm, 6336)
        XCTAssertEqual(packet.maxRpm, 8000)
        XCTAssertEqual(packet.gear, 4)
        XCTAssertEqual(packet.numGears, 8)
        XCTAssertEqual(packet.crashState, 2)
        XCTAssertEqual(packet.odometerKm, 12.5, accuracy: 0.001)
        XCTAssertEqual(packet.orientation.x, 0.1, accuracy: 0.0001)
        XCTAssertEqual(packet.orientation.z, 0.3, accuracy: 0.0001)
        XCTAssertEqual(packet.localAcceleration.y, -2.5, accuracy: 0.0001)
        XCTAssertEqual(packet.tyreFlags, [7, 8, 9, 10])
        XCTAssertEqual(packet.tyreTemp, [1, 2, 3, 4])
        XCTAssertEqual(packet.brakeTempCelsius[0], -15)
        XCTAssertEqual(packet.engineSpeed, 1234.5, accuracy: 0.001)
        XCTAssertEqual(packet.engineTorque, 300.25, accuracy: 0.001)
        XCTAssertEqual(packet.ambientTemperature, 21)
        XCTAssertEqual(packet.trackTemperature, 31)
        XCTAssertEqual(packet.rainDensity, 100)
        XCTAssertEqual(packet.trackLength, 5384.438, accuracy: 0.001)
        XCTAssertEqual(packet.wings, [0x11, 0x22])
        XCTAssertEqual(packet.dPad, 0x33)

        XCTAssertEqual(packet.participants.count, 56)
        let participant = try XCTUnwrap(packet.viewedParticipant)
        XCTAssertEqual(participant.worldPosition, SIMD3<Int16>(-123, 45, 678))
        XCTAssertEqual(participant.currentLapDistance, 950)
        XCTAssertEqual(participant.racePosition, 1)
        XCTAssertTrue(participant.isActive)
        XCTAssertEqual(participant.lapsCompleted, 1)
        XCTAssertTrue(participant.isLapInvalidated)
        XCTAssertEqual(participant.currentLap, 2)
        XCTAssertEqual(participant.currentSector, 1)
        XCTAssertTrue(participant.isSameClass)
        XCTAssertEqual(try XCTUnwrap(participant.lastSectorTime), 35.811, accuracy: 0.001)
    }

    func testParticipantFlagsAndReverseGear() throws {
        var builder = PacketBuilder.telemetry()
        builder.putU8(0x80 | 3, at: 464 + 8) // race position 3, active
        builder.putU8(0xFF, at: 128) // reverse gear, 15 gear count
        builder.setRaceStateFlags(0x22) // RACING + boost active (0x20)
        let decoded = decoder.decode(builder.build())
        guard case .telemetry(let packet) = decoded else {
            return XCTFail("expected telemetry")
        }
        let participant = try XCTUnwrap(packet.viewedParticipant)
        XCTAssertEqual(participant.racePosition, 3)
        XCTAssertTrue(participant.isActive)
        XCTAssertEqual(participant.lapsCompleted, 0)
        XCTAssertFalse(participant.isLapInvalidated)
        XCTAssertEqual(packet.gear, -1)
        XCTAssertEqual(packet.numGears, 15)
        XCTAssertTrue(packet.isBoostActive)
        XCTAssertFalse(packet.isLapInvalidated)
    }

    func testStringsPacket() throws {
        let data = PacketBuilder.strings().build()
        let decoded = decoder.decode(data)
        guard case .participantStrings(let packet) = decoded else {
            return XCTFail("expected strings, got \(decoded)")
        }
        XCTAssertEqual(packet.buildVersion, 1108)
        XCTAssertEqual(packet.packetTypeBits, 1)
        XCTAssertEqual(packet.sequence, 0)
        XCTAssertEqual(packet.carName, "Test Car")
        XCTAssertEqual(packet.carClassName, "Test Class")
        XCTAssertEqual(packet.trackLocation, "Test Track")
        XCTAssertEqual(packet.trackVariation, "Test Layout")
        XCTAssertEqual(packet.driverNames, ["Tester"])
        XCTAssertEqual(packet.fastestLapTimes.count, 16)
        XCTAssertFalse(packet.isEmpty)
    }

    func testEmptyStringsPacket() throws {
        var builder = PacketBuilder(size: 1347)
        builder.putU16(1108, at: 0)
        builder.setTypeBits(1, sequence: 7)
        builder.putString("Solo", at: 259, length: 64)
        let decoded = decoder.decode(builder.build())
        guard case .participantStrings(let packet) = decoded else {
            return XCTFail("expected strings")
        }
        XCTAssertEqual(packet.sequence, 7)
        XCTAssertTrue(packet.carName.isEmpty)
        XCTAssertEqual(packet.driverNames, ["Solo"])
        XCTAssertFalse(packet.isEmpty)
    }

    func testUnsupportedAndMismatchedPackets() {
        XCTAssertEqual(decoder.decode(Data([0, 1])), .unsupported(size: 2))
        // PC2 native telemetry size is not part of the PC1-compatible protocol.
        XCTAssertEqual(decoder.decode(Data(repeating: 0, count: 559)), .unsupported(size: 559))
        // Length matches telemetry but type bits say strings.
        var builder = PacketBuilder.telemetry()
        builder.setTypeBits(1, sequence: 3)
        XCTAssertEqual(decoder.decode(builder.build()), .unsupported(size: 1367))
    }

    func testDecoderHandlesDataSliceWithNonZeroStartIndex() throws {
        let packetData = PacketBuilder.strings().build()
        var wrapped = Data([0xAA, 0xBB, 0xCC])
        wrapped.append(packetData)
        let slice = wrapped[3...]
        XCTAssertNotEqual(slice.startIndex, 0)
        let decoded = decoder.decode(slice)
        guard case .participantStrings(let packet) = decoded else {
            return XCTFail("expected strings from slice")
        }
        XCTAssertEqual(packet.carName, "Test Car")
    }

    func testShortFixtureReplay() throws {
        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/short_window.pc2rec")
        let capture = try CaptureFile(contentsOf: fixtureURL)
        let result = replay(capture)

        XCTAssertEqual(result.recordCount, 81)
        XCTAssertEqual(result.telemetryCount, 80)
        XCTAssertEqual(result.stringsCount, 1)
        XCTAssertEqual(result.additionalStringsCount, 0)
        XCTAssertEqual(result.unsupportedTotal, 0)
        XCTAssertEqual(result.durationMs, 199228 - 197923)

        let meta = result.tracker.metadata
        XCTAssertEqual(meta.buildVersion, 1108)
        XCTAssertEqual(meta.carName, "Porsche 911 Carrera S (992)")
        XCTAssertEqual(meta.carClassName, "Road B")
        XCTAssertEqual(meta.trackLocation, "Sakitto")
        XCTAssertEqual(meta.trackVariation, "Grand Prix")
        XCTAssertEqual(meta.driverNames, ["cailum"])
        XCTAssertEqual(meta.participantCount, 1)
        XCTAssertEqual(try XCTUnwrap(meta.trackLengthMeters), 5384.438, accuracy: 0.01)

        // Track telemetry is monotonically increasing and continuous.
        XCTAssertTrue(result.tracker.isOnTrack)
        XCTAssertEqual(result.tracker.laps.count, 0, "window only contains part of lap 1")
        XCTAssertEqual(result.tracker.sequenceGaps, 0)
        XCTAssertEqual(result.tracker.estimatedLostPackets, 0)

        // First telemetry record in the fixture (ts 197923).
        let firstTelemetry = try XCTUnwrap(
            capture.records.compactMap { record -> TelemetryPacket? in
                if case .telemetry(let packet) = decoder.decode(record.payload) { return packet }
                return nil
            }.first
        )
        XCTAssertEqual(firstTelemetry.gameState, .inGamePlaying)
        XCTAssertEqual(firstTelemetry.sessionState, .practice)
        XCTAssertEqual(firstTelemetry.sequence, 20)
        XCTAssertEqual(try XCTUnwrap(firstTelemetry.currentTime), 22.188, accuracy: 0.001)
        XCTAssertEqual(firstTelemetry.speed, 38.7456, accuracy: 0.001)
        XCTAssertEqual(firstTelemetry.rpm, 5046)
        XCTAssertEqual(firstTelemetry.gear, 4)
        XCTAssertEqual(firstTelemetry.numGears, 8)
        XCTAssertEqual(firstTelemetry.throttle, 1.0, accuracy: 0.001)
        XCTAssertEqual(firstTelemetry.brake, 0.0, accuracy: 0.0001)
        XCTAssertEqual(firstTelemetry.raceState, .racing)
        XCTAssertFalse(firstTelemetry.isLapInvalidated)
        let participant = try XCTUnwrap(firstTelemetry.viewedParticipant)
        XCTAssertEqual(participant.currentSector, 1)
        XCTAssertEqual(participant.currentLap, 1)
        XCTAssertEqual(participant.currentLapDistance, 904)
        XCTAssertNil(participant.lastSectorTime)
    }
}
