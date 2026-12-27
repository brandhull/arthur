import Foundation

// Arthur's door to Emerson's notes. Emerson keeps plain markdown files; this
// reads and writes them with Emerson's own rules (the copies in `Emerson/`,
// which are never edited here). Everything is synchronous file work, so call it
// off the main thread.
//
// Paths in this API are relative to the notes folder ("Church/Talks.md"), which
// is stable across devices. The notes folder itself differs per device.

public struct EmersonNote: Identifiable, Hashable, Codable, Sendable {
    public let path: String         // relative: "Leapcure/Weekly/Week of 2026-11-22.md"
    public let title: String
    public let noteID: String?
    public let parentPath: String?  // the note this is a sub-note of
    public let folder: String       // real folder above it, "" at the top
    public let context: String      // "Leapcure › Weekly › Week of ..." for display
    public var id: String { path }
}

public struct EmersonFolder: Identifiable, Hashable, Sendable {
    public let path: String         // relative; "Inbox" when it doesn't exist yet
    public let display: String      // "Church › Meetings"
    public var id: String { path }
}

public struct EmersonTask: Identifiable, Hashable, Sendable {
    public let path: String
    public let index: Int           // which checkbox on the page, from 0
    public let text: String
    public let due: String?         // 2026-12-02
    public let noteTitle: String
    public let noteID: String?
    public let context: String
    public var id: String { "\(path)#\(index)" }
}

public enum EmersonError: LocalizedError {
    case missingFolder(String)
    case unreadable(String)
    case changed
    case badPath
    case emptyText

    public var errorDescription: String? {
        switch self {
        case .missingFolder(let p): return "Emerson's notes folder isn't there: \(p)"
        case .unreadable(let n): return "Couldn't read \(n). It may still be downloading from iCloud."
        case .changed: return "That note changed while you were looking at it. Refresh and try again."
        case .badPath: return "That isn't a note in Emerson's folder."
        case .emptyText: return "Nothing to add."
        }
    }
}

public final class EmersonNotes: @unchecked Sendable {
    public let root: String
    public static let inboxFolder = "Inbox"
    public static let dailyFolder = "Daily"
    private static let skippedTop: Set<String> = ["Recently Deleted", "Templates"]

    public init(root: String) {
        self.root = (root as NSString).standardizingPath
    }

    // MARK: Where the notes are (Mac)

    /// Emerson's notes folder on this Mac: the folder set in Emerson, else the
    /// iCloud container's Documents folder.
    public static func macDefaultRoot() -> String {
        let key = "notesFolder" as CFString, app = "com.brandonhull.emerson" as CFString
        if let set = CFPreferencesCopyAppValue(key, app) as? String, !set.isEmpty {
            return (set as NSString).expandingTildeInPath
        }
        return NSHomeDirectory() + "/Library/Mobile Documents/iCloud~com~brandonhull~emerson/Documents"
    }

