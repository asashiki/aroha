import SwiftUI

/// Renders `PluginMenuItem`s inside a SwiftUI `Menu { }` or `.contextMenu { }` — one declaration, both places.
public struct PluginMenuContent: View {
    let items: [PluginMenuItem]
    public init(_ items: [PluginMenuItem]) { self.items = items }

    public var body: some View {
        ForEach(items) { item in
            PluginMenuRow(item: item)
        }
    }
}

struct PluginMenuRow: View {
    let item: PluginMenuItem

    var body: some View {
        switch item.kind {
        case .divider:
            Divider()
        case .action(let run):
            Button { run() } label: { label }
                .disabled(item.disabled)
                .modifier(Shortcut(key: item.shortcut, modifiers: item.modifiers))
        case .toggle(let isOn, let set):
            // Handing `set` itself to the binding crashes the compiler of Xcode 26.3.
            Toggle(isOn: Binding(get: { isOn() }, set: { set($0) })) { label }
                .disabled(item.disabled)
                .modifier(Shortcut(key: item.shortcut, modifiers: item.modifiers))
        case .picker(let options, let selected, let select):
            Picker(selection: Binding(get: { selected() ?? "" }, set: { select($0) })) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            } label: { label }
                .pickerStyle(.menu)
                .disabled(item.disabled)
        case .submenu(let children):
            Menu { PluginMenuContent(children) } label: { label }
                .disabled(item.disabled)
        }
    }

    @ViewBuilder private var label: some View {
        if let symbol = item.symbol { Label(item.title, systemImage: symbol) } else { Text(item.title) }
    }
}

private struct Shortcut: ViewModifier {
    let key: KeyEquivalent?
    let modifiers: EventModifiers
    func body(content: Content) -> some View {
        if let key { content.keyboardShortcut(key, modifiers: modifiers) } else { content }
    }
}
