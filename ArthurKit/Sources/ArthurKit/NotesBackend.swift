import Foundation

/// Where Arthur's tasks, daily note and captured text live: Craft (through its
/// MCP link) or Emerson (plain markdown files). Both are reached through
/// `NotesBackend`, so the screens don't care which is on.
public enum NotesBackendKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case craft, emerson
    public var id: String { rawValue }
    public var label: String { self == .craft ? "Craft" : "Emerson" }
}

public enum NotesBackendError: LocalizedError {
    /// The edit was kept, but beside the note, because the note changed meanwhile.
    case savedAsCopy(String)
    case notConfigured(NotesBackendKind)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .savedAsCopy(let what): return "\(what) changed on another device while you were editing. Your edit was saved as a separate note beside it."
        case .notConfigured(.craft): return CraftError.notConfigured.localizedDescription
        case .notConfigured(.emerson): return "No Emerson notes folder chosen. Open Settings to choose it."
        case .unsupported(let what): return what
        }
    }
}

/// Everything the Tasks, Reflection and Quick Capture screens (and ArthurBar)
/// ask of the place notes live. Ids are whatever the backend uses: Craft block
/// ids, or for Emerson a note's path inside the notes folder.
public protocol NotesBackend: Sendable {
    var kind: NotesBackendKind { get }

    // Tasks
    func listTasks() async throws -> [CraftTask]
    func setTaskDone(_ task: CraftTask, done: Bool) async throws
    func updateTaskText(_ task: CraftTask, markdown: String) async throws
    func updateTaskDue(_ task: CraftTask, day: String) async throws
    /// Where an app link for the task goes, if it has one.
    func link(for task: CraftTask) async throws -> URL?
    /// `destinationId` is an inbox note; nil means the backend's default place.
    func addTask(text: String, due: String?, destinationId: String?) async throws

    // Daily note (the Reflection tab)
    func dailyNote(day: String) async throws -> String
    func saveDailyNote(day: String, markdown: String, was: String) async throws
    func appendToDailyNote(day: String, markdown: String) async throws

    // Pages and folders (Quick Capture)
    func listDocuments() async throws -> [CraftDocument]
    func subPages(of id: String) async throws -> [CraftClient.CraftBlock]
    func listFolders() async throws -> [CraftFolder]
    func append(toDocument id: String, markdown: String) async throws
    func createDocument(title: String, folderId: String?) async throws -> String
    func appendImage(toDocument id: String, jpeg: Data) async throws
}

public extension Config {
    /// The backend this device uses now.
    func notesBackend() -> NotesBackend {
        switch EmersonLocation.backend {
        case .craft: return CraftNotesBackend(url: craftLink)
        case .emerson: return EmersonNotesBackend(root: EmersonLocation.root())
        }
    }

    /// Whether the chosen backend is ready: a Craft link, or a notes folder.
    var notesConfigured: Bool {
        switch EmersonLocation.backend {
        case .craft: return isConfigured
        case .emerson: return EmersonLocation.root() != nil
        }
    }

    /// Inbox notes for the chosen backend.
    var activeInboxes: [InboxDestination] {
        EmersonLocation.backend == .emerson ? emersonInboxes : inboxes
    }

    var activeDefaultInbox: InboxDestination? {
        switch EmersonLocation.backend {
        case .craft: return defaultInbox
        case .emerson: return emersonInboxes.first { $0.id == emersonDefaultInboxId }
        }
    }
}

// MARK: - Craft

/// Today's behavior, unchanged, behind the common interface.
public struct CraftNotesBackend: NotesBackend {
    public let url: String
    public var kind: NotesBackendKind { .craft }
    public init(url: String) { self.url = url }
    private var client: CraftClient { CraftClient(url: url) }

    public func listTasks() async throws -> [CraftTask] { try await client.listTasks(scope: "all") }
    public func setTaskDone(_ task: CraftTask, done: Bool) async throws {
        try await client.setTaskState(id: task.id, state: done ? "done" : "todo")
    }
    public func updateTaskText(_ task: CraftTask, markdown: String) async throws {
        try await client.updateTaskText(id: task.id, markdown: markdown)
    }
    public func updateTaskDue(_ task: CraftTask, day: String) async throws {
        try await client.updateTaskSchedule(id: task.id, date: day)
    }
    public func link(for task: CraftTask) async throws -> URL? {
        if let cached = task.clickableLink, let url = URL(string: cached) { return url }
        return URL(string: try await client.clickableLink(forBlockId: task.id))
    }
    public func addTask(text: String, due: String?, destinationId: String?) async throws {
        try await client.addTask(markdown: text, schedule: due, deadline: nil, destinationBlockId: destinationId)
    }
    public func dailyNote(day: String) async throws -> String { try await client.dailyNoteMarkdown(day: day) }
    public func saveDailyNote(day: String, markdown: String, was: String) async throws {
        try await client.replaceDailyNoteContent(day: day, markdown: markdown)
    }
    public func appendToDailyNote(day: String, markdown: String) async throws {
        try await client.appendBlocksToDailyNote(day: day, markdown: markdown)
    }
    public func listDocuments() async throws -> [CraftDocument] { try await client.listAllDocuments() }
    public func subPages(of id: String) async throws -> [CraftClient.CraftBlock] { try await client.subPages(of: id) }
    public func listFolders() async throws -> [CraftFolder] { try await client.listFolders() }
    public func append(toDocument id: String, markdown: String) async throws {
        try await client.appendBlocks(pageId: id, markdown: markdown)
    }
    public func createDocument(title: String, folderId: String?) async throws -> String {
        try await client.createDocument(title: title, folderId: folderId)
    }
    public func appendImage(toDocument id: String, jpeg: Data) async throws {
        try await client.appendImage(pageId: id, jpeg: jpeg)
    }
}

