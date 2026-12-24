import Darwin
import Foundation
import SQLite3

/// A small private database (0600, no symlinks, WAL). Not thread-safe: the owner serialises access.
final class SQLiteFile {
    enum Failure: LocalizedError {
        case sqlite(Int32), version(Int)

        var errorDescription: String? {
            switch self {
            case .sqlite(let code): "本机记录读写失败（\(code)）"
            case .version: "本机记录是更新版本的 Aroha 存的，请先更新 Aroha"
            }
        }
    }
    enum Value { case text(String), number(Double), null }

    private let db: OpaquePointer

    /// `create` runs in one transaction on a new file. A file of any other version is left untouched.
    init(_ url: URL, version: Int, create: (SQLiteFile) throws -> Void) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // macOS aliases /var and /tmp. Resolve only the directory and reject a symlink at the file.
        guard let directory = realpath(url.deletingLastPathComponent().path, nil) else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        defer { free(directory) }
        let path = String(cString: directory) + "/" + url.lastPathComponent
        try Self.makePrivate(path)
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW, nil)
        guard status == SQLITE_OK, let handle else { sqlite3_close_v2(handle); throw Failure.sqlite(status) }
        db = handle
        sqlite3_busy_timeout(db, 2500)
        try run("PRAGMA foreign_keys = ON")
        var found = 0
        try run("PRAGMA user_version") { found = Int(sqlite3_column_int($0, 0)) }
        guard found == 0 || found == version else { throw Failure.version(found) }
        try run("PRAGMA journal_mode = WAL")
        try run("PRAGMA synchronous = FULL")
        if found == 0 {
            try transaction {
                try create(self)
                try run("PRAGMA user_version = \(version)")
            }
        }
    }

    deinit { sqlite3_close_v2(db) }

    /// Creates the file when missing; either way it ends up readable by this user only.
    private static func makePrivate(_ path: String) throws {
        let descriptor = Darwin.open(path, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if descriptor >= 0 {
            Darwin.close(descriptor)
        } else if errno != EEXIST {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        guard fchmodat(AT_FDCWD, path, 0o600, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }

    /// A complete private copy at `url`, or nothing. SQLite only writes to a path that doesn't exist yet, and makes it
    /// readable by others, so it is written inside a private directory first. Throws when `url` exists.
    func backup(to url: URL) throws {
        let folder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        // The copy is opened like the database itself: a symlink anywhere in its path is refused.
        guard let directory = realpath(folder.path, nil) else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { free(directory) }
        let copy = String(cString: directory) + "/" + url.lastPathComponent
        try run("VACUUM INTO ?", [.text(copy)])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy)
        try FileManager.default.moveItem(atPath: copy, toPath: url.path)
    }

    func transaction(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do { try work(); try run("COMMIT") }
        catch { try? run("ROLLBACK"); throw error }
    }

    func run(_ sql: String, _ values: [Value] = [], row: (OpaquePointer) throws -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard rc == SQLITE_OK, let statement else { throw Failure.sqlite(rc) }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let code: Int32 = switch value {
            case .text(let text): sqlite3_bind_text(statement, index, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .number(let number): sqlite3_bind_double(statement, index, number)
            case .null: sqlite3_bind_null(statement, index)
            }
            guard code == SQLITE_OK else { throw Failure.sqlite(code) }
        }
        while true {
            let result = sqlite3_step(statement)
            switch result {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw Failure.sqlite(result)
            }
        }
    }
}

extension OpaquePointer {
    /// Column readers for the row a `SQLiteFile.run` callback is given.
    func text(_ column: Int32) -> String? { sqlite3_column_text(self, column).map { String(cString: $0) } }
    func number(_ column: Int32) -> Double { sqlite3_column_double(self, column) }
    func int(_ column: Int32) -> Int? {
        sqlite3_column_type(self, column) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(self, column))
    }
    func date(_ column: Int32) -> Date? {
        sqlite3_column_type(self, column) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: number(column))
    }
}
