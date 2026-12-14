import ArohaPluginSDK

/// Registers every built-in plugin and the planned roadmap modules with the host.
public enum BuiltinPlugins {
    @MainActor public static func registerAll(_ host: PluginHost = .shared) {
        registerVideoPlugins(host)      // Video/: quality, more filters, pre-interpolation
        registerCommunityPlugins(host)  // Community/: danmaku, 繁转简, Bangumi, watch together, downloads
        registerCastPlugins(host)       // Cast/: 投屏 (AirPlay + Aroha-to-Aroha LAN cast)
        host.planned = plannedModules
    }

    private static let plannedModules: [PluginManifest] = [
        PluginManifest(
            id: "aroha.planned.identity",
            name: "番剧身份中枢",
            summary: "一次对齐媒体库、Bangumi、弹幕与字幕的番剧身份，整季缓存免重复匹配",
            symbol: "link.circle",
            tint: "#8E8E93",
            category: "AI 与学习"
        ),
        PluginManifest(
            id: "aroha.planned.subtitles",
            name: "字幕猎手",
            summary: "自动搜索中文字幕与 Kitsunekko 日语原声轨，合成双语直接挂载字幕菜单",
            symbol: "captions.bubble",
            tint: "#8E8E93",
            category: "字幕"
        ),
        PluginManifest(
            id: "aroha.planned.nico",
            name: "NicoNico 弹幕",
            summary: "拉取 NicoNico 日本本土弹幕，支持实时翻译并与字幕避让规则联动",
            symbol: "bubble.left.and.text.bubble.right",
            tint: "#8E8E93",
            category: "弹幕"
        ),
        PluginManifest(
            id: "aroha.planned.jp-study",
            name: "日语学习 & ASR",
            summary: "「刚才那句」回放语法精讲，以及为无字幕生肉自动听写对齐字幕",
            symbol: "character.book.closed.ja",
            tint: "#8E8E93",
            category: "AI 与学习"
        ),
        PluginManifest(
            id: "aroha.planned.companion",
            name: "哈基米陪看",
            summary: "锁定当前时间戳防剧透的角落轻气泡陪看吐槽，并协助诊断掉帧",
            symbol: "pawprint",
            tint: "#8E8E93",
            category: "AI 与学习"
        ),
        PluginManifest(
            id: "aroha.planned.cli-mcp",
            name: "CLI & MCP 控制面",
            summary: "提供 aroha 终端诊断命令与标准 MCP 接口，供外部脚本与 Agent 控播",
            symbol: "terminal",
            tint: "#8E8E93",
            category: "工具"
        ),
        PluginManifest(
            id: "aroha.planned.ani-rss",
            name: "ANI-RSS 联动",
            summary: "对接 ANI-RSS 自动追番订阅，新集入库后即时刷新媒体库缓存与追番进度",
            symbol: "dot.radiowaves.up.forward",
            tint: "#8E8E93",
            category: "追番"
        ),
        PluginManifest(
            id: "aroha.planned.watch-notes",
            name: "观影手记与评论",
            summary: "记录每部作品的观影短评与笔记，按剧集时间戳回溯想法",
            symbol: "note.text",
            tint: "#8E8E93",
            category: "追番"
        ),
        PluginManifest(
            id: "aroha.planned.collections",
            name: "收藏与片单追踪",
            summary: "整理个人收藏与自定义主题片单，跨媒体库统一追踪想看列表",
            symbol: "bookmark",
            tint: "#8E8E93",
            category: "追番"
        ),
    ]
}
