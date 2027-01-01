import ArohaDesign
import SwiftUI

/// A password or a key: hidden until the eye is tapped, then it can also be copied.
struct SecretField: View {
    private let title: String
    @Binding private var text: String
    private let prompt: Text
    @State private var isShown = false

    init(_ title: String, text: Binding<String>, prompt: Text) {
        self.title = title
        _text = text
        self.prompt = prompt
    }

    var body: some View {
        HStack(spacing: 4) {
            Group {
                if isShown { TextField(title, text: $text, prompt: prompt) } else { SecureField(title, text: $text, prompt: prompt) }
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !text.isEmpty {
                Button { isShown.toggle() } label: {
                    Glyph(isShown ? .eyeOff : .eye, size: 20).foregroundStyle(Theme.secondaryText).frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(isShown ? "隐藏\(title)" : "显示\(title)")
            }
        }
    }
}
