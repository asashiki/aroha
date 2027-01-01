import Foundation
@preconcurrency import JavaScriptCore
import Observation
import ArohaCore
import ArohaPlayer

/// `aroha.service`, the program behind a module with `service` in its manifest, and `aroha.library.watched`.
///
/// The script never learns the program's address or key. What it sends is checked here and in `AniRssService.call`.
extension ScriptPlugin {
    /// Why this module can't use it.
    var noService: String {
        manifest.service == nil ? "manifest.json 里没有 \"service\": \"ani-rss\"，用不了 aroha.service" : "只有从「发现」里安装的官方模块能用 aroha.service"
    }
    private static let maxBody = 1 << 20

    #if os(macOS)
    private var service: AniRssService? { usesService && jsContext != nil ? context?.host.service : nil }
    #endif

    func installService(_ def: (String, Any) -> Void) {
        #if os(macOS)
        let status: @convention(block) () -> String? = { [weak self] in
            MainActor.assumeIsolated { self?.service.map { Self.string(Self.object($0.status)) } }
        }
        def("serviceStatus", status)

        let call: @convention(block) (JSValue, JSValue, JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] name, query, body, timeout, resolve, reject in
            MainActor.assumeIsolated {
                let name = Self.text(name) ?? "", query = Self.json(Self.text(query)) as? [[String]] ?? []
                let body = Self.text(body).map { Data($0.utf8) }
                let timeout = Self.number(timeout).flatMap { $0.isFinite ? $0 : nil }
                self?.ask(resolve, reject) { plugin, service in
                    guard body?.count ?? 0 <= Self.maxBody else { throw ScriptLibrary.Failure("内容超过 1 MB") }
                    if service.status.own { try plugin.checkAddresses(name, body) }
                    let data = try await service.call(name, query: Dictionary(query.filter { $0.count == 2 }.map { ($0[0], $0[1]) }) { $1 },
                                                      body: body, timeout: timeout)
                    return data.isEmpty ? "null" : String(decoding: data, as: UTF8.self)
                }
            }
        }
        def("serviceCall", call)

        let files: @convention(block) (JSValue, JSValue) -> Void = { [weak self] resolve, reject in
            MainActor.assumeIsolated {
                self?.ask(resolve, reject) { _, service in
                    // The user's own ani-rss keeps its files where Aroha doesn't look.
                    guard service.status.own else { return "[]" }
                    let list = try await Task.detached(priority: .userInitiated) { try LocalShows.shared.files() }.value
                    return Self.string(list.map { file in
                        ["path": file.path, "size": file.size, "date": Int64(file.date.timeIntervalSince1970 * 1000)] as [String: Any]
                    })
                }
            }
        }
        def("serviceFiles", files)

        let act: @convention(block) (JSValue) -> Void = { [weak self] name in
            MainActor.assumeIsolated { self?.act(Self.text(name) ?? "") }
        }
        def("serviceAct", act)

