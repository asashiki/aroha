import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaPluginSDK

/// The code of the error an action ends with, nil when it works.
@MainActor func code(_ work: () async throws -> ActionValue) async -> String? {
    do { _ = try await work(); return nil } catch { return (error as? ActionError)?.code ?? "\(error)" }
}

extension SharedPlayerTests {
    @MainActor @Suite struct PlayerActionsTests {
        let table = PlayerActions.shared

        /// Something is open, paused at 100 s of 1400 s, without an engine.
        private func pretend() -> PlayerModel {
            TestFilms.rehearse()
            let model = PlayerModel.shared
            model.stop()
            model.request = PlaybackRequest(url: URL(string: "http://secret.invalid/film?api_key=abc")!, title: "Show")
            model.session.started = true
            model.phase = .paused
            model.duration = 1400
            model.position = 100
            return model
        }

        @Test func nothingOpenIsSaid() async {
            PlayerModel.shared.stop()
            for name in ["play", "pause", "toggle", "next", "previous", "close", "screenshot"] {
                #expect(await code { try await table.perform(name) } == "not_playing", "\(name)")
            }
            #expect(await code { try await table.perform("seek", ["position": .number(1)]) } == "not_playing")
        }

        @Test func wrongArgumentsNeverReachThePlayer() async {
            let model = pretend()
            defer { model.stop() }
            let wrong: [(String, [String: ActionValue])] = [
                ("seek", [:]), ("seek", ["position": .string("10")]), ("seek", ["position": .number(.nan)]),
                ("seek", ["position": .number(-1)]), ("seek", ["position": .number(1401)]), ("seek", ["position": .null]),
                ("skip", ["seconds": .number(.infinity)]), ("speed", ["value": .number(0)]), ("speed", ["value": .number(4.1)]),
                ("pause", ["now": .bool(true)]), ("screenshot", ["subtitles": .number(1)]),
                ("volume", [:]), ("volume", ["value": .number(50), "by": .number(5)]), ("volume", ["value": .number(151)]),
                ("track", ["kind": .string("video"), "id": .number(1)]), ("track", ["kind": .string("audio")]),
            ]
            for (name, arguments) in wrong {
                #expect(await code { try await table.perform(name, arguments) } == "invalid_argument", "\(name) \(arguments)")
            }
            #expect(model.position == 100 && model.speed == 1)
        }

