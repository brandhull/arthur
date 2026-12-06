import Foundation

/// Per-device choices about Emerson: whether Arthur uses it, and where its
/// notes folder is. Kept in a small file in Arthur's support folder, not in
/// the iCloud-synced Config, so turning it on for the Mac doesn't turn it on
/// for an iPhone that hasn't picked its folder yet. Arthur-Mac and ArthurBar
/// share the file; iPhone and iPad each have their own.
public enum EmersonLocation {
    struct Saved: Codable {
        var backend: NotesBackendKind?
        var path: String?        // a folder chosen on the Mac
        var bookmark: Data?      // a folder chosen on iPhone/iPad
    }

    private static var file: URL { Config.supportDir.appendingPathComponent("emerson-local.json") }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var openedBookmark: URL?

    static func load() -> Saved {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    static func save(_ saved: Saved) {
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: file, options: .atomic) }
    }

    /// Which place this device reads and writes notes. Craft until switched.
    public static var backend: NotesBackendKind {
        get {
            #if DEBUG
            // Lets a debug build run on Emerson without changing the saved choice.
            if let forced = ProcessInfo.processInfo.environment["ARTHUR_NOTES_BACKEND"],
               let kind = NotesBackendKind(rawValue: forced) { return kind }
            #endif
            return load().backend ?? .craft
        }
        set { var s = load(); s.backend = newValue; save(s) }
    }

    /// Where the notes folder is on this device, nil if none is chosen or
    /// reachable. In debug builds ARTHUR_EMERSON_FOLDER wins, so Arthur can be
    /// pointed at a throwaway copy without touching any saved choice.
    public static func root() -> String? {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["ARTHUR_EMERSON_FOLDER"], !override.isEmpty {
            return (override as NSString).expandingTildeInPath
        }
        #endif
        let saved = load()
        if let bookmark = saved.bookmark, let url = open(bookmark) { return url.path }
        if let path = saved.path, !path.isEmpty { return path }
        #if os(macOS)
        return EmersonNotes.macDefaultRoot()
        #else
        return nil
        #endif
    }

    /// Whether the folder is one the user picked (rather than the Mac's default).
    public static var isChosen: Bool {
        let s = load()
        return s.bookmark != nil || !(s.path ?? "").isEmpty
    }

    /// Remembers a folder the user picked. On iPhone and iPad the picked URL
    /// is security-scoped, so a bookmark is kept and opened on later launches.
    public static func choose(_ url: URL) throws {
        var s = load()
        #if os(iOS)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        s.bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        s.path = nil
        lock.lock(); openedBookmark?.stopAccessingSecurityScopedResource(); openedBookmark = nil; lock.unlock()
        #else
        s.path = url.path
        s.bookmark = nil
        #endif
        save(s)
    }

    /// Goes back to the default folder (the Mac) or to none (iPhone and iPad).
    public static func clearChoice() {
        var s = load(); s.path = nil; s.bookmark = nil; save(s)
        lock.lock(); openedBookmark?.stopAccessingSecurityScopedResource(); openedBookmark = nil; lock.unlock()
    }

    private static func open(_ bookmark: Data) -> URL? {
        lock.lock(); defer { lock.unlock() }
        if let openedBookmark { return openedBookmark }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        _ = url.startAccessingSecurityScopedResource()
        openedBookmark = url
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            var s = load(); s.bookmark = fresh; save(s)
        }
        return url
    }
}
