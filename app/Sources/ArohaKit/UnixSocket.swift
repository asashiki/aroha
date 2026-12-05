import Foundation

/// Minimal newline-delimited JSON over a Unix domain socket. One request → one response line.
public enum UnixSocket {
    static func address(_ path: String) -> sockaddr_un {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8.prefix(103))
        withUnsafeMutableBytes(of: &a.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        return a
    }

    static func readLine(_ fd: Int32, limit: Int = 1 << 22) -> Data? {
        var out = Data(); var byte: UInt8 = 0
        while out.count < limit {
            let n = read(fd, &byte, 1)
            if n <= 0 { return out.isEmpty ? nil : out }
            if byte == 0x0A { return out }
            out.append(byte)
        }
        return out
    }

    static func writeAll(_ fd: Int32, _ data: Data) {
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { return }
                off += n
            }
        }
    }

    /// Client: send one request, wait for one response.
    public static func request(_ req: IPCRequest, path: String = ArohaPaths.socket, timeout: TimeInterval = 10) throws -> IPCResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "aroha.ipc", code: 1, userInfo: [NSLocalizedDescriptionKey: "socket() 失败"]) }
        defer { close(fd) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = address(path)
        let r = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard r == 0 else { throw NSError(domain: "aroha.ipc", code: 2, userInfo: [NSLocalizedDescriptionKey: "Aroha 没有在运行（连不上 \(path)）"]) }
        var data = try IPCCoding.encoder.encode(req); data.append(0x0A)
        writeAll(fd, data)
        guard let line = readLine(fd) else { throw NSError(domain: "aroha.ipc", code: 3, userInfo: [NSLocalizedDescriptionKey: "Aroha 没有回应"]) }
        return try IPCCoding.decoder.decode(IPCResponse.self, from: line)
    }

    /// Server: accept connections on a background thread; `handler` is called off the main thread.
    public final class Server {
        let path: String
        var fd: Int32 = -1
        let handler: (IPCRequest) -> IPCResponse

        public init(path: String = ArohaPaths.socket, handler: @escaping (IPCRequest) -> IPCResponse) {
            self.path = path; self.handler = handler
        }

        public func start() throws {
            unlink(path)
            fd = socket(AF_UNIX, SOCK_STREAM, 0)
            var addr = UnixSocket.address(path)
            let b = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            guard b == 0, listen(fd, 8) == 0 else { throw NSError(domain: "aroha.ipc", code: 4, userInfo: [NSLocalizedDescriptionKey: "无法监听 \(path)"]) }
            chmod(path, 0o600)
            let t = Thread { [weak self] in self?.loop() }
            t.name = "aroha.ipc"; t.qualityOfService = .utility; t.start()
        }

        func loop() {
            while fd >= 0 {
                let c = accept(fd, nil, nil)
                if c < 0 { if errno == EINTR { continue }; return }
                DispatchQueue.global(qos: .utility).async { [handler] in
                    defer { close(c) }
                    while let line = UnixSocket.readLine(c) {
                        let resp: IPCResponse
                        if let req = try? IPCCoding.decoder.decode(IPCRequest.self, from: line) { resp = handler(req) }
                        else { resp = IPCResponse(ok: false, error: "无法解析请求") }
                        var out = (try? IPCCoding.encoder.encode(resp)) ?? Data("{\"ok\":false}".utf8)
                        out.append(0x0A)
                        UnixSocket.writeAll(c, out)
                    }
                }
            }
        }

        public func stop() { if fd >= 0 { close(fd); fd = -1 }; unlink(path) }
    }
}
