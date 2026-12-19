import Foundation

/// Hand-off folder between the share extension and the app. The extension only drops a small JSON file (and a copy
/// of a shared video); the app turns each one into a `RecipeImport` the next time it is active. Compiled into both targets.
enum RecipeInbox {
    static let appGroup = "group.com.wp7luuc385.body"

    /// One thing shared to Body: a link, some text, and/or a video file stored in `directory`.
    struct Pending: Codable, Equatable {
        var link: String = ""
        var text: String = ""
        var videoFile: String = ""
        var date: Date = .now
    }

    /// The App Group container when the entitlement is present; otherwise the app's own Application Support
    /// (the extension and the app then can't see each other's files, but in-app imports still work).
    static var directory: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("RecipeInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var pendingDirectory: URL {
        let dir = directory.appendingPathComponent("pending", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func add(_ item: Pending, in dir: URL? = nil) throws {
        let folder = dir ?? pendingDirectory
        let data = try JSONEncoder().encode(item)
        try data.write(to: folder.appendingPathComponent("\(UUID().uuidString).json"), options: .atomic)
    }

    /// Reads and removes every pending item, oldest first.
    static func takeAll(in dir: URL? = nil) -> [Pending] {
        let folder = dir ?? pendingDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var items: [Pending] = []
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file), let item = try? JSONDecoder().decode(Pending.self, from: data) {
                items.append(item)
            }
            try? FileManager.default.removeItem(at: file)
        }
        return items.sorted { $0.date < $1.date }
    }

    /// A fresh file name (and its URL) for a video copied into the inbox.
    static func newVideo(ext: String) -> (name: String, url: URL) {
        let name = "\(UUID().uuidString).\(ext.isEmpty ? "mov" : ext)"
        return (name, directory.appendingPathComponent(name))
    }

    static func videoURL(_ name: String) -> URL? {
        guard !name.isEmpty else { return nil }
        let url = directory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func removeVideo(_ name: String) {
        guard !name.isEmpty else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    /// First http(s) link in a piece of shared text.
    static func firstLink(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, range: range) {
            if let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") { return url }
        }
        return nil
    }
}