    public var exists: Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: root, isDirectory: &dir) && dir.boolValue
    }

    // MARK: Reading

    /// One pass over the folder: every note with its words, plus how many files
    /// are iCloud placeholders still downloading.
    struct Scanned {
        var note: EmersonNote
        var text: String
        var locked: Bool
    }

    public struct Snapshot {
        public var notes: [EmersonNote]
        public var waitingToDownload: Int
    }

    func scan() throws -> (items: [Scanned], waiting: Int) {
        guard exists else { throw EmersonError.missingFolder(root) }
        let fm = FileManager.default
        var waiting = 0
        var files: [String] = []
        for rel in fm.enumerator(atPath: root)?.allObjects as? [String] ?? [] {
            let parts = rel.split(separator: "/").map(String.init)
            let name = parts.last ?? ""
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                // A placeholder: ask iCloud for the real file; it appears when it arrives.
                let real = String(name.dropFirst().dropLast(".icloud".count))
                if real.hasSuffix(".md"), !parts.dropLast().contains("_files"), !parts.contains(where: { $0.hasPrefix(".") && $0 != name }) {
                    let url = URL(fileURLWithPath: root + "/" + (parts.dropLast() + [real]).joined(separator: "/"))
                    try? fm.startDownloadingUbiquitousItem(at: url)
                    waiting += 1
                }
                continue
            }
            guard name.hasSuffix(".md"),
                  !parts.contains(where: { $0.hasPrefix(".") }),
                  !parts.dropLast().contains("_files"),
                  !Self.skippedTop.contains(parts[0]) else { continue }
            files.append(rel)
        }
        let known = Set(files.map { String($0.dropLast(3)) })
        var items: [Scanned] = []
        for rel in files {
            guard let text = Vault.read(root + "/" + rel) else { waiting += 1; continue }
            let base = (rel as NSString).deletingPathExtension
            let dir = (rel as NSString).deletingLastPathComponent
            let parent = (!dir.isEmpty && known.contains(dir)) ? dir + ".md" : nil
            let title = Library.title(of: text) ?? (base as NSString).lastPathComponent
            let note = EmersonNote(path: rel, title: title, noteID: Vault.noteID(of: text),
                                   parentPath: parent, folder: "", context: "")
            items.append(Scanned(note: note, text: text, locked: Vault.isLocked(text)))
        }
        // Titles, folders and display context need the parents known.
        let byPath = Dictionary(uniqueKeysWithValues: items.map { ($0.note.path, $0.note) })
        let resolved = items.map { item -> Scanned in
            var chain: [String] = []
            var top = item.note
            var seen = Set<String>()
            while let p = top.parentPath, let next = byPath[p], seen.insert(p).inserted {
                chain.insert(next.title, at: 0)
                top = next
            }
            let folder = (top.path as NSString).deletingLastPathComponent
            let folderNames = folder.isEmpty ? [] : folder.split(separator: "/").map(String.init)
            let context = (folderNames + chain).joined(separator: " › ")
            let n = item.note
            return Scanned(note: EmersonNote(path: n.path, title: n.title, noteID: n.noteID, parentPath: n.parentPath,
                                             folder: folder, context: context),
                           text: item.text, locked: item.locked)
        }
        return (resolved.sorted { $0.note.title.localizedCaseInsensitiveCompare($1.note.title) == .orderedAscending }, waiting)
    }

    /// Every note, for pickers and search. Daily notes are left out; they're
    /// reached by date.
    public func snapshot() throws -> Snapshot {
        let (items, waiting) = try scan()
        return Snapshot(notes: items.map(\.note).filter { $0.folder != Self.dailyFolder }, waitingToDownload: waiting)
    }

    /// The real folders (not sub-note folders), for "new document in a folder".
    public func folders() throws -> [EmersonFolder] {
        guard exists else { throw EmersonError.missingFolder(root) }
        let fm = FileManager.default
        var result: [EmersonFolder] = []
        for rel in fm.enumerator(atPath: root)?.allObjects as? [String] ?? [] {
            let parts = rel.split(separator: "/").map(String.init)
            guard !parts.contains(where: { $0.hasPrefix(".") || $0 == "_files" }),
                  !Self.skippedTop.contains(parts[0]), parts[0] != Self.dailyFolder else { continue }
            var dir: ObjCBool = false
            guard fm.fileExists(atPath: root + "/" + rel, isDirectory: &dir), dir.boolValue,
                  // A folder beside a note of its name holds that note's sub-notes.
                  !fm.fileExists(atPath: root + "/" + rel + ".md") else { continue }
            result.append(EmersonFolder(path: rel, display: parts.joined(separator: " › ")))
        }
        if !result.contains(where: { $0.path == Self.inboxFolder }) {
            result.append(EmersonFolder(path: Self.inboxFolder, display: Self.inboxFolder))
        }
        return result.sorted { $0.display.localizedCaseInsensitiveCompare($1.display) == .orderedAscending }
    }

    /// The notes listed under a note, in its folder of the same name.
    public func subNotes(of path: String) throws -> [EmersonNote] {
        try snapshot().notes.filter { $0.parentPath == path }
    }

    // MARK: Tasks

    /// Every open task that isn't under Completed, in every note except
    /// templates, locked notes and the Tasks documents' live views.
    public func openTasks() throws -> (tasks: [EmersonTask], waiting: Int) {
        let (items, waiting) = try scan()
        var tasks: [EmersonTask] = []
        for item in items where !item.locked {
            for t in TaskLines.entries(item.text.components(separatedBy: "\n")) where !t.done && !t.inCompleted {
                tasks.append(EmersonTask(path: item.note.path, index: t.index, text: t.text, due: t.due,
                                         noteTitle: item.note.title, noteID: item.note.noteID, context: item.note.context))
            }
        }
        return (tasks, waiting)
    }

    public func toggle(_ task: EmersonTask) throws {
        try rewrite(task.path) { lines in
            guard let now = TaskLines.find(lines, index: task.index, text: task.text) else { throw EmersonError.changed }
            TaskLines.toggle(&lines, index: now)
        }
    }

    public func setText(_ task: EmersonTask, to words: String) throws {
        try rewrite(task.path) { lines in
            guard let now = TaskLines.find(lines, index: task.index, text: task.text) else { throw EmersonError.changed }
            TaskLines.setText(&lines, index: now, to: words)
        }
    }

    public func setDue(_ task: EmersonTask, to day: String?) throws {
        try rewrite(task.path) { lines in
            guard let now = TaskLines.find(lines, index: task.index, text: task.text) else { throw EmersonError.changed }
            TaskLines.setDue(&lines, index: now, to: day)
        }
    }

    /// Adds a task to a note, or, with none given, to the daily note of its due
    /// day (today if it has none), as Emerson's own add_task does.
    public func addTask(_ text: String, due: String?, to note: String?) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw EmersonError.emptyText }
        let path: String
        if let note { path = note } else { path = try dailyNote(due ?? Day.today) }
        try rewrite(path) { TaskLines.add(&$0, text: text, due: due) }
    }

    // MARK: Writing words

    /// Adds markdown as its own paragraph at the end of a note, above Completed.
    public func append(_ markdown: String, to note: String) throws {
        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw EmersonError.emptyText }
        try rewrite(note) { lines in
            TaskLines.appendParagraph(markdown.trimmingCharacters(in: .newlines).components(separatedBy: "\n"), to: &lines)
        }
    }

    /// Makes a note in a folder (Inbox if none) and returns its relative path.
    @discardableResult
    public func createNote(title: String, body: String, in folder: String?) throws -> String {
        guard exists else { throw EmersonError.missingFolder(root) }
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = typed.isEmpty ? "Untitled" : typed
        let rel = try safe(folder.flatMap { $0.isEmpty ? nil : $0 } ?? Self.inboxFolder)
        let dir = rel.isEmpty ? root : root + "/" + rel
        try Coordinated.makeDirectory(dir, intermediate: true)
        let file = Library.free(Library.fileName(name), in: dir)
        let text = Library.blank(titled: name) + (body.isEmpty ? "" : body.trimmingCharacters(in: .newlines) + "\n")
        try Library.write(text, to: "\(dir)/\(file).md")
        return rel.isEmpty ? "\(file).md" : "\(rel)/\(file).md"
    }

    /// Makes a sub-note under a note, lists it at the end of the parent, and
    /// returns its relative path.
    @discardableResult
    public func createSubNote(title: String, body: String, under parent: String) throws -> String {
        let parentPath = try full(parent)
        let row = try Library.newSubPage(title, under: parentPath)
        // The new file is named from the row Emerson's rules wrote.
        let folder = String(parent.dropLast(3))
        let name = row.components(separatedBy: "](").last.map { String($0.dropLast()) }?.removingPercentEncoding
            .map { ($0 as NSString).lastPathComponent } ?? ""
        let rel = folder + "/" + name
        if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try rewrite(rel) { TaskLines.appendParagraph(body.trimmingCharacters(in: .newlines).components(separatedBy: "\n"), to: &$0) }
        }
        try rewrite(parent) { TaskLines.appendParagraph([row], to: &$0) }
        return rel
    }

    // MARK: Daily notes

    /// The day's note path, made (empty, with a header) if there isn't one.
    @discardableResult
    public func dailyNote(_ day: String) throws -> String {
        guard Day.date(day) != nil else { throw EmersonError.badPath }
        guard exists else { throw EmersonError.missingFolder(root) }
        let rel = "\(Self.dailyFolder)/\(day).md"
        if !FileManager.default.fileExists(atPath: root + "/" + rel) {
            try Coordinated.makeDirectory(root + "/" + Self.dailyFolder, intermediate: true)
            try Library.write(Library.blank(titled: day), to: root + "/" + rel)
        }
        return rel
    }

    /// What the day's note says under its header; empty if there is no note.
    public func dailyBody(_ day: String) throws -> String {
        guard Day.date(day) != nil else { throw EmersonError.badPath }
        let path = root + "/\(Self.dailyFolder)/\(day).md"
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        guard let text = Vault.read(path) else { throw EmersonError.unreadable("\(day).md") }
        return Self.body(of: text)
    }

    /// Replaces the day's words, under the header as it is. `was` is what
    /// `dailyBody` returned when editing began; if the note says something else
    /// now the edit goes into a note beside it rather than over the change.
    public func saveDailyBody(_ day: String, body: String, was: String) throws -> Bool {
        let rel = try dailyNote(day)
        let result = try Library.save(body, to: root + "/" + rel, was: was)
        if case .conflict = result { return false }
        return true
    }

    public func appendToDaily(_ day: String, markdown: String) throws {
        try append(markdown, to: try dailyNote(day))
    }

    // MARK: Pictures

    /// Keeps a picture beside a note (in `<note>/_files/`) and puts its row at
    /// the end of the note.
    public func appendPicture(_ data: Data, named name: String, to note: String) throws {
        let path = try full(note)
        let row = try Attachments.keep(data, named: name, for: path)
        try rewrite(note) { TaskLines.appendParagraph([row], to: &$0) }
    }

    // MARK: Links

    /// A link that opens the note in Emerson.
    public static func link(forNoteID id: String) -> URL? {
        URL(string: "emerson://note/\(id)")
    }

    // MARK: Plumbing

    static func body(of text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        let start = TaskLines.bodyStart(lines)
        return lines[start...].joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    func full(_ rel: String) throws -> String {
        let cleaned = try safe(rel)
        return root + "/" + cleaned
    }

    /// A relative path that stays inside the notes folder.
    func safe(_ rel: String) throws -> String {
        let parts = rel.split(separator: "/").map(String.init)
        guard !parts.contains(".."), !parts.contains(where: { $0.isEmpty }) || parts.isEmpty else { throw EmersonError.badPath }
        return parts.joined(separator: "/")
    }

    /// Reads a note, lets `change` edit its lines, and writes it back only if
    /// something changed. The header lines are never touched here.
    private func rewrite(_ rel: String, _ change: (inout [String]) throws -> Void) throws {
        let path = try full(rel)
        guard let text = Vault.read(path) else { throw EmersonError.unreadable((rel as NSString).lastPathComponent) }
        guard !(Vault.isLocked(text) && Vault.isSealed(text)) else { throw EmersonError.unreadable((rel as NSString).lastPathComponent) }
        var lines = text.components(separatedBy: "\n")
        try change(&lines)
        let new = lines.joined(separator: "\n")
        if new != text { try Library.write(new, to: path) }
    }
}
