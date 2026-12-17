import Foundation

/// One datagram stored in a `.pc2rec` capture.
public struct CaptureRecord: Equatable, Sendable {
    /// Milliseconds since the first packet of the capture (receiver monotonic clock).
    public let timestampMs: UInt32
    /// Raw UDP payload, unmodified.
    public let payload: Data

    public init(timestampMs: UInt32, payload: Data) {
        self.timestampMs = timestampMs
        self.payload = payload
    }
}

public enum CaptureFileError: Error, Equatable, CustomStringConvertible {
    case badMagic
    case truncatedRecordHeader(offset: Int)
    case truncatedPayload(offset: Int)

    public var description: String {
        switch self {
        case .badMagic:
            return "not a .pc2rec capture (bad magic)"
        case .truncatedRecordHeader(let offset):
            return "truncated record header at byte \(offset)"
        case .truncatedPayload(let offset):
            return "truncated record payload at byte \(offset)"
        }
    }
}

/// Reader for the `.pc2rec` capture format written by `tools/pc2_capture.py`:
///
///     magic:   8 bytes  "PC2REC01"
///     record*: u32 LE timestamp_ms, u16 LE payload_len, payload bytes
///
/// Only uncompressed `.pc2rec` files are supported in Swift. `.pc2rec.gz`
/// files must be decompressed first (for example with `gunzip`).
public struct CaptureFile: Equatable, Sendable {
    public static let magic: [UInt8] = Array("PC2REC01".utf8)

    public let records: [CaptureRecord]

    public init(records: [CaptureRecord]) {
        self.records = records
    }

    public init(data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= Self.magic.count, Array(bytes[0..<Self.magic.count]) == Self.magic else {
            throw CaptureFileError.badMagic
        }

        var records: [CaptureRecord] = []
        var offset = Self.magic.count
        while offset < bytes.count {
            guard offset + 6 <= bytes.count else {
                throw CaptureFileError.truncatedRecordHeader(offset: offset)
            }
            let timestampMs = UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
            let length = Int(bytes[offset + 4]) | (Int(bytes[offset + 5]) << 8)
            offset += 6
            guard offset + length <= bytes.count else {
                throw CaptureFileError.truncatedPayload(offset: offset)
            }
            records.append(
                CaptureRecord(
                    timestampMs: timestampMs,
                    payload: Data(bytes[offset..<(offset + length)])
                )
            )
            offset += length
        }
        self.records = records
    }

    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    public var durationMs: Int {
        guard let first = records.first?.timestampMs, let last = records.last?.timestampMs else {
            return 0
        }
        return Int(last) - Int(first)
    }
}
