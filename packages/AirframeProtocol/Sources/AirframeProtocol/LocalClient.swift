import Darwin
import Foundation

public struct ManagerReply: Decodable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        guard exitCode == 0 else { throw LocalClient.Failure.rejected(stderr) }
        return try JSONDecoder().decode(type, from: Data(stdout.utf8))
    }
}

/// One bounded, synchronous v1 exchange. Use off the UI thread.
/// Pin the peer before sending a command so an old selection can't address a new process.
public struct LocalClient: Sendable {
    /// Independent test sessions can only select a random subdirectory of this
    /// user's cache. The manager additionally requires an explicit PID-limited trial.
    public static let fixtureID = ProcessInfo.processInfo.environment["AIRFRAME_TEST_RUN"].flatMap(UUID.init(uuidString:))
    public static let airframe: LocalClient = {
        var root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/dev.pacurar.airframe")
        if let fixtureID { root.appendPathComponent("t-" + fixtureID.uuidString.prefix(16)) }
        return LocalClient(path: root.appendingPathComponent("manager.sock").path)
    }()
    public static let aerospace = LocalClient(path: "/tmp/bobko.aerospace-\(NSUserName()).sock")
    public let path: String
    public init(path: String) { self.path = path }

    public enum Failure: Error, Equatable, LocalizedError {
        case offline, timeout, invalidPeer, malformed, restarted, rejected(String)
        public var errorDescription: String? {
            switch self {
            case .offline: return "Manager is offline"
            case .timeout: return "Manager did not respond in time"
            case .invalidPeer: return "Cannot verify the manager's identity"
            case .malformed: return "Unsupported manager response"
            case .restarted: return "Manager changed. Refresh the selection."
            case .rejected(let message): return message
            }
        }
    }

    public func request(_ arguments: [String], expectingPID: pid_t? = nil, instance: UUID? = nil,
                        expectedRevision: UInt64? = nil, timeoutMS: Int = 1500) throws -> (pid: pid_t, reply: ManagerReply) {
        let wire = try Wire(path: path, expected: expectingPID, timeoutMS: timeoutMS)
        try wire.send(arguments, instance: instance, expectedRevision: expectedRevision)
        let reply = try JSONDecoder().decode(ManagerReply.self, from: wire.frame())
        return (wire.pid, reply)
    }
}

private typealias Failure = LocalClient.Failure

private final class Wire: @unchecked Sendable {
    let fd: Int32
    let pid: pid_t
    private let deadline: DispatchTime

    init(path: String, expected: pid_t?, timeoutMS: Int) throws {
        guard timeoutMS > 0 else { throw Failure.timeout }
        deadline = .now() + .milliseconds(timeoutMS)
        let socketFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketFD >= 0 else { throw Failure.offline }
        var connected = false
        defer { if !connected { close(socketFD) } }
        _ = fcntl(socketFD, F_SETFD, FD_CLOEXEC)
        var limit = timeval(tv_sec: timeoutMS / 1000, tv_usec: Int32(timeoutMS % 1000 * 1000))
        var yes: Int32 = 1
        guard setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0,
              setsockopt(socketFD, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(socketFD, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size)) == 0
        else { throw Failure.offline }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.malformed }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let result = withUnsafePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socketFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            if errno == ENOENT || errno == ECONNREFUSED { throw Failure.offline }
            throw Failure.invalidPeer
        }
        var uid: uid_t = 0, gid: gid_t = 0
        var peer: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getpeereid(socketFD, &uid, &gid) == 0, uid == geteuid(),
              getsockopt(socketFD, SOL_LOCAL, LOCAL_PEERPID, &peer, &length) == 0, peer > 0 else { throw Failure.invalidPeer }
        if let expected, peer != expected { throw Failure.restarted }
        fd = socketFD
        pid = peer
        connected = true
        try writeData(withUnsafeBytes(of: UInt32(1)) { Data($0) })
        guard try readWord() == 1 else { throw Failure.malformed }
    }

    deinit { close(fd) }

    private func transfer(_ raw: UnsafeMutableRawBufferPointer, writing: Bool, stream: Bool = false) throws {
        var offset = 0
        while offset < raw.count {
            guard stream || DispatchTime.now() < deadline else { throw Failure.timeout }
            let pointer = raw.baseAddress!.advanced(by: offset)
            let n = writing ? write(fd, pointer, raw.count - offset) : read(fd, pointer, raw.count - offset)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw n < 0 && errno == EAGAIN ? Failure.timeout : Failure.malformed }
            offset += n
        }
    }
    private func writeData(_ data: Data) throws {
        var copy = data
        try copy.withUnsafeMutableBytes { try transfer($0, writing: true) }
    }
    private func readWord(stream: Bool = false) throws -> UInt32 {
        var word: UInt32 = 0
        try withUnsafeMutableBytes(of: &word) { try transfer($0, writing: false, stream: stream) }
        return word
    }
    func send(_ args: [String], instance: UUID?, expectedRevision: UInt64? = nil) throws {
        var request: [String: Any] = ["args": args, "stdin": "", "windowId": NSNull(), "workspace": NSNull()]
        if let instance { request["instance"] = instance.uuidString }
        if let expectedRevision { request["expectedRevision"] = expectedRevision }
        let json = try JSONSerialization.data(withJSONObject: request)
        var packet = withUnsafeBytes(of: UInt32(json.count)) { Data($0) }
        packet.append(json)
        try writeData(packet)
    }
    func frame(stream: Bool = false) throws -> Data {
        let size = Int(try readWord(stream: stream))
        guard (1...16_777_216).contains(size) else { throw Failure.malformed }
        var payload = Data(count: size)
        try payload.withUnsafeMutableBytes { try transfer($0, writing: false, stream: stream) }
        return payload
    }
    func listen(_ onEvent: @escaping @Sendable (Data) -> Void) throws {
        var noTimeout = timeval()
        guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &noTimeout, socklen_t(MemoryLayout<timeval>.size)) == 0
        else { throw Failure.offline }
        DispatchQueue.global(qos: .utility).async { [self] in
            while let data = try? frame(stream: true) { onEvent(data) }
            onEvent(Data())
        }
    }
}

public final class ManagerSubscription: Sendable {
    private let wire: Wire
    fileprivate init(_ wire: Wire) { self.wire = wire }
    public func cancel() { shutdown(wire.fd, SHUT_RDWR) }
    deinit { cancel() }
}

extension ManagerSession {
    public func subscribe(_ events: [String], onEvent: @escaping @Sendable (Data) -> Void) throws -> ManagerSubscription {
        let wire = try Wire(path: client.path, expected: pid, timeoutMS: 1000)
        try wire.send(["subscribe"] + events, instance: instance)
        try wire.listen(onEvent)
        return ManagerSubscription(wire)
    }
}
