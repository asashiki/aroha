import Foundation

/// App log: ~/Library/Application Support/Aroha/logs/aroha.log (+ stderr). Never pass secrets here.
public enum Log {
    private static let q = DispatchQueue(label: "aroha.log")
    private static let fh: FileHandle? = {
        let u = ArohaPaths.logs.appendingPathComponent("aroha.log")
        if !FileManager.default.fileExists(atPath: u.path) { FileManager.default.createFile(atPath: u.path, contents: nil) }
        let h = try? FileHandle(forWritingTo: u); h?.seekToEndOfFile(); return h
    }()
    private static let df: DateFormatter = { let d = DateFormatter(); d.dateFormat = "HH:mm:ss.SSS"; return d }()

    public static func fmt(_ f: String, _ args: CVarArg...) { info(String(format: f, arguments: args)) }

    public static func info(_ s: String) {
        let line = "\(df.string(from: Date())) \(s)\n"
        q.async { fh?.write(Data(line.utf8)); FileHandle.standardError.write(Data(line.utf8)) }
    }
}
