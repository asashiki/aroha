import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPluginSDK
@testable import ArohaPlugins

@Suite struct QualityRecipesTests {
    #if DEBUG
    @Test func selfCheckPasses() {
        let failures = QualitySelfCheck.run()
        #expect(failures.isEmpty, "QualitySelfCheck failures: \(failures.joined(separator: ", "))")
    }
    #endif

    @Test func protectionLocksOutRepeatedOverloadAfterRestoration() {
        var protection = QualityProtection()
        var drops = 0
        func observe(addDrops: Int = 0, target: Double?) -> Bool {
            drops += addDrops
            return protection.sample(drops: drops, late: 0, drift: 0, sourceFPS: 30, target: target, hasShaders: true)
        }

        #expect(!observe(target: 60))
        #expect(!observe(addDrops: 5, target: 60))
        #expect(observe(addDrops: 5, target: 60))
        #expect(protection.limit == .native)

        for _ in 0..<20 { #expect(!observe(target: nil)) }
        #expect(observe(target: nil))
        #expect(protection.limit == .requested)

        #expect(!observe(target: 60))
        #expect(!observe(addDrops: 5, target: 60))
        #expect(observe(addDrops: 5, target: 60))
        #expect(protection.limit == .native)

        for _ in 0...200 { _ = observe(target: nil) }
        #expect(protection.limit == .native)
    }

    @Test func doubleInterpolationRespectsBudgetAtNormalSpeed() {
        let choices = QualityChoices()
        let s30 = QualitySource(width: 1920, height: 1080, fps: 30000.0 / 1001.0, codec: "av1", bitrateKbps: 1230, hdr: false)
        let plan = QualityPlan.make(source: s30, choices: choices, displayFps: 60, speed: 1, preInterpolated: false)
        #expect(plan.recipe?.id == "m5")
        #expect(plan.target == nil)

        let s24 = QualitySource(width: 1920, height: 1080, fps: 23.976, codec: "av1", bitrateKbps: 1230, hdr: false)
        let plan24 = QualityPlan.make(source: s24, choices: choices, displayFps: 60, speed: 1, preInterpolated: false)
        #expect(abs((plan24.target ?? 0) - 47.952) < 0.01)

        let s720 = QualitySource(width: 1280, height: 720, fps: 30, codec: "av1", bitrateKbps: 1230, hdr: false)
        let plan720 = QualityPlan.make(source: s720, choices: choices, displayFps: 60, speed: 1, preInterpolated: false)
        #expect(plan720.target == 60)

        var follow = choices
        follow.toDisplay = true
        let plan120 = QualityPlan.make(source: s24, choices: follow, displayFps: 120, speed: 1, preInterpolated: false)
        #expect(plan120.target == 120)
    }

    @Test func highFrameRate1080pAutoSelectsLightweightRestoreRecipe() {
        let choices = QualityChoices()
        let s60 = QualitySource(width: 1920, height: 1080, fps: 60, codec: "h264", bitrateKbps: 9000, hdr: false)
        let s50 = QualitySource(width: 1920, height: 1080, fps: 50, codec: "hevc", bitrateKbps: 3000, hdr: false)
        let plan60 = QualityPlan.make(source: s60, choices: choices, displayFps: 60, speed: 1, preInterpolated: false)
        let plan50 = QualityPlan.make(source: s50, choices: choices, displayFps: 60, speed: 1, preInterpolated: false)
        #expect(plan60.recipe?.id == "restore-s" && plan60.target == nil)
        #expect(plan50.recipe?.id == "restore-s" && plan50.target == nil)

        var follow = choices
        follow.toDisplay = true
        let fast60 = QualityPlan.make(source: s60, choices: follow, displayFps: 60, speed: 2, preInterpolated: false)
        #expect(fast60.recipe?.id == "base" && fast60.target == nil)
    }
}

extension SharedPlayerTests {
    @MainActor @Suite struct QualityPipelinePreGateTests {
        @Test(.enabled(if: ToneFilms.ffmpeg != nil))
        func configuresPipelineBeforeStartAndAvoidsSeekOnFilterToggle() async throws {
            let ffmpeg = try #require(ToneFilms.ffmpeg)
            TestFilms.rehearse()
            let player = PlayerModel.shared
            player.stop()

            let work = URL(fileURLWithPath: "/tmp/aroha-pregate-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let filter = try VideoFilter(
                pluginId: "test.pregate",
                key: "look",
                title: "Look",
                note: "",
                shader: """
                //!HOOK MAIN
                //!BIND HOOKED
                vec4 hook() { return HOOKED_texOff(0); }
                """
            )
            let previousTier = UserDefaults.standard.object(forKey: "plugin.aroha.quality.tier")
            let previousInterp = UserDefaults.standard.object(forKey: "plugin.aroha.quality.interp")
            let previousToDisplay = UserDefaults.standard.object(forKey: "plugin.aroha.quality.interpDisplay")
            let previousFilter = UserDefaults.standard.object(forKey: "plugin.aroha.quality.filter")

            let host = PluginHost(
                startMarker: work.appendingPathComponent("starting"),
                caches: work.appendingPathComponent("caches", isDirectory: true)
            )
            var observerId: UUID?
            defer {
                if let observerId { player.removeObserver(observerId) }
                host.deactivate(QualityPlugin.id)
                player.stop()
                QualityState.settings.set("tier", previousTier)
                QualityState.settings.set("interp", previousInterp)
                QualityState.settings.set("interpDisplay", previousToDisplay)
                QualityState.settings.set("filter", previousFilter)
                try? FileManager.default.removeItem(at: filter.file)
                try? FileManager.default.removeItem(at: work)
            }

            let clipURL = work.appendingPathComponent("clip.mp4")
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ffmpeg)
            proc.arguments = [
                "-hide_banner", "-loglevel", "error", "-y",
                "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=24",
                "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
                "-t", "3", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-preset", "ultrafast", "-g", "24",
                "-c:a", "aac", clipURL.path,
            ]
            proc.standardInput = FileHandle.nullDevice
            try proc.run()
            proc.waitUntilExit()
            try #require(proc.terminationStatus == 0)

            host.videoFilters = [filter]
            host.register(QualityPlugin.self)
            await host.activate(QualityPlugin.id)
            let quality = try #require(host.instance(QualityPlugin.self, id: QualityPlugin.id))
            quality.state.tier = "auto"
            quality.state.setInterpMode(1)
            quality.state.compare = false
            quality.state.filter = filter.id

            var didStart = false
            var sourceAtStart: QualitySource?
            var interpTargetAtStart: Double?
            var postStartSeeks = 0
            observerId = player.addObserver { event in
                switch event {
                case .started:
                    didStart = true
                    sourceAtStart = quality.state.source
                    interpTargetAtStart = quality.state.interpTarget
                case .seeked:
                    if didStart { postStartSeeks += 1 }
                default:
                    break
                }
            }

            var request = PlaybackRequest(url: clipURL, title: "clip")
            request.startPosition = 0.8
            player.load(request)
            try #require(await TestRoom.until(10) { didStart && player.position >= 0.6 })

            #expect(sourceAtStart?.width == 1280 && sourceAtStart?.height == 720)
            #expect(interpTargetAtStart == 48)

            _ = await TestRoom.until(5) { quality.state.source != nil }
            try await Task.sleep(for: .milliseconds(150))
            quality.state.compare = true
            try await Task.sleep(for: .milliseconds(150))
            #expect((await player.property("vf") ?? "").isEmpty)
            #expect(postStartSeeks == 0)
        }
    }
}
