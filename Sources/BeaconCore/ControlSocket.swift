import Darwin
import Foundation

public enum ControlSocketDefaults {
    public static var defaultSocketPath: String {
        if let cachesURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let candidate = cachesURL
                .appendingPathComponent("ActiveBeacon", isDirectory: true)
                .appendingPathComponent("c.sock", isDirectory: false)
                .path
            if candidate.utf8CString.count <= 104 {
                return candidate
            }
        }
        return URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ab.sock", isDirectory: false)
            .path
    }
}

public enum ControlSocketError: Error, LocalizedError, Equatable {
    case notRunning
    case alreadyRunning
    case insecureSocketPath
    case pathTooLong
    case socketCreationFailed(Int32)
    case bindFailed(Int32)
    case listenFailed(Int32)
    case connectionFailed(Int32)
    case invalidResponse
    case timeout

    public var errorDescription: String? {
        switch self {
        case .notRunning:
            return "Active Beacon (app de barra de menú) no está en ejecución."
        case .alreadyRunning:
            return "Ya existe otra instancia de Active Beacon escuchando en el socket."
        case .insecureSocketPath:
            return "La ruta del socket Unix no es segura o pertenece a otro usuario."
        case .pathTooLong:
            return "La ruta del socket Unix excede el límite del sistema."
        case .socketCreationFailed(let code):
            return "No se pudo crear el socket Unix (errno \(code))."
        case .bindFailed(let code):
            return "No se pudo enlazar el socket Unix (errno \(code))."
        case .listenFailed(let code):
            return "No se pudo escuchar en el socket Unix (errno \(code))."
        case .connectionFailed(let code):
            return "No se pudo conectar al socket Unix (errno \(code))."
        case .invalidResponse:
            return "Respuesta inválida recibida desde Active Beacon."
        case .timeout:
            return "Tiempo de espera agotado al comunicarse con Active Beacon."
        }
    }
}

private enum SocketHelpers {
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func makeSockAddrUn(path: String) throws -> (sockaddr_un, socklen_t) {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            throw ControlSocketError.pathTooLong
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { sunPathPtr in
            let rawPtr = UnsafeMutableRawPointer(sunPathPtr).assumingMemoryBound(to: CChar.self)
            for (idx, byte) in pathBytes.enumerated() {
                rawPtr[idx] = byte
            }
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return (addr, socklen_t(MemoryLayout<sockaddr_un>.size))
    }

    static func enableNoSigPipe(_ fd: Int32) {
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    static func setTimeouts(_ fd: Int32, seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    static func setNonBlocking(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
    }

    static func writeAll(_ fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return true }
            var totalWritten = 0
            while totalWritten < rawBuffer.count {
                let written = Darwin.write(fd, base.advanced(by: totalWritten), rawBuffer.count - totalWritten)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if written == 0 { return false }
                totalWritten += written
            }
            return true
        }
    }

    static func readLineWithDeadline(_ fd: Int32, timeoutSeconds: Int = 5, maxBytes: Int = 65_536) -> Data? {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 1024)

        while buffer.count < maxBytes {
            let remainingMs = Int32(max(1, ceil(deadline.timeIntervalSinceNow * 1000)))
            if deadline.timeIntervalSinceNow <= 0 {
                return nil
            }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollRes = Darwin.poll(&pfd, 1, remainingMs)
            if pollRes < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if pollRes == 0 {
                return nil
            }

            let count = Darwin.read(fd, &chunk, chunk.count)
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 {
                break
            }
            buffer.append(contentsOf: chunk[0..<count])
            if let newlineIdx = buffer.firstIndex(of: 0x0A) {
                return Data(buffer[..<newlineIdx])
            }
        }
        return buffer.isEmpty ? nil : buffer
    }

    static func isOwnedUnixSocket(at path: String) throws -> Bool {
        var st = Darwin.stat()
        if lstat(path, &st) != 0 {
            if errno == ENOENT {
                return false
            }
            throw ControlSocketError.insecureSocketPath
        }
        let fileType = st.st_mode & S_IFMT
        guard fileType == S_IFSOCK, st.st_uid == getuid() else {
            throw ControlSocketError.insecureSocketPath
        }
        return true
    }

