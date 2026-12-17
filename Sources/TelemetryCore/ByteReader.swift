import Foundation

/// Bounds-checked little-endian readers over one already-validated UDP payload.
///
/// All offsets are relative to the start of the payload. The decoder validates
/// the packet length before reading, so individual reads are unchecked for
/// speed on the 60 Hz receive path.
struct PacketReader {
    let bytes: UnsafeRawBufferPointer

    init(_ bytes: UnsafeRawBufferPointer) {
        self.bytes = bytes
    }

    var count: Int { bytes.count }

    @inline(__always)
    func u8(_ offset: Int) -> UInt8 {
        bytes[offset]
    }

    @inline(__always)
    func i8(_ offset: Int) -> Int8 {
        Int8(bitPattern: bytes[offset])
    }

    @inline(__always)
    func u16(_ offset: Int) -> UInt16 {
        UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
    }

    @inline(__always)
    func i16(_ offset: Int) -> Int16 {
        Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))
    }

    @inline(__always)
    func u32(_ offset: Int) -> UInt32 {
        UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
    }

    @inline(__always)
    func i32(_ offset: Int) -> Int32 {
        Int32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: Int32.self))
    }

    @inline(__always)
    func f32(_ offset: Int) -> Float {
        Float(bitPattern: u32(offset))
    }

    func vec3(_ offset: Int) -> SIMD3<Float> {
        SIMD3(f32(offset), f32(offset + 4), f32(offset + 8))
    }

    func vec3i16(_ offset: Int) -> SIMD3<Int16> {
        SIMD3(i16(offset), i16(offset + 2), i16(offset + 4))
    }

    /// Fixed-size, zero-padded ASCII/UTF-8 string.
    func fixedString(_ offset: Int, length: Int) -> String {
        let slice = bytes[offset ..< (offset + length)]
        let end = slice.firstIndex(of: 0) ?? slice.endIndex
        return String(decoding: slice[..<end], as: UTF8.self)
    }
}

@inline(__always)
func normalizedByte(_ raw: UInt8) -> Float {
    Float(raw) / 255.0
}

@inline(__always)
func normalizedSteering(_ raw: Int8) -> Float {
    min(1.0, max(-1.0, Float(raw) / 127.0))
}

/// The game uses negative sentinels (`-1.0`, and `-123.0` for sector times)
/// for "no time yet"; expose those as `nil`.
@inline(__always)
func validTime(_ raw: Float) -> TimeInterval? {
    raw >= 0 ? Double(raw) : nil
}
