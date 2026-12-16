import BarFoldProtocol
import Darwin
import Foundation

enum ControlClientError: LocalizedError {
    case appUnavailable
    case io(String)
    case decode(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .appUnavailable:
            return "BarFold is not running"
        case .io(let message):
            return message
        case .decode(let message):
            return "Could not decode the app response: \(message)"
        case .timeout:
            return "The app did not answer before the timeout"
        }
    }
}

struct ControlClient {
    let socketPath: String
    // Reuse one monotonic budget for the command, including all its polls.
    private let deadline: DispatchTime

    init(socketPath: String = BarFoldPaths.socketURL.path, timeout: TimeInterval = 3) {
        self.socketPath = socketPath
        self.deadline = .now() + timeout
    }

    private func remaining() throws -> TimeInterval {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < deadline.uptimeNanoseconds else { throw ControlClientError.timeout }
        return Double(deadline.uptimeNanoseconds - now) / 1_000_000_000
    }

    func pauseBeforePoll(_ delay: TimeInterval) throws {
        Thread.sleep(forTimeInterval: min(delay, try remaining()))
    }

    func checkedData(_ request: ControlRequest) throws -> JSONValue {
        let response = try send(request)
        guard response.ok else {
            throw response.error ?? ControlError(code: ControlErrorCode.internalError, message: "Unknown app error")
        }
        return response.data ?? .null
    }

    private func setSendTimeout(_ descriptor: Int32) throws {
        // A zero timeval disables socket timeouts. Round *up* to one µs.
        let micros = Int((try remaining() * 1_000_000).rounded(.up))
        var value = timeval(tv_sec: micros / 1_000_000, tv_usec: Int32(micros % 1_000_000))
        guard setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &value, socklen_t(MemoryLayout.size(ofValue: value))) == 0 else {
            throw ControlClientError.io("setsockopt() failed: \(posixMessage())")
        }
    }

    func send(_ request: ControlRequest) throws -> ControlResponse {
        signal(SIGPIPE, SIG_IGN)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw ControlClientError.io("socket() failed: \(posixMessage())")
        }
        defer { close(descriptor) }

        try setSendTimeout(descriptor)

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count <= capacity else {
            throw ControlClientError.io("socket path is too long")
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { destination in
                for index in 0..<capacity { destination[index] = 0 }
                for (index, byte) in pathBytes.enumerated() { destination[index] = byte }
            }
        }

        let connectResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(descriptor, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else {
            let code = errno
            if code == ETIMEDOUT || code == EAGAIN { throw ControlClientError.timeout }
            if code == ENOENT || code == ECONNREFUSED || code == ECONNRESET {
                throw ControlClientError.appUnavailable
            }
            throw ControlClientError.io("connect() failed: \(posixMessage(code))")
        }

        guard var data = try? JSONEncoder().encode(request) else {
            throw ControlClientError.io("Could not encode the request")
        }
        data.append(0x0A)
        try writeAll(descriptor, data)
        let responseData = try readResponse(descriptor)
        let response: ControlResponse
        do {
            response = try JSONDecoder().decode(ControlResponse.self, from: responseData)
        } catch {
            throw ControlClientError.decode(error.localizedDescription)
        }
        guard response.id == request.id, response.command == request.command else {
            throw ControlClientError.decode("Mismatched request id or command")
        }
        _ = try remaining()
        return response
    }

    private func writeAll(_ descriptor: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < rawBuffer.count {
                try setSendTimeout(descriptor)
                let count = Darwin.write(descriptor, base.advanced(by: offset), rawBuffer.count - offset)
                if count <= 0 {
                    if errno == EAGAIN || errno == EWOULDBLOCK {
                        throw ControlClientError.timeout
                    }
                    throw ControlClientError.io("write() failed: \(posixMessage())")
                }
                offset += count
            }
        }
    }

    private func readResponse(_ descriptor: Int32) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            // A closed peer may still have buffered data. On macOS changing
            // SO_RCVTIMEO can fail with EINVAL in that state; poll drains it.
            var ready = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let milliseconds = Int32(clamping: Int((try remaining() * 1000).rounded(.up)))
            let result = poll(&ready, 1, milliseconds)
            if result == 0 { throw ControlClientError.timeout }
            if result < 0 {
                if errno == EINTR { continue }
                throw ControlClientError.io("poll() failed: \(posixMessage())")
            }
            let count = buffer.withUnsafeMutableBytes { rawBuffer -> Int in
                guard let base = rawBuffer.baseAddress else { return 0 }
                return recv(descriptor, base, rawBuffer.count, MSG_DONTWAIT)
            }
            if count > 0 {
                let end = buffer[..<count].firstIndex(of: 0x0A) ?? count
                guard data.count + end <= ControlProtocol.maxMessageBytes else {
                    throw ControlClientError.decode("Response exceeds the protocol size limit")
                }
                data.append(contentsOf: buffer[..<end])
                if end < count { return data }
                continue
            }
            if count == 0 { throw ControlClientError.decode("Incomplete JSON line") }
            if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR { continue }
            throw ControlClientError.io("read() failed: \(posixMessage())")
        }
    }

    private func posixMessage(_ code: Int32 = errno) -> String {
        String(cString: strerror(code))
    }
}
