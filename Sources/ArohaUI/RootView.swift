import SwiftUI
import ArohaCore
import ArohaPluginSDK

/// CONTRACT: the main window's content and the app's menu commands. The UI work package implements them.
public struct RootView: View {
    public init() {}
    public var body: some View { Text("Aroha").frame(minWidth: 900, minHeight: 600) }
}

public struct ArohaCommands: Commands {
    public init() {}
    public var body: some Commands { EmptyCommands() }
}

/// Settings window content (⌘,).
public struct SettingsRootView: View {
    public init() {}
    public var body: some View { Text("设置") }
}
