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

    public init() {}

    /// Registered by each client implementation (see `ServerKinds.registerAll`).
    public func register(kind: ServerKind, authenticator: any MediaServerAuthenticator,
                         factory: @escaping @Sendable (ServerAccount, String) -> any MediaServerClient) {
        factories[kind] = factory
        authenticators[kind] = authenticator
    }

    public func load() {
        guard let data = try? Data(contentsOf: file),
              let list = try? JSONDecoder().decode([ServerAccount].self, from: data) else { return }
        accounts = list
        clients = [:]
    }

    public func client(_ serverId: String) -> (any MediaServerClient)? {
        if let c = clients[serverId] { return c }
        guard let account = accounts.first(where: { $0.id == serverId }),
              let factory = factories[account.kind],
              let token = Credentials.read(account.tokenRef ?? "\(account.id)_") else { return nil }
        let c = factory(account, token)
        clients[serverId] = c
        return c
    }

    public var allClients: [any MediaServerClient] { accounts.compactMap { client($0.id) } }

    public func signIn(kind: ServerKind, url: String, user: String, password: String) async throws -> ServerAccount {
        guard let auth = authenticators[kind] else { throw MediaServerError.unsupported(kind.displayName) }
        var (account, token) = try await auth.signIn(url: url, user: user, password: password)
        let ref = account.tokenRef ?? "\(account.id)_\(UUID().uuidString.prefix(8))"
        account.tokenRef = ref
        try Credentials.write(ref, token)
        add(account)
        return account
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
        accounts.removeAll { $0.id == serverId }
        clients[serverId] = nil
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
