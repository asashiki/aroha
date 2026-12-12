import Foundation

/// Exports and imports app settings (all `SettingKey` entries in UserDefaults) plus optional non-secret server
/// metadata (never tokens or passwords).
@MainActor
public enum SettingsBackup {
    public struct Summary: Sendable, Equatable {
        public var settingsCount: Int
        public var serversImported: Int
        public init(settingsCount: Int, serversImported: Int) {
            self.settingsCount = settingsCount
            self.serversImported = serversImported
        }
    }

    private struct Payload: Codable {
        var version: Int
        var exportedAt: String
        var settings: [String: Value]
        var servers: [ServerAccount]?
    }

    private enum Value: Codable, Equatable {
        case bool(Bool)
        case int(Int)
        case double(Double)
        case string(String)

        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let b = try? c.decode(Bool.self) {
                self = .bool(b)
            } else if let i = try? c.decode(Int.self) {
                self = .int(i)
            } else if let d = try? c.decode(Double.self) {
                self = .double(d)
            } else if let s = try? c.decode(String.self) {
                self = .string(s)
            } else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported backup setting value")
            }
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .bool(let b): try c.encode(b)
            case .int(let i): try c.encode(i)
            case .double(let d): try c.encode(d)
            case .string(let s): try c.encode(s)
            }
        }

        var defaultsObject: Any {
            switch self {
            case .bool(let b): return b
            case .int(let i): return i
            case .double(let d): return d
            case .string(let s): return s
            }
        }
    }

    public static func exportJSON(includeServers: Bool) throws -> Data {
        try exportJSON(includeServers: includeServers, defaults: Settings.defaults, accounts: ServerManager.shared.accounts)
    }

    public static func importJSON(_ data: Data) throws -> Summary {
        try importJSON(
            data,
            defaults: Settings.defaults,
            existingAccounts: ServerManager.shared.accounts,
            upsertAccount: { ServerManager.shared.add($0) }
        )
    }

    static func exportJSON(includeServers: Bool, defaults: UserDefaults, accounts: [ServerAccount]) throws -> Data {
        var settingsMap: [String: Value] = [:]
        for key in SettingKey.allCases {
            guard let raw = defaults.object(forKey: key.rawValue) else { continue }
            if let s = raw as? String {
                settingsMap[key.rawValue] = .string(s)
            } else if let n = raw as? NSNumber {
                if CFGetTypeID(n) == CFBooleanGetTypeID() {
                    settingsMap[key.rawValue] = .bool(n.boolValue)
                } else {
                    let objType = String(cString: n.objCType)
                    if objType == "d" || objType == "f" {
                        settingsMap[key.rawValue] = .double(n.doubleValue)
                    } else {
                        settingsMap[key.rawValue] = .int(n.intValue)
                    }
                }
            }
        }

        let sanitizedServers: [ServerAccount]? = includeServers
            ? accounts.map { a in
                // Never export credential references or secrets.
                ServerAccount(id: a.id, kind: a.kind, name: a.name, url: a.url, userId: a.userId,
                              userName: a.userName, tokenRef: nil, displayName: a.displayName)
            }
            : nil

        let payload = Payload(
            version: 1,
            exportedAt: ServerDates.iso(Date()),
            settings: settingsMap,
            servers: sanitizedServers
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(payload)
    }

    static func importJSON(
        _ data: Data,
        defaults: UserDefaults,
        existingAccounts: [ServerAccount],
        upsertAccount: (ServerAccount) -> Void
    ) throws -> Summary {
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw MediaServerError.decoding("无法解析备份文件：\(error.localizedDescription)")
        }

        var settingsCount = 0
        for (rawKey, val) in payload.settings {
            guard SettingKey(rawValue: rawKey) != nil else { continue }
            defaults.set(val.defaultsObject, forKey: rawKey)
            settingsCount += 1
        }

        var serversImported = 0
        if let servers = payload.servers {
            let existingById = Dictionary(uniqueKeysWithValues: existingAccounts.map { ($0.id, $0) })
            for server in servers {
                var merged = server
                // Preserve any existing local credential reference so re-importing metadata never logs the user out.
                merged.tokenRef = existingById[server.id]?.tokenRef
                upsertAccount(merged)
                serversImported += 1
            }
        }

        return Summary(settingsCount: settingsCount, serversImported: serversImported)
    }
}
