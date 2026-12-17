import Foundation
@testable import TelemetryCore

/// Builds synthetic PC1-format packets for decoder and tracker tests.
struct PacketBuilder {
    private var bytes: [UInt8]

    init(size: Int) {
        bytes = Array(repeating: 0, count: size)
    }

    static func telemetry() -> PacketBuilder {
        var builder = PacketBuilder(size: 1367)
        builder.putU16(1108, at: 0)
        builder.setTelemetryType(sequence: 0)
        builder.setGameState(.inGamePlaying, session: .practice)
        builder.setViewedParticipant(index: 0, count: 1)
        builder.setRaceStateFlags(0x02) // RACING
        builder.putF32(-1.0, at: 12) // bestLapTime
        builder.putF32(-1.0, at: 16) // lastLapTime
        builder.putF32(-1.0, at: 20) // currentTime
        builder.putF32(-1.0, at: 48)
        builder.putF32(-1.0, at: 52)
        builder.putF32(-1.0, at: 56)
        builder.putF32(-1.0, at: 60)
        builder.putF32(-1.0, at: 64)
        builder.putF32(-1.0, at: 68)
        builder.putF32(-1.0, at: 72)
        builder.putF32(-1.0, at: 76)
        builder.putF32(-1.0, at: 80)
        builder.putF32(-1.0, at: 84)
        builder.putF32(-1.0, at: 88)
        builder.putF32(-1.0, at: 92)
        builder.putF32(5384.438, at: 1360)
        // Participant 0: lastSectorTime sentinel -123.0.
        builder.putF32(-123.0, at: 464 + 12)
        return builder
    }

    static func strings() -> PacketBuilder {
        var builder = PacketBuilder(size: 1347)
        builder.putU16(1108, at: 0)
        builder.setTypeBits(1, sequence: 0)
        builder.putString("Test Car", at: 3, length: 64)
        builder.putString("Test Class", at: 67, length: 64)
        builder.putString("Test Track", at: 131, length: 64)
        builder.putString("Test Layout", at: 195, length: 64)
        builder.putString("Tester", at: 259, length: 64)
        return builder
    }

    @discardableResult
    mutating func putU8(_ value: UInt8, at offset: Int) -> PacketBuilder {
        bytes[offset] = value
        return self
    }

    @discardableResult
    mutating func putI8(_ value: Int8, at offset: Int) -> PacketBuilder {
        bytes[offset] = UInt8(bitPattern: value)
        return self
    }

    @discardableResult
    mutating func putU16(_ value: UInt16, at offset: Int) -> PacketBuilder {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
        return self
    }

    @discardableResult
    mutating func putI16(_ value: Int16, at offset: Int) -> PacketBuilder {
        putU16(UInt16(bitPattern: value), at: offset)
        return self
    }

    @discardableResult
    mutating func putU32(_ value: UInt32, at offset: Int) -> PacketBuilder {
        for index in 0..<4 {
            bytes[offset + index] = UInt8((value >> (8 * UInt32(index))) & 0xFF)
        }
        return self
    }

    @discardableResult
    mutating func putF32(_ value: Float, at offset: Int) -> PacketBuilder {
        putU32(value.bitPattern, at: offset)
    }

    @discardableResult
    mutating func putString(_ value: String, at offset: Int, length: Int) -> PacketBuilder {
        let utf8 = Array(value.utf8.prefix(length))
        for (index, byte) in utf8.enumerated() {
            bytes[offset + index] = byte
        }
        return self
    }

    @discardableResult
    mutating func setTypeBits(_ typeBits: UInt8, sequence: UInt8) -> PacketBuilder {
        bytes[2] = (typeBits & 0x03) | ((sequence & 0x3F) << 2)
        return self
    }

    @discardableResult
    mutating func setTelemetryType(sequence: UInt8) -> PacketBuilder {
        setTypeBits(0, sequence: sequence)
    }

    @discardableResult
    mutating func setGameState(_ state: GameState, session: SessionState) -> PacketBuilder {
        bytes[3] = state.rawValue | (session.rawValue << 4)
        return self
    }

    @discardableResult
    mutating func setViewedParticipant(index: Int8, count: Int8) -> PacketBuilder {
        putI8(index, at: 4)
        putI8(count, at: 5)
        return self
    }

    @discardableResult
    mutating func setRaceStateFlags(_ flags: UInt8) -> PacketBuilder {
        putU8(flags, at: 10)
        return self
    }

    @discardableResult
    mutating func setCurrentTime(_ value: Float?) -> PacketBuilder {
        putF32(value ?? -1.0, at: 20)
        return self
    }

    @discardableResult
    mutating func setLastLapTime(_ value: Float?) -> PacketBuilder {
        putF32(value ?? -1.0, at: 16)
        return self
    }

    @discardableResult
    mutating func setBestLapTime(_ value: Float?) -> PacketBuilder {
        putF32(value ?? -1.0, at: 12)
        return self
    }

    @discardableResult
    mutating func setCurrentSectorTimes(s1: Float, s2: Float, s3: Float) -> PacketBuilder {
        putF32(s1, at: 48)
        putF32(s2, at: 52)
        putF32(s3, at: 56)
        return self
    }

    @discardableResult
    mutating func setSpeed(_ metresPerSecond: Float, rpm: UInt16 = 0, gear: UInt8 = 0, numGears: UInt8 = 8) -> PacketBuilder {
        putF32(metresPerSecond, at: 120)
        putU16(rpm, at: 124)
        putU8((gear & 0x0F) | ((numGears & 0x0F) << 4), at: 128)
        return self
    }

    @discardableResult
    mutating func setThrottle(_ raw: UInt8, brake: UInt8, steering: Int8 = 0) -> PacketBuilder {
        putU8(brake, at: 112)
        putU8(raw, at: 113)
        putI8(steering, at: 115)
        return self
    }

    /// Updates the viewed participant (slot 0) fields used by lap tracking.
    @discardableResult
    mutating func setParticipant(
        sector: Int,
        currentLap: Int,
        lapsCompleted: Int = 0,
        lapInvalidated: Bool = false,
        lapDistance: UInt16 = 0,
        lastSectorTime: Float? = nil
    ) -> PacketBuilder {
        let offset = 464
        putU16(lapDistance, at: offset + 6)
        let completedByte = UInt8(lapsCompleted & 0x7F) | (lapInvalidated ? 0x80 : 0)
        putU8(completedByte, at: offset + 9)
        putU8(UInt8(currentLap), at: offset + 10)
        putU8(UInt8(sector & 0x07) | 0x08, at: offset + 11) // same-class bit set
        putF32(lastSectorTime ?? -123.0, at: offset + 12)
        return self
    }

    func build() -> Data {
        Data(bytes)
    }
}