    static func ensureSecureParentDirectory(for socketPath: String) throws {
        let parentURL = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        let parentPath = parentURL.path
        if parentPath == "/tmp" || parentPath == "/private/tmp" {
            return
        }

        try FileManager.default.createDirectory(
            atPath: parentPath,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        var st = Darwin.stat()
        guard lstat(parentPath, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFDIR,
              st.st_uid == getuid() else {
            throw ControlSocketError.insecureSocketPath
        }
        chmod(parentPath, 0o700)
    }
}

/// Safety invariant: `@unchecked Sendable` is safe because all mutable lifecycle state
/// (`listenFD`, `wakeReadFD`, `wakeWriteFD`, `shouldStop`, `isRunning`, `acceptGroup`)
/// is protected by `stateLock`, and `clientSemaphore` / `DispatchQueue` are thread-safe.
public final class ControlSocketServer: @unchecked Sendable {
    public typealias RequestHandler = @Sendable (ControlRequest) async -> ControlResponse

    public let socketPath: String
    private let handler: RequestHandler
    private let stateLock = NSLock()
    private let acceptQueue = DispatchQueue(label: "com.activebeacon.control-accept", qos: .userInitiated)
    private let clientQueue = DispatchQueue(label: "com.activebeacon.control-clients", qos: .userInitiated, attributes: .concurrent)
    private let clientSemaphore = DispatchSemaphore(value: 8)

    private var listenFD: Int32 = -1
    private var wakeReadFD: Int32 = -1
    private var wakeWriteFD: Int32 = -1
    private var shouldStop = false
    private var isRunning = false
    private var acceptGroup: DispatchGroup?

    public init(
        socketPath: String = ControlSocketDefaults.defaultSocketPath,
        handler: @escaping RequestHandler
    ) {
        self.socketPath = socketPath
        self.handler = handler
    }

    deinit {
        stop()
    }

    public func start() throws {
        stateLock.lock()
        if isRunning {
            stateLock.unlock()
            return
        }
        stateLock.unlock()

        try SocketHelpers.ensureSecureParentDirectory(for: socketPath)

        if try SocketHelpers.isOwnedUnixSocket(at: socketPath) {
            if isSocketAlive(path: socketPath) {
                throw ControlSocketError.alreadyRunning
            }
            unlink(socketPath)
        }

        var pipeFDs: [Int32] = [-1, -1]
        guard Darwin.pipe(&pipeFDs) == 0 else {
            throw ControlSocketError.socketCreationFailed(errno)
        }
        SocketHelpers.setNonBlocking(pipeFDs[0])
        SocketHelpers.setNonBlocking(pipeFDs[1])

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            let err = errno
            Darwin.close(pipeFDs[0])
            Darwin.close(pipeFDs[1])
            throw ControlSocketError.socketCreationFailed(err)
        }

        SocketHelpers.enableNoSigPipe(fd)

        do {
            let (initialAddr, addrLen) = try SocketHelpers.makeSockAddrUn(path: socketPath)
            var addr = initialAddr
            let bindResult = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                    Darwin.bind(fd, sockaddrPtr, addrLen)
                }
            }
            guard bindResult == 0 else {
                let err = errno
                Darwin.close(fd)
                Darwin.close(pipeFDs[0])
                Darwin.close(pipeFDs[1])
                throw ControlSocketError.bindFailed(err)
            }
        } catch {
            Darwin.close(fd)
            Darwin.close(pipeFDs[0])
            Darwin.close(pipeFDs[1])
            throw error
        }

        chmod(socketPath, 0o600)

