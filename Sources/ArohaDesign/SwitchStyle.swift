#if os(iOS)
import SwiftUI

public extension EnvironmentValues {
    /// Rows are lower in the panel over a film.
    @Entry var hasLowRows = false
}

/// The system's switch has a white knob, which can't be seen on the white accent of the default skin.
public struct SwitchStyle: ToggleStyle {
    private let isBare: Bool

    /// `isBare`: without its label, which stands beside it already.
    public init(isBare: Bool = false) { self.isBare = isBare }

    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            if !isBare { configuration.label }
            Knob(configuration: configuration)
        }
        .contentShape(Rectangle())
        .onTapGesture { flip(configuration) }
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        .sensoryFeedback(.selection, trigger: configuration.isOn)
    }

    private func flip(_ configuration: Configuration) { withAnimation(Motion.selection) { configuration.isOn.toggle() } }

    private struct Knob: View {
        let configuration: Configuration
        @Environment(\.hasLowRows) private var isLow

        var body: some View {
            let height = isLow ? 26.0 : 31, isOn = configuration.isOn
            Capsule().fill(isOn ? Theme.accent : Theme.Panel.ink.opacity(0.18))
                .frame(width: isLow ? 42 : 51, height: height)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(isOn ? Theme.onAccent : Color.white).padding(2).frame(width: height, height: height)
                }
        }
    }
}
#endif
