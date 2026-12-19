import ArohaPluginSDK

/// Registers every built-in plugin (in importance order) and the Discover roadmap modules with the host.
public enum BuiltinPlugins {
    @MainActor public static func registerAll(_ host: PluginHost = .shared) {
        // 1. Flagship algorithm engine
        host.register(QualityPlugin.self, config: { PluginConfigView { QualityConfigView() } })
        // 2. Danmaku (with built-in Traditional -> Simplified conversion)
        host.register(DanmakuPlugin.self, config: { PluginConfigView { DanmakuConfigView() } })
        // 3. Bangumi tracking
        host.register(BangumiPlugin.self, config: { PluginConfigView { BangumiConfigView() } })
        // 4-7. Optional video & utility modules (Cast is a built-in player feature, not a module)
        host.register(PreInterpPlugin.self, config: { PluginConfigView { PreInterpConfigView() } })
        host.register(FiltersPlugin.self, config: { PluginConfigView { FiltersConfigView() } })
        host.register(DownloadsPlugin.self, config: { PluginConfigView { DownloadsConfigView() } })
        host.register(WatchTogetherPlugin.self, config: { PluginConfigView { WatchTogetherConfigView() } })
        host.planned = plannedModules
    }

    private static let plannedModules: [PluginManifest] = [
        PluginManifest(
            id: "aroha.planned.kitsunekko",
            name: "Kitsunekko 日语字幕",
            summary: "专注匹配日语动画原文字幕，适合生肉与少量纯日语片源",
            symbol: "captions.bubble",
            tint: "#8E8E93",
            category: "字幕"
        ),
        PluginManifest(
            id: "aroha.planned.ai-subtitles",
            name: "AI 实时双语字幕翻译",
            summary: "接入自定义 AI 模型，将日语或外语字幕实时翻译为目标语言",
            symbol: "character.bubble",
            tint: "#8E8E93",
            category: "字幕"
        ),
        PluginManifest(
            id: "aroha.planned.calendar",
            name: "番剧放送时间表",
            summary: "在侧边栏新增每日新番更新日历与开播追更视图",
            symbol: "calendar",
            tint: "#8E8E93",
            category: "追番"
        ),
        PluginManifest(
            id: "aroha.planned.watch-notes",
            name: "观影手记与评论",
            summary: "记录每部作品的观影笔记、短评与个人评分",
            symbol: "note.text",
            tint: "#8E8E93",
            category: "追番"
        ),
        PluginManifest(
            id: "aroha.planned.collections",
            name: "收藏与片单追踪",
            summary: "自定义片单、想看清单与跨服务器收藏追踪",
            symbol: "bookmark",
            tint: "#8E8E93",
            category: "追番"
        ),
        PluginManifest(
            id: "aroha.planned.ani-rss",
            name: "ANI-RSS 自动追更",
            summary: "对接 RSS 番剧订阅源与自动入库联动",
            symbol: "dot.radiowaves.up.forward",
            tint: "#8E8E93",
            category: "追番"
        ),
        PluginManifest(
            id: "aroha.planned.cli-mcp",
            name: "CLI 与 MCP 控制面",
            summary: "命令行与 AI Agent 控制播放与媒体库检索",
            symbol: "terminal",
            tint: "#8E8E93",
            category: "工具"
        ),
    ]
}