        @Test func seekingWaitsForTheFilm() async {
            let model = pretend()
            defer { model.stop() }
            model.session.started = false
            model.phase = .loading
            #expect(await code { try await table.perform("seek", ["position": .number(5)]) } == "not_ready")
            // Nobody would keep it for the film: there is no engine yet.
            #expect(await code { try await table.perform("speed", ["value": .number(2)]) } == "not_ready")
            model.phase = .failed("")
            for name in ["play", "toggle"] { #expect(await code { try await table.perform(name) } == "playback_failed", "\(name)") }
            #expect(await code { try await table.perform("next") } == "no_next")
        }

        @Test func statusKeepsAddressesToItself() async throws {
            let model = pretend()
            defer { model.stop() }
            let status = try await table.perform("status")
            #expect(status["title"] == .string("Show") && status["position"] == .number(100) && status["paused"] == .bool(true))
            model.phase = .failed("http://secret.invalid/film?api_key=abc")
            let text = String(decoding: try JSONEncoder().encode(try await table.perform("status")), as: UTF8.self)
            #expect(!text.contains("secret") && !text.contains("api_key"))
        }

        @Test func valuesSurviveJSON() throws {
            let value = ActionValue.object(["a": .array([.null, .bool(true), .number(1), .number(1.5), .string("1")])])
            #expect(try JSONDecoder().decode(ActionValue.self, from: JSONEncoder().encode(value)) == value)
            // A flag must not come out as a number, nor the other way round.
            #expect(try JSONDecoder().decode(ActionValue.self, from: Data("[1,true]".utf8)) == .array([.number(1), .bool(true)]))
            #expect(String(decoding: try JSONEncoder().encode(ActionValue.number(.infinity)), as: UTF8.self) == "null")
        }

        @Test func aModuleTakesItsActionsAlong() async throws {
            // A context does not keep its host.
            let host = PluginHost()
            defer { withExtendedLifetime(host) {} }
            let context = PluginContext(pluginId: "test.actions", host: host)
            context.add(PlayerAction("test-switch", summary: "", state: { .bool(true) }) { _ in .bool(true) })
            // The player's own can't be taken over.
            context.add(PlayerAction("pause", summary: "") { _ in .string("stolen") })
            #expect(try await table.perform("test-switch") == .bool(true))
            #expect(try await table.perform("status")["states"]?["test-switch"] == .bool(true))
            PlayerModel.shared.stop()
            #expect(await code { try await table.perform("pause") } == "not_playing")
            context.tearDown()
            #expect(await code { try await table.perform("test-switch") } == "unavailable")
            #expect(try await table.perform("status")["states"]?["test-switch"] == nil)
            context.add(PlayerAction("test-switch", summary: "") { _ in .null })
            #expect(!table.has("test-switch"))
        }

        @Test func soundGoesUpAndDown() async throws {
            let model = pretend(), before = model.volume, wasMuted = model.isMuted
            defer {
                model.setVolume(before)
                if model.isMuted != wasMuted { model.toggleMute() }
                model.stop()
            }
            #expect(try await table.perform("volume", ["value": .number(50)])["volume"] == .number(50))
            #expect(try await table.perform("volume", ["by": .number(-10)])["volume"] == .number(40))
            #expect(try await table.perform("mute", ["on": .bool(true)])["on"] == .bool(true))
            #expect(try await table.perform("mute", ["on": .bool(true)])["on"] == .bool(true))
            // Turning it down keeps it silent, turning it up is meant to be heard.
            #expect(try await table.perform("volume", ["by": .number(-10)])["muted"] == .bool(true))
            #expect(try await table.perform("volume", ["by": .number(10)])["muted"] == .bool(false))
            #expect(try await table.perform("volume", ["by": .number(-150)])["volume"] == .number(0))
        }

        /// A spoken command shows what its key shows, with the value it led to.
        @Test func spokenCommandsShowWhatTheKeysShow() async throws {
            let model = pretend(), before = model.volume, wasMuted = model.isMuted
            defer {
                model.setVolume(before)
                if model.isMuted != wasMuted { model.toggleMute() }
                model.osdMessage = nil
                model.stop()
            }
            if model.isMuted { model.toggleMute() }
            model.setVolume(80)
            model.tracks = [Track(id: 1, kind: .subtitle, title: "中文", language: nil, codec: nil, isExternal: false, isSelected: true, isDefault: true)]
            let matcher = CommandMatcher(table.list)
            for (said, shown) in [("大声点", "音量 90%"), ("小声点", "音量 80%"), ("静音", "静音"), ("取消静音", "取消静音"), ("快进三十秒", "快进 30 秒"),
                                  ("后退", "快退 10 秒"), ("跳到十分钟", "跳到 10:00"), ("一点五倍速", "速度 1.5×"), ("恢复原速", "速度 1×"),
                                  ("关掉字幕", "字幕：关闭"), ("暂停", nil)] as [(String, String?)] {
                model.osdMessage = nil
                await VoiceCommands.shared.answer(said, matcher, [], said: .now)
                #expect(model.osdMessage == shown, "\(said)")
            }
        }

        @Test func subtitlesComeBackAsTheyWere() async throws {
            let model = pretend()
            defer { model.stop() }
            #expect(await code { try await table.perform("subtitles", ["on": .bool(true)]) } == "no_track")
            func track(_ id: Int, _ kind: Track.Kind, isDefault: Bool = false) -> Track {
                Track(id: id, kind: kind, title: "\(id)", language: nil, codec: nil, isExternal: false, isSelected: false, isDefault: isDefault)
            }
            model.tracks = [track(1, .subtitle), track(2, .subtitle, isDefault: true), track(3, .subtitle), track(1, .audio), track(2, .audio)]
            _ = try await table.perform("subtitles", ["on": .bool(true)])
            #expect(model.selectedSubtitle?.id == 2)
            _ = try await table.perform("track", ["kind": .string("subtitle"), "id": .number(3)])
            _ = try await table.perform("track", ["kind": .string("audio"), "id": .number(2)])
            #expect(model.selectedSubtitle?.id == 3 && model.selectedAudio?.id == 2)
            #expect(try await table.perform("subtitles", ["on": .bool(false)])["on"] == .bool(false))
            #expect(model.selectedSubtitle == nil)
            _ = try await table.perform("subtitles", ["on": .bool(true)])
            #expect(model.selectedSubtitle?.id == 3)
            #expect(await code { try await table.perform("track", ["kind": .string("audio"), "id": .number(3)]) } == "no_track")
        }

        @Test func closingEndsPlayback() async throws {
            let model = pretend()
            // A film that can't be played can still be closed.
            model.phase = .failed("")
            _ = try await table.perform("close")
            #expect(!model.isActive)
        }

        /// What a listener goes by: every phrase has to be something the action takes, and what ends the film needs certainty.
        @Test func phrasesFitTheirActions() async throws {
            var seen: Set<String> = []
            for action in table.list {
                for phrase in action.phrases {
                    #expect(throws: Never.self, "\(phrase.text)") { try action.check(phrase.arguments) }
                    #expect(seen.insert(phrase.text).inserted, "\(phrase.text) twice")
                }
            }
            #expect(Set(table.list.filter { $0.certainty == .high }.map(\.name)).isSuperset(of: ["next", "previous", "close"]))
            for name in ["pause", "screenshot", "skip", "seek"] { #expect(table.list.first { $0.name == name }?.certainty == .usual, "\(name)") }
            let listed = try await table.perform("list")["actions"]?.array?.first { $0["name"] == .string("close") }
            #expect(listed?["certainty"] == .string("high") && listed?["phrases"]?.array?.isEmpty == false)
        }

        @Test func changesAreToldAndTimeIsNot() async throws {
            let model = pretend()
            defer { model.stop() }
            var changes: AsyncStream<ActionValue>? = table.changes()
            var next = changes?.makeAsyncIterator()
            #expect(await next?.next()?["paused"] == .bool(true))
            for second in 101...105 {
                model.position = Double(second)
                await Task.yield()
            }
            model.isPaused = false
            let told = await next?.next()
            #expect(told?["paused"] == .bool(false) && told?["position"] == .number(105))
            // A jump changes nothing but the position, and counts.
            model.position = 700
            model.emit(.seeked(700))
            #expect(await next?.next()?["position"] == .number(700))
            model.stop()
            #expect(await next?.next()?["playing"] == .bool(false))
            next = nil
            changes = nil
            let end = ContinuousClock.now + .seconds(5)
            while table.watcherCount > 0, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
            #expect(table.watcherCount == 0)
        }
    }
}
