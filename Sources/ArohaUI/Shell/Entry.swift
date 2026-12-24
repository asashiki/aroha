import SwiftUI
import ArohaDesign
import ArohaPluginSDK

/// What the window shows while no media server is signed in. Local files and modules work without one.
enum Entry {
    /// The page behind a selection. One that needs a server, or whose module is gone, gives way to 首页.
    /// `pages`: the ids of the module pages there are right now.
    static func page(_ selection: SidebarItem, hasServer: Bool, pages: [String]) -> SidebarItem {
        switch selection {
        case .home, .modules: selection
        case .plugin(let id): pages.contains(id) ? selection : .home
        case .search, .library, .liveTV: hasServer ? selection : .home
        }
    }

    /// Whether signing in takes the whole window: only until the main window was shown once (`AppState.isInside`).
    /// `hasInstalledPages`: `PluginHost.hasInstalledPages`, not the pages registered so far, or the form would flash up
    /// at every launch until the modules have started.
    static func isWelcome(_ page: SidebarItem, hasServer: Bool, hasInstalledPages: Bool, isInside: Bool) -> Bool {
        page == .home && !hasServer && !hasInstalledPages && !isInside
    }
}

extension PluginHost {
    /// Something the user installed brings pages. True from launch on, before any of it has started. The pages of
    /// built-in modules don't count: every Mac has one.
    var hasInstalledPages: Bool {
        entries.contains { $0.manifest.kind == .script && $0.manifest.requires?.contains("pages") == true && isEnabled($0.id) }
    }
}

/// 首页 without a server.
struct HomeWithoutServer: View {
    var body: some View {
        VStack(spacing: 0) {
            EmptyStateView(symbol: "play.rectangle", title: "这里还没有内容").fixedSize()
            HStack(spacing: 10) {
                PrimaryCapsuleButton("打开视频文件", symbol: "folder") { ArohaCommands.openFile() }
                ArohaPill("添加服务器", symbol: "plus") { AppState.shared.addingServer = true }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
