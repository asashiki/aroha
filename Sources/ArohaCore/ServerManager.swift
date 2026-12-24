import Foundation
import Observation

/// Signed-in servers and their clients. The one place the UI asks "which servers / which client".
/// Persists to `servers.json` (v1 compatible) + `Credentials`.
@MainActor @Observable
public final class ServerManager {
    public static let shared = ServerManager()

    public private(set) var accounts: [ServerAccount] = []
    /// Server ids whose last request failed to connect (UI shows them dimmed).
    public var unreachable: Set<String> = []

    @ObservationIgnored private var clients: [String: any MediaServerClient] = [:]
    @ObservationIgnored private var factories: [ServerKind: @Sendable (ServerAccount, String) -> any MediaServerClient] = [:]
    @ObservationIgnored private var authenticators: [ServerKind: any MediaServerAuthenticator] = [:]

    private var file: URL { ArohaPaths.appSupport.appendingPathComponent("servers.json") }

    @ObservationIgnored private let downloads: @MainActor () -> any MediaServerClient

    /// `downloads`: the source without a server, another one in a test.
    public init(downloads: @escaping @MainActor () -> any MediaServerClient = { LocalShows.shared }) { self.downloads = downloads }

    /// Registered by each client implementation (see `ServerKinds.registerAll`).
    public func register(kind: ServerKind, authenticator: any MediaServerAuthenticator,
                         factory: @escaping @Sendable (ServerAccount, String) -> any MediaServerClient) {
        factories[kind] = factory
        authenticators[kind] = authenticator
    }

    public func load() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let data = try Data(contentsOf: file)
            let list = try JSONDecoder().decode([ServerAccount].self, from: data)
            accounts = list
            clients = [:]
        } catch {
            Log.error("servers", "failed to decode servers.json: \(error.localizedDescription)")
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = file.deletingLastPathComponent().appendingPathComponent("servers.corrupt.\(stamp).json")
            if !FileManager.default.fileExists(atPath: backup.path) {
                try? FileManager.default.copyItem(at: file, to: backup)
                Log.warn("servers", "preserved unreadable servers.json as \(backup.lastPathComponent)")
            }
        }
    }

    /// Also answers for `LocalShows`, which isn't an account and so appears in no list.
    public func client(_ serverId: String) -> (any MediaServerClient)? {
        if serverId == LocalShows.serverId { return downloads() }
        if let c = clients[serverId] { return c }
        guard let account = accounts.first(where: { $0.id == serverId }),
              let factory = factories[account.kind] else { return nil }
        let token: String?
        if let ref = account.tokenRef {
            token = Credentials.read(ref) ?? Credentials.readByPrefix(account.id)
        } else {
            token = Credentials.read("\(account.id)_") ?? Credentials.readByPrefix(account.id)
        }
        guard let token else { return nil }
        let c = factory(account, token)
        clients[serverId] = c
        return c
    }

    public var allClients: [any MediaServerClient] { accounts.compactMap { client($0.id) } }

    public func signIn(kind: ServerKind, url: String, user: String, password: String, displayName: String? = nil) async throws -> ServerAccount {
        guard let auth = authenticators[kind] else { throw MediaServerError.unsupported(kind.displayName) }
        var (account, token) = try await auth.signIn(url: url, user: user, password: password)
        let trimmedDisplay = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedDisplay, !trimmedDisplay.isEmpty { account.displayName = trimmedDisplay }
        let ref = account.tokenRef ?? "\(account.id)_\(UUID().uuidString.prefix(8))"
        account.tokenRef = ref
        try Credentials.write(ref, token)
        if !password.isEmpty { Credentials.savePassword(password, for: account.id) }
        add(account)
        return account
    }

    /// Updates a server's alias, URL, username, or saved password, optionally re-authenticating in place without
    /// deleting the server or losing its caches/preferences.
    public func updateAccount(_ id: String, displayName: String?, url: String?, userName: String?, password: String?, reauthenticate: Bool) async throws {
        guard let idx = accounts.firstIndex(where: { $0.id == id }) else { throw MediaServerError.notSignedIn }
        var updated = accounts[idx]

        let trimmedDisplay = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.displayName = (trimmedDisplay?.isEmpty == false) ? trimmedDisplay : nil

        if let url {
            let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedURL.isEmpty {
                updated.url = try HTTPTransport.normalize(trimmedURL)
            }
        }

        if let userName {
            let trimmedUser = userName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedUser.isEmpty {
                updated.userName = trimmedUser
            }
        }

        if reauthenticate {
            guard let auth = authenticators[updated.kind] else { throw MediaServerError.unsupported(updated.kind.displayName) }
            let targetUser = updated.userName ?? ""
            let targetPassword: String
            if let password, !password.isEmpty {
                targetPassword = password
            } else {
                targetPassword = Credentials.password(for: id) ?? ""
            }
            let (authed, token) = try await auth.signIn(url: updated.url, user: targetUser, password: targetPassword)
            updated.name = authed.name
            updated.url = authed.url
            updated.userId = authed.userId
            updated.userName = authed.userName ?? updated.userName
            let ref = updated.tokenRef ?? "\(updated.id)_\(UUID().uuidString.prefix(8))"
            updated.tokenRef = ref
            try Credentials.write(ref, token)
            if !targetPassword.isEmpty {
                Credentials.savePassword(targetPassword, for: updated.id)
            }
        } else if let password {
            if password.isEmpty {
                Credentials.deletePassword(for: updated.id)
            } else {
                Credentials.savePassword(password, for: updated.id)
            }
        }

        guard let currentIdx = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[currentIdx] = updated
        clients[id] = nil
        unreachable.remove(id)
        save()
    }

    /// Adds an account whose token is already stored (Plex PIN flow, imports).
    public func add(_ account: ServerAccount) {
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        clients[account.id] = nil
        save()
    }

    public func remove(_ serverId: String) {
        if let a = accounts.first(where: { $0.id == serverId }), let ref = a.tokenRef { Credentials.delete(ref) }
        Credentials.deletePassword(for: serverId)
        accounts.removeAll { $0.id == serverId }
        clients[serverId] = nil
        unreachable.remove(serverId)
        save()
    }

    public func move(fromOffsets: IndexSet, toOffset: Int) {
        let moving = fromOffsets.map { accounts[$0] }
        var rest = accounts.enumerated().filter { !fromOffsets.contains($0.offset) }.map(\.element)
        let insertAt = toOffset - fromOffsets.filter { $0 < toOffset }.count
        rest.insert(contentsOf: moving, at: max(0, min(insertAt, rest.count)))
        accounts = rest
        save()
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(accounts) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
