#if os(macOS)
import Darwin
import Foundation

/// The downloader and ani-rss, started one after the other and stopped together.
///
/// A small shell script is their parent. It holds one end of a pipe; the other end closes when Aroha ends, in whatever
/// way, and the script then stops both. If the script itself is killed, `stopLeftovers` finds them by their arguments.
@MainActor
final class AniRssPrograms {
    /// "watchdog", "downloader" or "ani-rss". Finishes when all is stopped.
    let exits: AsyncStream<String>
    private(set) var hasExited = false

    private let exited: AsyncStream<String>.Continuation
    private let script = Process()
    private let input = Pipe()
    private let root: URL
    private var sources: [any DispatchSourceProtocol] = []
    private var ids: [String: pid_t] = [:]

    private nonisolated static let name = "aroha-ani-rss"

    /// $1 data folder, $2 downloader, $3 port of ani-rss, which starts at the first line of input. The subscriptions are
    /// saved before the downloader goes.
    private static let watchdog = """
    root=$1
    cd "$root" || exit 1
    umask 077
    stop() {
      [ -n "$1" ] || return 0
      kill -TERM "$1" 2>/dev/null
      n=0
      while kill -0 "$1" 2>/dev/null; do
        n=$((n + 1))
        [ $n -lt 200 ] || kill -KILL "$1" 2>/dev/null
        sleep 0.1
      done
    }
    finish() {
      trap '' HUP INT TERM
      stop "$service"
      stop "$downloader"
      exit 0
    }
    trap finish HUP INT TERM
    env -i HOME="$root/home" TMPDIR="$root/tmp" PATH=/usr/bin:/bin LANG=en_US.UTF-8 TRANSMISSION_WEB_HOME="$root/web" \
      "$2" -f -g "$root/transmission" </dev/null >>"$root/logs/daemon.log" 2>&1 &
    downloader=$!
    echo "$downloader"
    read -r line || finish
    env -i HOME="$root/home" TMPDIR="$root/tmp" PATH=/usr/bin:/bin LANG=en_US.UTF-8 CONFIG="$root/ani-rss" \
      "$root/jre/Contents/Home/bin/java" -Xms32m -Xmx256m -XX:-UsePerfData -Djava.awt.headless=true \
      -Duser.home="$root/home" -Djava.io.tmpdir="$root/tmp" -jar "$root/app/ani-rss.jar" \
      --server.address=127.0.0.1 --server.port="$3" --ani-rss-desktop=true \
      </dev/null >>"$root/logs/ani-rss.log" 2>&1 &
    service=$!
    echo "$service"
    exec >/dev/null
    while read -r line; do :; done
    finish
    """

