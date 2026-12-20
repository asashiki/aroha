import Foundation

/// One script-supplied look. Only the host chooses the path passed to mpv.
public struct VideoFilter: Identifiable, Equatable, Sendable {
    public let id: String
    public let pluginId: String
    public let title: String
    public let note: String
    public let file: URL

    init(pluginId: String, key: String, title: String, note: String, shader: String) throws {
        guard key.range(of: #"\A[a-z][a-z0-9_-]{0,39}\z"#, options: .regularExpression) != nil,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 24,
              note.count <= 200, shader.utf8.count <= 64 * 1024, !shader.utf8.contains(0),
              shader.contains("vec4 hook("), !shader.contains("#include") else { throw CatalogError.script }
        // Single-pass MAIN filters only. No extra textures, compute passes or resizing directives.
        let directives = shader.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("//!") && !$0.hasPrefix("//!DESC ") }
        guard directives == ["//!HOOK MAIN", "//!BIND HOOKED"] else { throw CatalogError.script }
        self.pluginId = pluginId
        self.id = pluginId + "/" + key
        self.title = title
        self.note = note
        file = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-\(UUID().uuidString).glsl")
        try Data(shader.utf8).write(to: file, options: .withoutOverwriting)
    }
}
