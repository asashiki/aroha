import Foundation
import os
@testable import ArohaCore
import ArohaDesign
import ArohaPlayer
@testable import ArohaPluginSDK

// What run.sh hands to every phase.
let environment = ProcessInfo.processInfo.environment
let work = environment["E2E_WORK"]!
let fixtureBase = environment["E2E_FIXTURE"]!
let fixturePort = URL(string: fixtureBase)!.port!
let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardized
let moduleId = "aroha.anirss"
/// The steps to check; run.sh adds what they build on.
let wanted = Set(environment["E2E_STEPS"]!.split(separator: " ").compactMap { Int($0) })

struct Stop: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

/// One line per check, on screen and in results.txt (which survives a killed phase).
@MainActor func expect(_ step: Int, _ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    say("\(ok ? "ok  " : "FAIL") step \(step): \(name)\(ok ? "" : ": \(detail())")")
}

/// A check without which the phase can't go on.
@MainActor func require(_ step: Int, _ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") throws {
    let detail = ok ? "" : detail()
    expect(step, name, ok, detail)
    if !ok { throw Stop(name) }
}

@MainActor func say(_ line: String) {
    print(line)
    fflush(nil)
    guard let handle = FileHandle(forWritingAtPath: work + "/results.txt") else { return }
    handle.seekToEndOfFile()
    handle.write(Data((line + "\n").utf8))
    try? handle.close()
}

/// Polls until `done`, or fails after `seconds`.
@MainActor func until(_ seconds: Double, every ms: Int = 100, _ done: () async -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < end {
        if await done() { return true }
        try? await Task.sleep(for: .milliseconds(ms))
    }
    return await done()
}

@MainActor func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

// MARK: Room on the disk