// MARK: - Emerson

/// Emerson's markdown files. Ids are note paths inside the notes folder.
public struct EmersonNotesBackend: NotesBackend {
    public let root: String?
    public var kind: NotesBackendKind { .emerson }
    public init(root: String?) { self.root = root }

    private func notes() throws -> EmersonNotes {
        guard let root else { throw NotesBackendError.notConfigured(.emerson) }
        return EmersonNotes(root: root)
    }

    /// File work runs off the caller's thread.
    private func work<T: Sendable>(_ body: @escaping @Sendable (EmersonNotes) throws -> T) async throws -> T {
        let notes = try notes()
        return try await Task.detached(priority: .userInitiated) { try body(notes) }.value
    }

    /// A task is its note and its place in it; the words come with it so the
    /// right line is found again even if the note changed meanwhile.
    private static func emersonTask(_ task: CraftTask) throws -> EmersonTask {
        guard let hash = task.id.lastIndex(of: "#"), let index = Int(task.id[task.id.index(after: hash)...]) else {
            throw EmersonError.badPath
        }
        let path = String(task.id[..<hash])
        let due = task.scheduleDate.map { Day.string($0) }
        return EmersonTask(path: path, index: index, text: task.text, due: due,
                           noteTitle: task.containerTitle ?? "", noteID: task.containerId, context: "")
    }

    public func listTasks() async throws -> [CraftTask] {
        try await work { notes in
            try notes.openTasks().tasks.map { t in
                CraftTask(id: t.id, text: t.text, done: false, containerTitle: t.noteTitle, containerId: t.noteID,
                          scheduleDate: t.due.flatMap { Day.date($0) }, deadlineDate: nil,
                          clickableLink: t.noteID.flatMap { EmersonNotes.link(forNoteID: $0)?.absoluteString })
            }
        }
    }

    public func setTaskDone(_ task: CraftTask, done: Bool) async throws {
        // An open task listed here is only ever being checked; unchecking one
        // that was just checked is found again in the Completed section by Emerson's rules.
        let t = try Self.emersonTask(task)
        try await work { try $0.toggle(t) }
    }

    public func updateTaskText(_ task: CraftTask, markdown: String) async throws {
        let t = try Self.emersonTask(task)
        try await work { try $0.setText(t, to: markdown) }
    }

    public func updateTaskDue(_ task: CraftTask, day: String) async throws {
        let t = try Self.emersonTask(task)
        try await work { try $0.setDue(t, to: day) }
    }

    public func link(for task: CraftTask) async throws -> URL? {
        task.clickableLink.flatMap(URL.init(string:))
    }

    public func addTask(text: String, due: String?, destinationId: String?) async throws {
        try await work { try $0.addTask(text, due: due, to: destinationId) }
    }

    public func dailyNote(day: String) async throws -> String { try await work { try $0.dailyBody(day) } }

    public func saveDailyNote(day: String, markdown: String, was: String) async throws {
        let saved = try await work { try $0.saveDailyBody(day, body: markdown, was: was) }
        if !saved { throw NotesBackendError.savedAsCopy("The daily note") }
    }

    public func appendToDailyNote(day: String, markdown: String) async throws {
        try await work { try $0.appendToDaily(day, markdown: markdown) }
    }

    /// Top-level notes, as Craft's document list is; sub-notes come from `subPages`.
    public func listDocuments() async throws -> [CraftDocument] {
        try await work { notes in
            try notes.snapshot().notes.filter { $0.parentPath == nil }
                .map { CraftDocument(id: $0.path, title: $0.title, folder: $0.context.isEmpty ? nil : $0.context) }
        }
    }

    public func subPages(of id: String) async throws -> [CraftClient.CraftBlock] {
        try await work { notes in
            try notes.subNotes(of: id).map { CraftClient.CraftBlock(id: $0.path, markdown: $0.title) }
        }
    }

    public func listFolders() async throws -> [CraftFolder] {
        try await work { notes in
            try notes.folders().map { CraftFolder(id: $0.path, name: ($0.path as NSString).lastPathComponent, path: $0.display) }
        }
    }

    public func append(toDocument id: String, markdown: String) async throws {
        try await work { try $0.append(markdown, to: id) }
    }

    public func createDocument(title: String, folderId: String?) async throws -> String {
        try await work { try $0.createNote(title: title, body: "", in: folderId) }
    }

    public func appendImage(toDocument id: String, jpeg: Data) async throws {
        let name = "Clip \(Day.today) \(UUID().uuidString.prefix(6)).jpg"
        try await work { try $0.appendPicture(jpeg, named: name, to: id) }
    }
}