    init(root: URL, helper: URL, port: Int) throws {
        self.root = root
        (exits, exited) = AsyncStream.makeStream(of: String.self)
        let output = Pipe()
        script.executableURL = URL(fileURLWithPath: "/bin/sh")
        script.arguments = ["-c", Self.watchdog, Self.name, root.path, helper.path, String(port)]
        script.environment = ["PATH": "/usr/bin:/bin"]
        script.standardInput = input
        script.standardOutput = output
        script.standardError = FileHandle.nullDevice
        // Another program that Aroha starts must not keep the pipe open.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        try script.run()
        watch(script.processIdentifier, "watchdog")
        // Written to when the script may be gone already.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        output.fileHandleForReading.readabilityHandler = { handle in
            // One number at a time, each written at once. The end when the script is gone.
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let started = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
            Task { @MainActor [weak self] in
                guard let self else { return }
                for id in started {
                    let name = ids.isEmpty ? "downloader" : "ani-rss"
                    ids[name] = id
                    watch(id, name)
                }
            }
        }
    }

    /// Starts ani-rss, which sends the downloader's password as soon as it runs.
    func goOn() { try? input.fileHandleForWriting.write(contentsOf: Data("\n".utf8)) }

    /// Is it the program started here that answers on that port? Another one may have been quicker, and must not be sent
    /// a key or a password.
    func holds(_ port: Int, _ name: String) -> Bool {
        guard !hasExited, let id = ids[name] else { return false }
        return Self.listens(id, on: port)
    }

    private func watch(_ id: pid_t, _ name: String) {
        let source = DispatchSource.makeProcessSource(identifier: id, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.ended(name) } }
        source.activate()
        sources.append(source)
        // It may have ended before anyone watched.
        if kill(id, 0) != 0 { ended(name) }
    }

    private func ended(_ name: String) {
        hasExited = true
        exited.yield(name)
    }

    /// Returns when nothing runs any more, about a second as a rule. Goes through with it even when cancelled.
    func stop() async {
        sources.forEach { $0.cancel() }
        sources = []
        try? input.fileHandleForWriting.close()
        let root = root, script = script
        await Task.detached {
            // The script waits 20 s for each before it kills it.
            for _ in 0..<450 where script.isRunning { usleep(100_000) }
            if script.isRunning { kill(script.processIdentifier, SIGKILL) }
            Self.stopLeftovers(root)
        }.value
        exited.finish()
    }

    // MARK: Leftovers

    /// Stops what still runs with this data folder. Call only with the lock held: another Aroha's programs look the same.
    /// Returns whether there was anything.
    @discardableResult
    nonisolated static func stopLeftovers(_ root: URL) -> Bool {
        var running = find(root)
        guard !running.isEmpty else { return false }
        Log.warn("ani-rss", "stopping \(running.count) programs left over")
        for signal in [SIGTERM, SIGKILL] {
            running.forEach { kill($0, signal) }
            for _ in 0..<200 {
                usleep(100_000)
                running = running.filter { kill($0, 0) == 0 }
                if running.isEmpty { return true }
            }
        }
        return true
    }

    /// By their arguments, which name the data folder. A recorded process number could belong to anyone by now.
    nonisolated static func find(_ root: URL) -> [pid_t] {
        processes().filter { id in
            guard let arguments = arguments(id) else { return false }
            func follows(_ option: String, _ value: String) -> Bool { zip(arguments, arguments.dropFirst()).contains { $0 == option && $1 == value } }
            return follows("-jar", root.path + "/app/ani-rss.jar") || follows("-g", root.path + "/transmission") || follows(name, root.path)
        }
    }

    /// All of this user's, except this one.
    private nonisolated static func processes() -> [pid_t] {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&query, 4, nil, &size, nil, 0) == 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = list.count * stride
        guard sysctl(&query, 4, &list, &size, nil, 0) == 0 else { return [] }
        return list.prefix(size / stride).map(\.kp_proc.p_pid).filter { $0 > 0 && $0 != getpid() }
    }

    private nonisolated static func arguments(_ id: pid_t) -> [String]? {
        var query = [CTL_KERN, KERN_PROCARGS2, id]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        // The count, the path of the program, zeros, then the arguments, each ended by a zero.
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        let rest = bytes[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        return rest.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false).prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }

    // MARK: Ports

    /// Does this process answer at 127.0.0.1 on that port? Nobody else can then: an exact address is given out once.
    nonisolated static func listens(_ id: pid_t, on port: Int) -> Bool {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let size = Int(proc_pidinfo(id, PROC_PIDLISTFDS, 0, nil, 0))
        guard size > 0 else { return false }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: size / stride + 32)
        let filled = Int(proc_pidinfo(id, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride)))
        return files.prefix(max(filled, 0) / stride).contains { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return false }
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(id, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size, Int(info.psi.soi_kind) == Int(SOCKINFO_TCP) else { return false }
            let connection = info.psi.soi_proto.pri_tcp
            guard connection.tcpsi_state == TSI_S_LISTEN,
                  Int(UInt16(truncatingIfNeeded: connection.tcpsi_ini.insi_lport).byteSwapped) == port else { return false }
            // At the end, also when an IPv6 socket holds it.
            return withUnsafeBytes(of: connection.tcpsi_ini.insi_laddr) { $0.suffix(4).elementsEqual([127, 0, 0, 1]) }
        }
    }

    /// Keeps the numbers that are free and replaces the others. The downloader would start with a taken one and then
    /// never get anything.
    nonisolated static func choosePorts(_ record: inout AniRssRecord) {
        var used: Set<Int> = []
        func choose(_ port: Int, isPeer: Bool) -> Int {
            var port = port
            while !(49152...65535).contains(port) || used.contains(port) || !isFree(port, isPeer: isPeer) { port = Int.random(in: 49152...65535) }
            used.insert(port)
            return port
        }
        record.port = choose(record.port, isPeer: false)
        record.controlPort = choose(record.controlPort, isPeer: false)
        record.peerPort = choose(record.peerPort, isPeer: true)
    }

    /// `isPeer`: on every network and for both protocols. The others are only ever asked from this Mac, but a program
    /// that listens everywhere is asked there as well.
    nonisolated static func isFree(_ port: Int, isPeer: Bool) -> Bool {
        func binds(_ family: Int32, _ type: Int32, _ address: in_addr_t = INADDR_ANY) -> Bool {
            let descriptor = socket(family, type, 0)
            guard descriptor >= 0 else { return false }
            defer { close(descriptor) }
            var on: Int32 = 1
            // As both programs do. Without it a port counts as taken for a while after it was closed.
            if type == SOCK_STREAM { setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size)) }
            func bind(_ address: UnsafeRawPointer, _ size: Int) -> Bool {
                Darwin.bind(descriptor, address.assumingMemoryBound(to: sockaddr.self), socklen_t(size)) == 0
            }
            if family == AF_INET {
                var own = sockaddr_in()
                own.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                own.sin_family = sa_family_t(AF_INET)
                own.sin_port = in_port_t(port).bigEndian
                own.sin_addr.s_addr = address.bigEndian
                return bind(&own, MemoryLayout<sockaddr_in>.size)
            }
            setsockopt(descriptor, IPPROTO_IPV6, IPV6_V6ONLY, &on, socklen_t(MemoryLayout<Int32>.size))
            var own = sockaddr_in6()
            own.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            own.sin6_family = sa_family_t(AF_INET6)
            own.sin6_port = in_port_t(port).bigEndian
            own.sin6_addr = in6addr_any
            return bind(&own, MemoryLayout<sockaddr_in6>.size)
        }
        guard binds(AF_INET, SOCK_STREAM, 0x7F00_0001), binds(AF_INET, SOCK_STREAM), binds(AF_INET6, SOCK_STREAM) else { return false }
        return !isPeer || (binds(AF_INET, SOCK_DGRAM) && binds(AF_INET6, SOCK_DGRAM))
    }
}
#endif
