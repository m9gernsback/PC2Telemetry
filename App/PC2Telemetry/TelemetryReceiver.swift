import Foundation
import Darwin

/// UDP listener bound to 0.0.0.0:5606.
///
/// Both the game's broadcast datagrams (needs the multicast entitlement on
/// iOS) and the PC relay's unicast datagrams arrive on this socket.
final class TelemetryReceiver {
    enum ReceiverError: LocalizedError {
        case socketFailed(Int32)
        case bindFailed(Int32)

        var errorDescription: String? {
            switch self {
            case .socketFailed(let code):
                return "创建 UDP socket 失败：\(Self.reason(code))"
            case .bindFailed(let code):
                return "绑定端口 \(TelemetryReceiver.port) 失败：\(Self.reason(code))。端口可能被其他 App 占用，或上一次监听没有释放。"
            }
        }

        private static func reason(_ code: Int32) -> String {
            String(cString: strerror(code)) + " (errno \(code))"
        }
    }

    static let port: UInt16 = 5606

    private var socketFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "pc2telemetry.receiver", qos: .userInitiated)
    private let bufferSize = 2048

    /// Called on the receiver queue for every received datagram, with the
    /// sender's IPv4 address.
    var onPacket: ((Data, String) -> Void)?

    func start() throws {
        guard socketFD < 0 else { return }

        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { throw ReceiverError.socketFailed(errno) }

        var reuse: Int32 = 1
        let optionSize = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, optionSize)
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &reuse, optionSize)

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = Self.port.bigEndian
        address.sin_addr = in_addr(s_addr: INADDR_ANY)

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            let code = errno
            close(fd)
            throw ReceiverError.bindFailed(code)
        }

        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        socketFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.drain(fd)
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        readSource = source
    }

    func stop() {
        readSource?.cancel()
        readSource = nil
        socketFD = -1
    }

    private func drain(_ fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while true {
            var sender = sockaddr_in()
            var senderLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = buffer.withUnsafeMutableBytes { raw in
                withUnsafeMutablePointer(to: &sender) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                        recvfrom(fd, raw.baseAddress, raw.count, 0, sockaddrPointer, &senderLength)
                    }
                }
            }
            // 0 bytes, EAGAIN or error: nothing more to read right now.
            guard received > 0 else { return }
            onPacket?(Data(buffer[0..<received]), Self.describe(sender))
        }
    }

    private static func describe(_ address: sockaddr_in) -> String {
        var address = address
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &address.sin_addr, &text, socklen_t(INET_ADDRSTRLEN)) != nil else {
            return "unknown"
        }
        return String(cString: text)
    }
}
