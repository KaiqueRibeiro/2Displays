import Foundation

/// Where the sender app keeps each session's summary, with every second of it:
/// `~/Library/Caches/TelaExtra/sessoes/sessao-<yyyyMMdd-HHmmss>.json`, outside the project.
/// `telaextra-probe session-report` reads them back.
public enum SessionLog {
    /// How the folder is written for people (messages, documentation).
    public static let folderLabel = "~/Library/Caches/TelaExtra/sessoes"

    public static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TelaExtra/sessoes", isDirectory: true)
    }

    /// `sessao-<yyyyMMdd-HHmmss>.json`, in local time.
    public static func fileName(for date: Date, suffix: Int? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "sessao-\(formatter.string(from: date))" + (suffix.map { "-\($0)" } ?? "") + ".json"
    }

    /// Writes `summary` as JSON; a second session in the same second gets `-2`, never overwrites.
    /// - Returns: the file.
    @discardableResult
    public static func save(_ summary: SessionSummary, in folder: URL = folder, at date: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var file = folder.appendingPathComponent(fileName(for: date))
        var suffix = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appendingPathComponent(fileName(for: date, suffix: suffix))
            suffix += 1
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(summary).write(to: file, options: .withoutOverwriting)
        return file
    }

    public static func load(_ file: URL) throws -> SessionSummary {
        try JSONDecoder().decode(SessionSummary.self, from: Data(contentsOf: file))
    }

    /// The most recent summary in `folder` (the last one written), or nil when there is none.
    public static func latest(in folder: URL = folder) -> URL? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return nil }
        return files
            .filter { $0.lastPathComponent.hasPrefix("sessao-") && $0.pathExtension == "json" }
            .max { first, second in
                let a = (try? first.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
                let b = (try? second.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
                return a == b ? first.lastPathComponent < second.lastPathComponent : a < b
            }
    }
}
