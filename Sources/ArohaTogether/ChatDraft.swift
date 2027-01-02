import Observation

/// What is typed and not sent, kept while the field is closed. A new room starts empty.
@MainActor @Observable
public final class ChatDraft {
    public static let shared = ChatDraft()
    public var text = ""
}
