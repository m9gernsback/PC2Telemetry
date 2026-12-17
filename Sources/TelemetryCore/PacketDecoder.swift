import Foundation

/// Stateless decoder for the UDP payloads Project CARS 2 emits in
/// `UDP Protocol Version = Project CARS 1` compatible mode.
///
/// Packet kinds are identified by payload length first, then the low two bits
/// of `payload[2]` are validated (`0` telemetry, `1` strings, `2` additional
/// strings). PC2 native-protocol packets are reported as `.unsupported`.
public struct PacketDecoder: Sendable {
    public static let telemetryPacketSize = 1367
    public static let participantStringsPacketSize = 1347
    public static let additionalParticipantStringsPacketSize = 1028

    public init() {}

    /// Decodes a UDP payload. `data` may be a slice with a non-zero start index.
    public func decode(_ data: Data) -> DecodedPacket {
        data.withUnsafeBytes { raw in
            decode(raw)
        }
    }

    public func decode(_ data: [UInt8]) -> DecodedPacket {
        data.withUnsafeBytes { raw in
            decode(raw)
        }
    }

    public func decode(_ bytes: UnsafeRawBufferPointer) -> DecodedPacket {
        guard bytes.count >= 3 else {
            return .unsupported(size: bytes.count)
        }
        let reader = PacketReader(bytes)
        let typeBits = reader.u8(2) & 0x03
        switch bytes.count {
        case Self.telemetryPacketSize where typeBits == 0:
            return .telemetry(TelemetryPacket(reader: reader))
        case Self.participantStringsPacketSize where typeBits == 1:
            return .participantStrings(ParticipantStringsPacket(reader: reader))
        case Self.additionalParticipantStringsPacketSize where typeBits == 2:
            return .additionalParticipantStrings(AdditionalParticipantStringsPacket(reader: reader))
        default:
            return .unsupported(size: bytes.count)
        }
    }
}
