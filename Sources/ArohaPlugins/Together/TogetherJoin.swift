import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPluginSDK
import ArohaTogether

/// "加入一起看？"
struct TogetherJoin: View {
    let invite: WatchInvite

    var body: some View {
        let room = TogetherRoom.shared
        let _ = PluginHost.shared.settingsVersion
        TogetherJoinContent(
            server: invite.host == WatchInvite.defaultHost ? nil : invite.host,
            leavesRoom: room.party.map { $0.invite != invite } ?? false,
            name: room.name,
            needsName: room.needsName,
            join: { typed in
                if let typed { room.name = typed }
                room.invitation = nil
                room.join(invite)
            },
            cancel: { room.invitation = nil })
    }
}

struct TogetherJoinContent: View {
    /// A room server of the inviter's own.
    var server: String?
    var leavesRoom = false
    var name = ""
    var needsName = false
    /// With the name when the viewer changed it.
    var join: (String?) -> Void = { _ in }
    var cancel: () -> Void = {}
    @State private var draft: String?

    init(server: String? = nil, leavesRoom: Bool = false, name: String = "", needsName: Bool = false,
         join: @escaping (String?) -> Void = { _ in }, cancel: @escaping () -> Void = {}) {
        self.server = server
        self.leavesRoom = leavesRoom
        self.name = name
        self.needsName = needsName
        self.join = join
        self.cancel = cancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("加入一起看？").font(.system(size: FontSize.subtitle, weight: .semibold)).foregroundStyle(Theme.onBackground)
            if let server { line("服务器：\(server)") }
            if leavesRoom { line("加入后会离开现在的房间。") }
            if needsName {
                TogetherNameInput(
                    text: Binding(get: { draft ?? name }, set: { draft = $0 }), submit: submit, joins: true, cancel: cancel)
                    .padding(.top, 14)
            }
            HStack(spacing: 10) {
                TogetherWideButton(title: "取消", isPrimary: false, action: cancel)
                    // A key equivalent would get escape before the input method; see the name field and `EscapeCatcher`.
                    .keyboardShortcut(needsName ? nil : KeyboardShortcut.cancelAction)
                TogetherWideButton(title: "加入", action: submit)
                    // A key equivalent would get return before the input method; the name field handles it itself.
                    .keyboardShortcut(needsName ? nil : KeyboardShortcut.defaultAction)
            }
            .padding(.top, 18)
        }
        .padding(20)
        .frame(width: 320, alignment: .leading)
        .background(Theme.background)
        .background { if needsName { EscapeCatcher(action: cancel) } }
    }

    private func submit() { join(TogetherNameInput.changed(draft, from: name)) }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.system(size: FontSize.text))
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }
}

/// Escape for a window whose name field has lost the focus. While the field has it, the key is the field's.
private struct EscapeCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.action = action }

    final class Catcher: NSView {
        var action: () -> Void = {}

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]),
                  !(window?.firstResponder is ChatTextView) else { return super.performKeyEquivalent(with: event) }
            action()
            return true
        }
    }
}