        let play: @convention(block) (JSValue) -> Void = { [weak self] file in
            MainActor.assumeIsolated { self?.play(Self.json(Self.text(file)) as? [String: Any] ?? [:]) }
        }
        def("servicePlay", play)
        #else
        let status: @convention(block) () -> String? = { nil }
        def("serviceStatus", status)
        let call: @convention(block) (JSValue, JSValue, JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] _, _, _, _, _, reject in
            MainActor.assumeIsolated { if let self { self.call(reject, [self.noService]) } }
        }
        def("serviceCall", call)
        let files: @convention(block) (JSValue, JSValue) -> Void = { [weak self] _, reject in
            MainActor.assumeIsolated { if let self { self.call(reject, [self.noService]) } }
        }
        def("serviceFiles", files)
        let refuse: @convention(block) (JSValue) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.refuse(self.noService) } }
        }
        def("serviceAct", refuse)
        def("servicePlay", refuse)
        #endif

        let watched: @convention(block) (JSValue, JSValue, JSValue) -> Void = { [weak self] subjects, resolve, reject in
            MainActor.assumeIsolated {
                let list = Self.json(Self.text(subjects)) as? [Any] ?? []
                self?.answer("history", "读不到看过哪些集", resolve, reject) { plugin in
                    // The rest of the rules are in `watched`.
                    let subjects = list.compactMap { Self.whole($0) }
                    guard subjects.count == list.count else { throw ScriptLibrary.Failure("watched 要一组 Bangumi 条目编号，最多 200 个") }
                    guard let host = plugin.context?.host else { throw CancellationError() }
                    let found = try await ScriptLibrary.watched(subjects, host)
                    return Self.string(Dictionary(subjects.map { (String($0), found[$0] ?? []) }) { first, _ in first })
                }
            }
        }
        def("watched", watched)
    }

    #if os(macOS)
    /// Calls the page functions again when the service has news. Ends with the script.
    func watchService(_ service: AniRssService) {
        let seen = service.status
        withObservationTracking { _ = service.status } onChange: { [weak self] in
            // This runs just before the change.
            Task { @MainActor in
                guard let self, self.service != nil else { return }
                if service.status != seen { self.pages.forEach { $0.serviceChanged() } }
                self.watchService(service)
            }
        }
    }

    // MARK: Asking

    private func ask(_ resolve: JSValue, _ reject: JSValue,
                     _ work: @escaping @MainActor (ScriptPlugin, AniRssService) async throws -> String) {
        guard let service else {
            call(reject, [noService])
            return
        }
        answer(resolve, reject) { plugin in
            do {
                return try await work(plugin, service)
            } catch {
                // Only what was written for the user. The words of a system error could name the address.
                throw ScriptLibrary.Failure(String(((error as? any LocalizedError)?.errorDescription ?? "暂时连不上下载番剧的程序").prefix(300)))
            }
        }
    }

    private static func object(_ s: AniRssService.Status) -> [String: Any] {
        var object: [String: Any] = ["state": s.state.rawValue, "own": s.own, "done": s.done, "total": s.total]
        object["message"] = s.message ?? NSNull() as Any
        object["notice"] = s.notice ?? NSNull() as Any
        return object
    }
    #endif

    private static func string(_ object: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    private static func whole(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }

    #if os(macOS)
    /// ani-rss requests these as they are, from this Mac. Without the check a script could use it to reach the local
    /// network, which `aroha.fetch` refuses.
    func checkAddresses(_ name: String, _ body: Data?) throws {
        guard let body else { return }
        // Nested too deep for this parser, but maybe not for theirs.
        guard let content = try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed) else { throw ScriptLibrary.Failure("内容写法不对") }
        guard let object = content as? [String: Any] else { return }
        var addresses = [object["url"], object["image"]]
        if let standby = object["standbyRssList"], !(standby is NSNull) {
            guard let list = standby as? [[String: Any]] else { throw ScriptLibrary.Failure("内容写法不对") }
            addresses += list.map { $0["url"] }
        }
        // These two take Bangumi's number. Any other source requests the id as an address, and a number is one too:
        // 3232235777 is 192.168.1.1.
        if name == "rssSource/groups" {
            let id = object["id"] as? String ?? "", source = object["source"] as? String
            let isNumber = !id.isEmpty && id.utf8.allSatisfy { (0x30...0x39).contains($0) }
            if !(isNumber && (source == "anibt" || source == "ag")), !isDeclared(id) { throw ScriptLibrary.Failure("地址不在 manifest.json 的 hosts 里") }
        }
        for case let address? in addresses where !(address is NSNull) && address as? String != "" {
            guard let text = address as? String, isDeclared(text) else { throw ScriptLibrary.Failure("地址不在 manifest.json 的 hosts 里") }
        }
    }

    /// By the text itself: Java may read an odd address differently than `URL` does.
    private func isDeclared(_ address: String) -> Bool {
        guard address.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && $0 != "\\" }) else { return false }
        return HostPolicy(manifest).sites.union(context?.host.feeds ?? []).contains { site in
            let port = site.port == (site.scheme == "https" ? 443 : 80) ? ["", ":\(site.port)"] : [":\(site.port)"]
            return port.map { "\(site.scheme)://\(site.host)\($0)" }.contains { start in
                address.hasPrefix(start) && [nil, "/", "?"].contains(address.dropFirst(start.count).first)
            }
        }
    }

    // MARK: Acting

    private func act(_ name: String) {
        guard let service else { return refuse(noService) }
        guard ["install", "connect", "restart", "openFolder"].contains(name), useClick("service.\(name)") else { return }
        switch name {
        case "install": service.install()
        case "connect": Task { await service.connect() }
        case "restart": service.restart()
        default: service.openFolder()
        }
    }

    private func play(_ file: [String: Any]) {
        guard let service else { return refuse(noService) }
        guard service.status.own, let path = file["path"] as? String, let title = file["title"] as? String,
              let subject = Self.whole(file["subject"]), subject > 0, let season = Self.whole(file["season"]), season > 0,
              let number = Self.whole(file["episode"]), number > 0 else {
            return refuse("service.play: needs path, subject, title, season and episode of a downloaded file")
        }
        guard useClick("service.play"), let host = context?.host else { return }
        opening?.cancel()
        opening = Task { [weak self] in
            do {
                // Reads the disk, which may be an external one that is asleep.
                let item = try await Task.detached(priority: .userInitiated) {
                    try LocalShows.shared.episode(path: path, subject: subject, title: title, season: season, number: number)
                }.value
                guard !Task.isCancelled, self?.jsContext != nil else { return }
                try await PlaybackLauncher.shared.play(item)
                PlayerModel.shared.bringForward()
            } catch {
                guard !Task.isCancelled else { return }
                host.toast = "无法播放：\(error.localizedDescription)"
            }
        }
    }
    #endif
}
