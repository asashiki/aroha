import ArohaControl
import ArohaPlayer
import ArohaPluginSDK
import ArohaTogether

/// Registers every built-in plugin (in importance order) and the Discover roadmap modules with the host.
public enum BuiltinPlugins {
    @MainActor public static func registerAll(_ host: PluginHost = .shared) {
        // 1. Flagship algorithm engine
        host.register(QualityPlugin.self, config: { PluginConfigView { QualityConfigView() } })
        // 2. Danmaku (with built-in Traditional -> Simplified conversion)
        host.register(DanmakuPlugin.self, config: { PluginConfigView { DanmakuConfigView() } })
        // 3. Bangumi tracking
        host.register(BangumiPlugin.self, config: { PluginConfigView { BangumiConfigView() } })
        // 4-5. Optional video & utility modules
        host.register(PreInterpPlugin.self, config: { PluginConfigView { PreInterpConfigView() } })
        host.register(DownloadsPlugin.self, config: { PluginConfigView { DownloadsConfigView() } })
        // 6. Watching together. Its links and its window work while it is off, so they are not the plugin's own.
        host.register(TogetherPlugin.self, config: { PluginConfigView { TogetherSettingsView() } })
        host.urlHandlers = [{ TogetherRoom.shared.open($0) }]
        TogetherRoom.shared.closeFileChooser = { TogetherFileChooser.close() }
        host.windowOverlays = [
            WindowOverlay(id: "aroha.quality.hint") { QualityHintView() },
            WindowOverlay(id: "aroha.together.window") { TogetherWindow() },
        ]
        // 7. For the user's own programs.
        host.register(ControlPlugin.self, config: { PluginConfigView { ControlSettingsView() } })
        if CommandLine.arguments.contains(ControlChannel.openDirectly), host.isEnabled(ControlChannel.moduleID) {
            PlaybackLauncher.shared.opensDirectly = true
        }
        // 8. The same actions, spoken.
        host.register(VoiceCommandsPlugin.self, config: { PluginConfigView { VoiceCommandsSettingsView() } })
        host.planned = plannedModules
    }

    /// Before the app waits for its last reports: nobody should go on hearing this Mac's microphone meanwhile, and no
    /// command should start anything any more.
    @MainActor public static func prepareForTermination() {
        TogetherRoom.shared.leave()
        ControlPlugin.close()
        VoiceCommands.shared.end()
    }

    /// Closing the last main window leaves the room too: the app stays while Settings is open.
    @MainActor public static func leaveWithLastMainWindow() { TogetherWindows.shared.watch() }

    private static let plannedModules: [PluginManifest] = [
        planned("nicovideo", "N 站弹幕", "看 niconico 上的原版弹幕", "text.bubble", "弹幕"),
        planned("word-lookup", "点字幕查词", "点一下字幕里的词就能看释义，还能加进 Anki", "character.book.closed", "字幕"),
        planned("vocabulary", "边看边背单词", "用刚看过的台词复习生词", "brain.head.profile", "字幕"),
        planned("subtitle-sync", "字幕自动对轴", "字幕和声音对不上时，自动调准时间", "arrow.left.and.right.text.vertical", "字幕"),
        planned("line-search", "台词搜索", "凭一句台词找到是哪一集的哪一分钟", "text.magnifyingglass", "字幕"),
        planned("kitsunekko", "Kitsunekko 日语字幕", "自动查找日语原文字幕", "captions.bubble", "字幕"),
        planned("dialogue", "对白增强", "压低爆炸和配乐，让说话声更清楚", "speaker.wave.2", "工具"),
        planned("sleep-timer", "睡眠定时", "到点或看完这一集后自动停止播放", "moon.zzz", "工具"),
        planned("recap", "前情回顾", "隔了很久再接着看时，用几句话讲讲之前的剧情", "clock.arrow.circlepath", "工具"),
        planned("spoilers", "防剧透", "没看过的集不显示剧照和简介", "eye.slash", "工具"),
        planned("pick", "今晚看什么", "按空闲时间和口味，从媒体库里挑一部", "dice", "工具"),
        planned("cast-lookup", "这是谁演的", "暂停时查看画面里的演员和他们的其他作品", "person.crop.rectangle", "工具"),
        planned("song", "听歌识曲", "查出正在播放的插曲和配乐", "music.note", "工具"),
        planned("clips", "片段分享", "把喜欢的一段存成短视频或 GIF", "scissors", "工具"),
        planned("moment-cards", "台词卡片", "把画面和台词做成一张图片", "photo.on.rectangle.angled", "工具"),
        planned("watch-notes", "观影手记", "给看过的作品写短评和打分", "note.text", "工具"),
        planned("collections", "片单", "把不同服务器上的影片放进同一个片单", "bookmark", "工具"),
        planned("trakt", "Trakt 同步", "把看过的电影和剧集记到 Trakt", "checklist", "工具"),
        planned("new-episodes", "更新提醒", "在追的剧集出了新一集就通知你", "bell.badge", "追番"),
        planned("auto-upgrade", "自动换片源", "有画质更好的版本时，替换已经下载的那一集", "arrow.triangle.2.circlepath", "追番"),
        planned("phone-remote", "手机遥控", "用手机暂停、快进和选集", "iphone", "工具"),
    ]

    private static func planned(_ id: String, _ name: String, _ summary: String, _ symbol: String, _ category: String) -> PluginManifest {
        PluginManifest(id: "aroha.planned." + id, name: name, summary: summary, symbol: symbol, tint: "#8E8E93", category: category)
    }
}
