import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Tokens and passwords as 0600 files under `credentials/` (v1 layout: file name = `tokenRef`). Values never leave
/// this type except to the client or server editor that needs them.
public enum Credentials {
    public static func read(_ ref: String) -> String? {
        guard let data = try? Data(contentsOf: url(ref)) else { return nil }
        let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// Writes `token` to a temporary file created with `0600` permissions before atomically moving it into place.
    public static func write(_ ref: String, _ token: String) throws {
        let dest = url(ref)
        let dir = dest.deletingLastPathComponent()
        ArohaPaths.ensure(dir, mode: 0o700)
        let tmp = dir.appendingPathComponent(".tmp_\(UUID().uuidString)")
        let fd = posixOpen(tmp.path)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        let bytes = Array(token.utf8)
        var writeErr: Int32 = 0
        if !bytes.isEmpty {
            bytes.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var offset = 0
                while offset < raw.count {
                    let n = posixWrite(fd, base.advanced(by: offset), raw.count - offset)
                    if n < 0 {
                        if errno == EINTR { continue }
                        writeErr = errno
                        break
                    }
                    offset += n
                }
            }
        }
        _ = posixClose(fd)
        if writeErr != 0 {
            _ = posixUnlink(tmp.path)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(writeErr))
        }
        if posixRename(tmp.path, dest.path) != 0 {
            let err = errno
            _ = posixUnlink(tmp.path)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
    }

    public static func delete(_ ref: String) { try? FileManager.default.removeItem(at: url(ref)) }

    /// Saved login password for an account (`pw_<accountId>`, 0600). Preserves spaces verbatim.
    public static func savePassword(_ password: String, for accountId: String) {
        guard !password.isEmpty else { deletePassword(for: accountId); return }
        try? write("pw_\(accountId)", password)
    }

    public static func password(for accountId: String) -> String? {
        guard let data = try? Data(contentsOf: url("pw_\(accountId)")) else { return nil }
        let s = String(decoding: data, as: UTF8.self)
        return s.isEmpty ? nil : s
    }

    public static func deletePassword(for accountId: String) {
        delete("pw_\(accountId)")
    }

    /// v1 fallback: when `tokenRef` is absent, scan `credentials/` for a token file matching prefix `accountId`.
    public static func readByPrefix(_ accountId: String) -> String? {
        let prefix = safeFileName(accountId)
        guard !prefix.isEmpty, prefix != "_empty",
              let files = try? FileManager.default.contentsOfDirectory(at: ArohaPaths.credentials, includingPropertiesForKeys: nil) else {
            return nil
        }
        let candidates = files
            .filter {
                let name = $0.lastPathComponent
                return !name.hasPrefix(".") && !name.hasPrefix("pw_") && !name.hasPrefix("secret_")
                    && (name == prefix || name.hasPrefix(prefix + "_") || name.hasPrefix(prefix))
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in candidates {
            if let data = try? Data(contentsOf: file) {
                let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { return s }
            }
        }
        return nil
    }

    /// A secret for a plugin or service (e.g. "bangumi"), stored the same way.
    public static func secret(_ name: String) -> String? { read("secret_\(name)") }
    public static func setSecret(_ name: String, _ value: String?) {
        if let value { try? write("secret_\(name)", value) } else { delete("secret_\(name)") }
    }

    static func safeFileName(_ ref: String) -> String {
        // v1 wrote refs like "<serverId>#<suffix>" to files named "<serverId>_<suffix>".
        if ref.trimmingCharacters(in: CharacterSet(charactersIn: ".")).isEmpty { return "_empty" }
        var safe = ref
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "#", with: "_")
            .replacingOccurrences(of: "\0", with: "")
        while safe.contains("..") {
            safe = safe.replacingOccurrences(of: "..", with: "_")
        }
        while safe.hasPrefix(".") {
            safe.removeFirst()
        }
        return safe.isEmpty ? "_empty" : safe
    }

    private static func url(_ ref: String) -> URL {
        ArohaPaths.credentials.appendingPathComponent(safeFileName(ref))
    }

    private static func posixOpen(_ path: String) -> Int32 {
        #if canImport(Darwin)
        Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
        #else
        Glibc.open(path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
        #endif
    }

    private static func posixWrite(_ fd: Int32, _ buf: UnsafeRawPointer, _ count: Int) -> Int {
        #if canImport(Darwin)
        Darwin.write(fd, buf, count)
        #else
        Glibc.write(fd, buf, count)
        #endif
    }

    private static func posixClose(_ fd: Int32) -> Int32 {
        #if canImport(Darwin)
        Darwin.close(fd)
        #else
        Glibc.close(fd)
        #endif
    }

    private static func posixUnlink(_ path: String) -> Int32 {
        #if canImport(Darwin)
        Darwin.unlink(path)
        #else
        Glibc.unlink(path)
        #endif
    }

    private static func posixRename(_ from: String, _ to: String) -> Int32 {
        #if canImport(Darwin)
        Darwin.rename(from, to)
        #else
        Glibc.rename(from, to)
        #endif
    }
}
