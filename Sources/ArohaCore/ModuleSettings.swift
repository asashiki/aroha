import Observation

/// Tells views and layers that a setting of a module (`plugin.<id>.<key>`) was written.
@MainActor @Observable
public final class ModuleSettings {
    public static let shared = ModuleSettings()
    /// Counts the writes.
    public var version = 0

    private init() {}
}
