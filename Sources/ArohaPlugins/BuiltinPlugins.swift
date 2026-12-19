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
        // 4-5. Optional video & utility modules (Cast is built-in; 一起看 & 更多动漫滤镜 live in Discover)
        host.register(PreInterpPlugin.self, config: { PluginConfigView { PreInterpConfigView() } })
        host.register(DownloadsPlugin.self, config: { PluginConfigView { DownloadsConfigView() } })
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
        PluginManifest(
            id: "aroha.planned.watch-together",
            name: "一起看",
            summary: "和朋友局域网或中继同步观看同一部影片",
            symbol: "person.2",
            tint: "#8E8E93",
            category: "社交"
        ),
        PluginManifest(
            id: "aroha.planned.global-ratings",
            name: "全球评分聚合",
            summary: "聚合 Bangumi、MAL、AniList、Filmarks 与 TMDB 多平台评分与榜单，详情页横向对比全球口碑",
            symbol: "chart.bar.xaxis",
            tint: "#8E8E93",
            category: "追番"
        ),
        PluginManifest(
            id: "aroha.planned.auto-upgrade",
            name: "一键追番洗版",
            summary: "一键订阅新番，自动多源检索去重、按偏好字幕组智能洗版并重命名入库",
            symbol: "arrow.triangle.2.circlepath",
            tint: "#8E8E93",
            category: "追番"
        ),
        PluginManifest(
            id: "aroha.planned.moment-cards",
            name: "名场面台词卡",
            summary: "截取当前帧与精准字幕生成台词卡片，结合心情标签沉淀个人追番资产与年度回顾",
            symbol: "photo.on.rectangle.angled",
            tint: "#8E8E93",
            category: "追番"
        ),
        PluginManifest(
            id: "aroha.planned.intro-skip",
            name: "片头片尾跳过",
            summary: "结合媒体库章节与 AniSkip 社区时间戳，自动识别并一键跳过 OP、ED 与下集预告",
            symbol: "forward.end.alt",
            tint: "#8E8E93",
            category: "工具"
        ),
        PluginManifest(
            id: "aroha.planned.local-webdav",
            name: "本地与网盘库",
            summary: "直连 SMB、WebDAV 与本地文件夹，自动刮削番剧元数据并生成海报墙，无需自建媒体服务器",
            symbol: "externaldrive.connected.to.line.below",
            tint: "#8E8E93",
            category: "工具"
        ),
        PluginManifest(
            id: "aroha.planned.dual-subtitles",
            name: "双字幕与查词",
            summary: "同时显示双语外挂字幕，暂停或悬停即可点词查词典并导出 Anki 生词卡",
            symbol: "text.book.closed",
            tint: "#8E8E93",
            category: "字幕"
        ),
        PluginManifest(
            id: "aroha.planned.filters",
            name: "更多动漫滤镜",
            summary: "风格化与胶片质感滤镜扩展，持续调校中",
            symbol: "camera.filters",
            tint: "#8E8E93",
            category: "画质"
        ),
    ]
}
