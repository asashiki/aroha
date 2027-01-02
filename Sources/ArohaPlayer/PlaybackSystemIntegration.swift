import Foundation
import MediaPlayer
import ArohaCore
#if os(macOS)
import AppKit
import IOKit.pwr_mgt

/// Holds an IOKit display-sleep assertion and guarantees release on deinit (Swift 6 safe).
private final class DisplaySleepAssertion: @unchecked Sendable {
    private var id: IOPMAssertionID = 0
    private var active = false

    func set(_ on: Bool) {
        if on, !active {
            let status = IOPMAssertionCreateWithName(
                "PreventUserIdleDisplaySleep" as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Aroha 正在播放视频" as CFString,
                &id
            )
            active = status == kIOReturnSuccess
        } else if !on, active {
            IOPMAssertionRelease(id)
            active = false
        }
    }

    deinit {
        if active {
            IOPMAssertionRelease(id)
        }
    }
}
#else
import AVFoundation
import UIKit

/// Keeps the display awake.
@MainActor
private final class DisplaySleepAssertion {
    func set(_ on: Bool) { UIApplication.shared.isIdleTimerDisabled = on }
}

/// What pauses a film on a phone: a call, headphones that are pulled out, and leaving the app without picture in picture.
@MainActor
private final class PhoneInterruptions {
    private var isInterrupted = false

    init() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated { self?.interrupted(kind == .began, mayResume: options.contains(.shouldResume)) }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            guard reason == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { PlayerModel.shared.pause() }
        }
        // Nothing that played before sounds any more, and the category is gone.
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                PhoneSound.update()
                PlayerModel.shared.engine?.command(["ao-reload"])
            }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let model = PlayerModel.shared
                if !model.isAudioOnly, !model.isPictureInPicture { model.pause() }
            }
        }
    }

    private func interrupted(_ began: Bool, mayResume: Bool) {
        let model = PlayerModel.shared
        if began {
            isInterrupted = model.isActive && !model.isPaused
            model.pause()
        } else if isInterrupted {
            isInterrupted = false
            if mayResume { model.play() }
        }
    }
}
#endif

/// Now Playing (Control Centre, media keys, AirPods) and keeping the display awake while a video plays.
@MainActor
final class PlaybackSystemIntegration {
    private let displayAssertion = DisplaySleepAssertion()
    #if os(iOS)
    private let interruptions = PhoneInterruptions()
    #endif
    private var commandsInstalled = false
    private var artworkFor: String?
    private var artwork: MPMediaItemArtwork?

    func update(_ model: PlayerModel) {
        guard !PlayerModel.isRehearsal else { return }
        #if os(iOS)
        PhoneSound.hasFilm = model.isActive
        #endif
        installCommands()
        let playing = model.request != nil && !model.isPaused && model.phase != .ended && !isFailed(model.phase)
        displayAssertion.set(playing && model.video.width > 0)
        let center = MPNowPlayingInfoCenter.default()
        guard let request = model.request else {
            artworkFor = nil
            artwork = nil
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        // Reset artwork when switching to a local file or a different item so stale posters never linger.
        if let itemId = request.item?.id {
            if artworkFor != itemId {
                artworkFor = nil
                artwork = nil
            }
        } else if artworkFor != nil || artwork != nil {
            artworkFor = nil
            artwork = nil
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: request.title,
            MPMediaItemPropertyPlaybackDuration: model.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: model.position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? model.speed : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: (request.item?.kind == .track ? MPNowPlayingInfoMediaType.audio : .video).rawValue,
        ]
        if let subtitle = request.subtitle { info[MPMediaItemPropertyArtist] = subtitle }
        if let album = request.item?.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
        center.playbackState = model.showsPlay || isFailed(model.phase) ? .paused : .playing
        loadArtwork(for: request, model: model)
    }

    private func isFailed(_ phase: PlayerPhase) -> Bool { if case .failed = phase { return true }; return false }

    private func loadArtwork(for request: PlaybackRequest, model: PlayerModel) {
        guard let item = request.item else {
            artworkFor = nil
            artwork = nil
            return
        }
        guard artworkFor != item.id else { return }
        artworkFor = item.id
        artwork = nil
        guard let client = ServerManager.shared.client(item.ref.serverId),
              let url = client.imageURL(for: item, kind: .primary, maxWidth: 600) ?? client.imageURL(for: item, kind: .thumb, maxWidth: 600)
        else { return }
        Task { [weak self, weak model] in
            guard let (data, _) = try? await URLSession.shared.data(from: url), let image = PlatformImage(data: data) else { return }
            let art = Self.artwork(image)
            guard let self, self.artworkFor == item.id else { return }
            self.artwork = art
            if let model, model.request?.item?.id == item.id {
                self.update(model)
            }
        }
    }

    /// MediaPlayer calls handlers on the main thread; anything else hops there.
    nonisolated private static func handler(_ action: @escaping @MainActor (MPRemoteCommandEvent) -> Bool)
        -> @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        let action = UncheckedBox(action)
        return { event in
            let event = UncheckedBox(event)
            if Thread.isMainThread {
                return MainActor.assumeIsolated { action.value(event.value) } ? .success : .commandFailed
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = action.value(event.value) } }
            return .success
        }
    }

    /// Built outside the main actor: MediaPlayer calls the handler on its own threads.
    nonisolated private static func artwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        let box = UncheckedBox(image)
        return MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in box.value }
    }

    private func installCommands() {
        guard !commandsInstalled else { return }
        commandsInstalled = true
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (MPRemoteCommandEvent) -> Bool) {
            command.isEnabled = true
            command.addTarget(handler: Self.handler(action))
        }
        let model = PlayerModel.shared
        on(c.playCommand) { _ in model.play(); return model.isActive }
        on(c.pauseCommand) { _ in model.pause(); return model.isActive }
        on(c.togglePlayPauseCommand) { _ in model.togglePause(); return model.isActive }
        on(c.stopCommand) { _ in model.stop(); return true }
        c.skipForwardCommand.preferredIntervals = [NSNumber(value: model.seekShortSeconds)]
        c.skipBackwardCommand.preferredIntervals = [NSNumber(value: model.seekShortSeconds)]
        on(c.skipForwardCommand) { _ in model.seek(by: model.seekShortSeconds); return model.isActive }
        on(c.skipBackwardCommand) { _ in model.seek(by: -model.seekShortSeconds); return model.isActive }
        on(c.changePlaybackPositionCommand) { event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return false }
            model.seek(to: e.positionTime)
            return true
        }
        on(c.nextTrackCommand) { _ in
            guard PlaybackLauncher.shared.hasNext else { return false }
            Task { try? await PlaybackLauncher.shared.next() }
            return true
        }
        on(c.previousTrackCommand) { _ in
            guard PlaybackLauncher.shared.hasPrevious else { model.seek(to: 0); return true }
            Task { try? await PlaybackLauncher.shared.previous() }
            return true
        }
    }
}