/// Why nothing more may be written, or nil. Nothing is ever cleared away, so this is asked before each step.
func noRoom() -> String? {
    let free = ((try? FileManager.default.attributesOfFileSystem(forPath: work))?[.systemFreeSize] as? Int64 ?? 0) >> 20
    if free < 10_240 { return "only \(free) MiB are free on the disk, 10240 are asked for" }
    let du = Process()
    du.executableURL = URL(fileURLWithPath: "/usr/bin/du")
    let options: [String] = ["-smc"]
    du.arguments = options + environment["E2E_FOLDERS"]!.split(separator: " ").map(String.init)
    let pipe = Pipe()
    du.standardOutput = pipe
    du.standardError = FileHandle.nullDevice
    guard (try? du.run()) != nil else { return "du does not run" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    du.waitUntilExit()
    let total = String(decoding: data, as: UTF8.self).split(separator: "\n").last?.split(separator: "\t").first.flatMap { Int($0) }
    guard let total, let limit = Int(environment["E2E_LIMIT_MB"]!) else { return "the size of the folders is unknown" }
    return total <= limit ? nil : "the test folders hold \(total) MiB, the limit is \(limit)"
}

// MARK: Fixture

func control(_ path: String, post: Bool = false) async throws -> Any {
    var request = URLRequest(url: URL(string: "\(fixtureBase)/control/\(path)")!, timeoutInterval: 60)
    request.httpMethod = post ? "POST" : "GET"
    let (data, _) = try await URLSession.shared.data(for: request)
    return try JSONSerialization.jsonObject(with: data)
}

func setRate(_ bytes: Int) async throws { _ = try await control("rate?bytes=\(bytes)", post: true) }

struct Release { var subject: String; var group: String; var episode: Int; var name: String; var hash: String; var sha256: String }

func releases(_ subject: Int) async throws -> [Release] {
    let state = try await control("state") as! [String: Any]
    let show = (state["shows"] as! [[String: Any]]).first { $0["id"] as? String == String(subject) }!
    return (show["releases"] as! [[String: Any]]).map {
        Release(subject: $0["subject"] as! String, group: $0["group"] as! String, episode: $0["episode"] as! Int,
                name: $0["name"] as! String, hash: $0["hash"] as! String, sha256: $0["sha256"] as! String)
    }
}

/// The module's own requests. Nothing leaves the Mac: the sites it may reach are answered from the fixture.
final class Bridge: URLProtocol {
    static let refused = OSAllocatedUnfairLock(initialState: [String]())
    private var forwarding: URLSessionDataTask?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!, host = url.host ?? ""
        if url.absoluteString == "https://aroha.win/data/schedule.json" { return answer(200, schedule(), "application/json") }
        let path: String? = switch host {
        case "api.bgm.tv": url.path
        case "lain.bgm.tv": "/cover.png"
        default: nil
        }
        guard let path else {
            Self.refused.withLock { $0.append(url.absoluteString) }
            return answer(404, Data(), "text/plain")
        }
        var parts = URLComponents(string: fixtureBase)!
        parts.path = path
        parts.percentEncodedQuery = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery
        var forwarded = URLRequest(url: parts.url!)
        forwarded.httpMethod = request.httpMethod
        nonisolated(unsafe) let owner = self
        forwarding = URLSession.shared.dataTask(with: forwarded) { data, response, error in
            guard let http = response as? HTTPURLResponse, let data else {
                owner.client?.urlProtocol(owner, didFailWithError: error ?? URLError(.badServerResponse))
                return
            }
            owner.answer(http.statusCode, data, http.value(forHTTPHeaderField: "Content-Type") ?? "")
        }
        forwarding?.resume()
    }

    private func answer(_ status: Int, _ body: Data, _ type: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() { forwarding?.cancel() }
}

/// The made-up shows, all airing now.
let shows: [(id: Int, title: String)] = [
    (900001, "星屑邮差"), (900002, "避雨研究社"), (900003, "潮汐图书馆 第二季"), (900004, "灯塔看守的假日"), (900005, "无名之星"),
    (900006, "潮汐图书馆 第二季 下半"), (900007, "零号信箱"), (900008, "三夜灯会"), (900009, "雨天的备用钥匙"), (900010, "屋顶观测站"),
]

private func schedule() -> Data {
    let now = ISO8601DateFormatter().string(from: Calendar.current.startOfDay(for: .now).addingTimeInterval(12 * 3600))
    let list: [[String: Any]] = shows.enumerated().map { index, show in
        ["id": show.id, "title": show.title, "image": "https://lain.bgm.tv/\(show.id).png", "region": "ja", "watchers": 1000 - index,
         "eps": show.id == 900008 ? 3 : 12, "airings": [["at": now, "episode": 2]]]
    }
    return try! JSONSerialization.data(withJSONObject: ["schema": 1, "shows": list])
}

// MARK: Processes

struct Running { var pid: Int32; var command: String }

func processes() -> [Running] {
    let ps = Process()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-axww", "-o", "pid=,command="]
    let pipe = Pipe()
    ps.standardOutput = pipe
    try! ps.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    ps.waitUntilExit()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
        let fields = line.drop { $0 == " " }.split(separator: " ", maxSplits: 1)
        guard fields.count == 2, let pid = Int32(fields[0]) else { return nil }
        return Running(pid: pid, command: String(fields[1]))
    }
}

func listeners(of pid: Int32) -> [Int] {
    let lsof = Process()
    lsof.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    lsof.arguments = ["-nP", "-a", "-p", String(pid), "-iTCP", "-sTCP:LISTEN", "-Fn"]
    let pipe = Pipe()
    lsof.standardOutput = pipe
    try! lsof.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    lsof.waitUntilExit()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").filter { $0.hasPrefix("n") }
        .compactMap { Int($0.split(separator: ":").last!) }.sorted()
}

/// Files a process has open for writing.
func written(by pid: Int32) -> [String] {
    let lsof = Process()
    lsof.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    lsof.arguments = ["-nP", "-p", String(pid), "-Fatn"]
    let pipe = Pipe()
    lsof.standardOutput = pipe
    try! lsof.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    lsof.waitUntilExit()
    var paths: [String] = [], writes = false, isFile = false
    for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
        switch line.first {
        case "f": (writes, isFile) = (false, false)
        case "a": writes = line.dropFirst() == "w" || line.dropFirst() == "u"
        case "t": isFile = line.dropFirst() == "REG"
        case "n": if writes && isFile { paths.append(String(line.dropFirst())) }
        default: break
        }
    }
    return paths
}