        guard Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            Darwin.close(pipeFDs[0])
            Darwin.close(pipeFDs[1])
            unlink(socketPath)
            throw ControlSocketError.listenFailed(err)
        }

        let wakeRead = pipeFDs[0]
        let wakeWrite = pipeFDs[1]

        let group = DispatchGroup()
        group.enter()

        stateLock.lock()
        self.listenFD = fd
        self.wakeReadFD = wakeRead
        self.wakeWriteFD = wakeWrite
        self.shouldStop = false
        self.isRunning = true
        self.acceptGroup = group
        stateLock.unlock()

        acceptQueue.async { [weak self] in
            defer { group.leave() }
            self?.runAcceptLoop(listenFD: fd, wakeReadFD: wakeRead, wakeWriteFD: wakeWrite)
        }
    }

    public func stop() {
        stateLock.lock()
        guard isRunning else {
            stateLock.unlock()
            return
        }
        shouldStop = true
        let writeFD = wakeWriteFD
        let group = acceptGroup
        acceptGroup = nil
        stateLock.unlock()

        if writeFD >= 0 {
            var byte: UInt8 = 1
            _ = Darwin.write(writeFD, &byte, 1)
        }
        group?.wait()
    }

    private func isSocketAlive(path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        guard let (initialAddr, addrLen) = try? SocketHelpers.makeSockAddrUn(path: path) else {
            return false
        }
        var addr = initialAddr
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.connect(fd, sockaddrPtr, addrLen)
            }
        }
        return result == 0
    }

    private func runAcceptLoop(listenFD: Int32, wakeReadFD: Int32, wakeWriteFD: Int32) {
        defer {
            Darwin.close(listenFD)
            Darwin.close(wakeReadFD)
            Darwin.close(wakeWriteFD)
            unlink(socketPath)

            stateLock.lock()
            self.listenFD = -1
            self.wakeReadFD = -1
            self.wakeWriteFD = -1
            self.isRunning = false
            stateLock.unlock()
        }

        while true {
            stateLock.lock()
            let stopRequested = shouldStop
            stateLock.unlock()
            if stopRequested { break }

            var pfds = [
                pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: wakeReadFD, events: Int16(POLLIN), revents: 0)
            ]
            let pollResult = Darwin.poll(&pfds, 2, -1)
            if pollResult < 0 {
                if errno == EINTR { continue }
                break
            }

            if (pfds[1].revents & Int16(POLLIN | POLLHUP | POLLERR | POLLNVAL)) != 0 {
                break
            }
            if (pfds[0].revents & Int16(POLLNVAL | POLLERR | POLLHUP)) != 0 {
                break
            }
            guard (pfds[0].revents & Int16(POLLIN)) != 0 else {
                continue
            }

            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                break
            }

            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard Darwin.getpeereid(clientFD, &peerUID, &peerGID) == 0, peerUID == getuid() else {
                Darwin.close(clientFD)
                continue
            }

            guard clientSemaphore.wait(timeout: .now()) == .success else {
                Darwin.close(clientFD)
                continue
            }

            SocketHelpers.enableNoSigPipe(clientFD)
            SocketHelpers.setTimeouts(clientFD, seconds: 5)

            let handler = self.handler
            let semaphore = self.clientSemaphore
            let writeQueue = self.clientQueue
            clientQueue.async {
                Self.handleClientOnQueue(
                    clientFD,
                    handler: handler,
                    writeQueue: writeQueue,
                    semaphore: semaphore
                )
            }
        }
    }

    private static func handleClientOnQueue(
        _ clientFD: Int32,
        handler: @escaping RequestHandler,
        writeQueue: DispatchQueue,
        semaphore: DispatchSemaphore
    ) {
        guard let lineData = SocketHelpers.readLineWithDeadline(clientFD, timeoutSeconds: 5) else {
            Darwin.close(clientFD)
            semaphore.signal()
            return
        }

        let request: ControlRequest
        do {
            request = try SocketHelpers.makeDecoder().decode(ControlRequest.self, from: lineData)
        } catch {
            let errResponse = ControlResponse(ok: false, message: "Petición JSON inválida: \(error.localizedDescription)")
            if var encoded = try? SocketHelpers.makeEncoder().encode(errResponse) {
                encoded.append(0x0A)
                _ = SocketHelpers.writeAll(clientFD, data: encoded)
            }
            Darwin.close(clientFD)
            semaphore.signal()
            return
        }

        Task {
            let response = await handler(request)
            writeQueue.async {
                if var encoded = try? SocketHelpers.makeEncoder().encode(response) {
                    encoded.append(0x0A)
                    _ = SocketHelpers.writeAll(clientFD, data: encoded)
                }
                Darwin.close(clientFD)
                semaphore.signal()
            }
        }
    }
}

public final class ControlSocketClient: Sendable {
    public let socketPath: String

    public init(socketPath: String = ControlSocketDefaults.defaultSocketPath) {
        self.socketPath = socketPath
    }

    public func send(_ request: ControlRequest, timeoutSeconds: Int = 3) throws -> ControlResponse {
        guard try SocketHelpers.isOwnedUnixSocket(at: socketPath) else {
            throw ControlSocketError.notRunning
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw ControlSocketError.socketCreationFailed(errno)
        }
        defer { Darwin.close(fd) }

        SocketHelpers.enableNoSigPipe(fd)
        SocketHelpers.setTimeouts(fd, seconds: timeoutSeconds)

        let (initialAddr, addrLen) = try SocketHelpers.makeSockAddrUn(path: socketPath)
        var addr = initialAddr
        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.connect(fd, sockaddrPtr, addrLen)
            }
        }
        guard connectResult == 0 else {
            let err = errno
            if err == ENOENT || err == ECONNREFUSED {
                throw ControlSocketError.notRunning
            }
            throw ControlSocketError.connectionFailed(err)
        }

        var payload = try SocketHelpers.makeEncoder().encode(request)
        payload.append(0x0A)
        guard SocketHelpers.writeAll(fd, data: payload) else {
            throw ControlSocketError.connectionFailed(errno)
        }

        guard let responseData = SocketHelpers.readLineWithDeadline(fd, timeoutSeconds: timeoutSeconds) else {
            throw ControlSocketError.invalidResponse
        }

        do {
            return try SocketHelpers.makeDecoder().decode(ControlResponse.self, from: responseData)
        } catch {
            throw ControlSocketError.invalidResponse
        }
    }
}
