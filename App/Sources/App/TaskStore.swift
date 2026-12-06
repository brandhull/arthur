import Foundation
import ArthurKit
import SwiftUI

@MainActor
final class TaskStore: ObservableObject {
    @Published var tasks: [CraftTask] = []
    @Published var filter: TaskFilter = .all
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var config: Config = Config.load()

    // Daily note: the current note is fetched read-only from Craft; new text
    // is appended explicitly via the "Add" button rather than autosaved as you
    // type (per Brandon's UX feedback — replaces the earlier always-editable
    // autosave box).
    @Published var dailyNoteContent: String = ""
    @Published var dailyNoteLoading = false
    @Published var dailyNoteSaving = false

    // Rocks: same fetched-read-only-by-default pattern as the daily note,
    // plus a full edit/replace flow the daily note also gets (see
    // saveDailyNote below) — Brandon wants to edit both in place, not just
    // append to them.
    @Published var rocksContent: String = ""
    @Published var rocksLoading = false
    @Published var rocksSaving = false

    /// Craft only now: Rocks stays on Craft whichever backend the rest uses.
    private var client: CraftClient { CraftClient(url: config.craftLink) }

    /// Where tasks, the daily note and captures live on this device.
    private var backend: NotesBackend { config.notesBackend() }

    private var usingEmerson: Bool { EmersonLocation.backend == .emerson }

    private var notConfiguredMessage: String {
        NotesBackendError.notConfigured(EmersonLocation.backend).localizedDescription
    }

    /// Craft understands "today"; Emerson's files are named by the date.
    private var todayKey: String { usingEmerson ? Self.isoDay(Date()) : "today" }

    /// What the daily note said when the user started editing, so a change
    /// made elsewhere meanwhile isn't written over.
    private var dailyNoteBaseline: String?

    func beginEditingDailyNote() { dailyNoteBaseline = dailyNoteContent }

    // MARK: - Watching Emerson's folder

    private var watcher: EmersonWatcher?

    /// Emerson syncs in seconds, so while Emerson is on, a change in its
    /// folder (from another device or app) reloads the tasks and daily note.
    /// Called on every refresh; it only does work when the folder or the
    /// backend has changed.
    private func ensureWatcher() {
        guard usingEmerson, let root = EmersonLocation.root() else {
            watcher?.stop()
            watcher = nil
            return
        }
        if watcher?.folder == root { return }
        watcher?.stop()
        watcher = EmersonWatcher(folder: root) { [weak self] in
            Task { await self?.changedOnDisk() }
        }
    }

    /// A quiet reload: no spinner, no error alerts, and the daily note is left
    /// alone while it is being edited.
    private func changedOnDisk() async {
        await refresh(quiet: true)
        if dailyNoteBaseline == nil { await loadDailyNote(quiet: true) }
    }

    private var cloudConfigObserver: NSObjectProtocol?

    init() {
        // Kicks off an initial fetch of whatever's already in iCloud —
        // best-effort/async per Apple's docs, not guaranteed to complete
        // before this returns, which is exactly why the observer below
        // matters: if the true cloud value arrives a moment after this
        // cold launch's own Config.load() already ran, the
        // didChangeExternally notification is what actually picks it up
        // rather than it silently sitting unread until next launch.
        Config.synchronizeCloud()
        cloudConfigObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            // The closure is nonisolated even though it runs on the main
            // queue, so hop onto the main actor explicitly.
            Task { @MainActor in self?.reloadConfig() }
        }
    }

    deinit {
        if let cloudConfigObserver {
            NotificationCenter.default.removeObserver(cloudConfigObserver)
        }
    }

    /// Guards the scenePhase-triggered refetch in AgendaView — same
    /// staleness-gate idea as DocumentStore.refreshIfStale. Without this,
    /// every `.active` transition re-ran refresh()+loadDailyNote()+
    /// loadRocks() (three Craft round-trips) unconditionally, and on Mac
    /// specifically, scenePhase flips to `.active` on every window refocus,
    /// not just a cold launch or a return from the background the way it
    /// does on iOS. With Arthur meant to stay open all day and get
    /// alt-tabbed in and out of constantly, that was a refetch on every
    /// single click back into the window — most of which land seconds or
    /// minutes apart, well within any reasonable staleness window.
    private var lastActiveRefresh: Date?

    /// Mirrors DocumentStore.refreshIfStale's signature/naming on purpose —
    /// same pattern, same reason to exist.
    func refreshIfStale(maxAge: TimeInterval = 90) async {
        if let lastActiveRefresh, Date().timeIntervalSince(lastActiveRefresh) < maxAge { return }
        lastActiveRefresh = Date()
        await refreshWithTimeoutRetry()
    }

    /// Resuming from the lock screen or another app sometimes lands right in
    /// a brief window where the network path isn't back up yet (cellular/
    /// Wi-Fi still reassociating) — the very first request fired at that
    /// exact instant can fail with a timeout even though the same request a
    /// couple seconds later succeeds fine. Brandon saw this as an
    /// intermittent "Something went wrong / The request timed out" alert
    /// specifically right after unlocking or switching back to Arthur on
    /// iPhone. One silent retry after a short delay absorbs that race
    /// instead of surfacing a scary alert for what's really a non-issue a
    /// couple seconds later — a second real failure (or any non-timeout
    /// error) still surfaces normally. Scoped to this auto-triggered resume
    /// path only, not forceSync/pull-to-refresh, which should keep failing
    /// loudly and immediately since those are explicit user actions.
    private func refreshWithTimeoutRetry() async {
        errorMessage = nil
        await refresh()
        await loadDailyNote()
        await loadRocks()
        guard let message = errorMessage, message.localizedCaseInsensitiveContains("timed out") else { return }
        errorMessage = nil
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        await refresh()
        await loadDailyNote()
        await loadRocks()
    }

    /// Due date first (earliest/most-overdue first — this is what makes the
    /// overdue ones surface at the top instead of being scattered through
    /// today's tasks), then folder name alphabetically within a given date,
    /// per Brandon's request. Tasks with no date reaching this filter isn't
    /// actually possible today (both Today and Tomorrow already require
    /// taskDate to be non-nil in TaskBucketing.matches), but nil dates sort
    /// last rather than crashing an unwrap if that ever changes.
    var filteredTasks: [CraftTask] {
        tasks
            .filter { !$0.done && TaskBucketing.matches($0, filter: filter) }
            .sorted { a, b in
                switch (a.taskDate, b.taskDate) {
                case let (da?, db?) where da != db: return da < db
                case (nil, .some): return false
                case (.some, nil): return true
                default:
                    return (a.containerTitle ?? "").localizedCaseInsensitiveCompare(b.containerTitle ?? "") == .orderedAscending
                }
            }
    }

    func reloadConfig() {
        config = Config.load()
    }

    func refresh(quiet: Bool = false) async {
        ensureWatcher()
        guard config.notesConfigured else {
            if !quiet { errorMessage = notConfiguredMessage }
            return
        }
        if !quiet {
            isLoading = true
            errorMessage = nil
        }
        defer { isLoading = false }
        do {
            // "all", not active+upcoming+inbox merged — those three only
            // return a task if it has a schedule/deadline date (active/
            // upcoming) or lives in Craft's bare inbox specifically. Tasks
            // sitting in regular documents with no date fell through all
            // three gaps entirely, which is why "All" was showing far fewer
            // tasks than Brandon actually has in Craft.
            tasks = try await backend.listTasks()
        } catch {
            if !quiet { errorMessage = error.localizedDescription }
        }
    }

    func toggleDone(_ task: CraftTask) {
        guard let idx = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let previousDone = tasks[idx].done
        let newDone = !previousDone
        tasks[idx].done = newDone
        Task {
            do {
                try await backend.setTaskDone(task, done: newDone)
                if usingEmerson { await refresh() }
            } catch {
                handleTaskWriteFailure(taskId: task.id, error: error) {
                    if let revertIdx = tasks.firstIndex(where: { $0.id == task.id }) {
                        tasks[revertIdx].done = previousDone
                    }
                }
            }
        }
    }

    /// `tasks list` doesn't expose whether a task's document is in Craft's
    /// trash — the only way Arthur finds out is when a write against it
    /// fails. Rather than just reverting the optimistic UI change and
    /// leaving the (permanently broken) task sitting in the list, drop it
    /// from `tasks` entirely once we learn this — same end result Brandon
    /// gets for done tasks (filtered out of view), just discovered
    /// reactively instead of up front. `revertIfNotTrashed` still runs for
    /// any other kind of failure (network blip, etc.), where the task is
    /// still valid and the UI should just show its prior state again.
    private func handleTaskWriteFailure(taskId: String, error: Error, revertIfNotTrashed: () -> Void) {
        let isTrashed = error.localizedDescription.localizedCaseInsensitiveContains("trash")
        if isTrashed {
            tasks.removeAll { $0.id == taskId }
            errorMessage = "That task's document is in Craft's trash, so it's been removed from this list. Restore it in Craft to bring it back."
        } else {
            revertIfNotTrashed()
            errorMessage = error.localizedDescription
        }
    }

    /// Fetches the Craft deep link for one task on demand (long-press "open in
    /// Craft" gesture) rather than prefetching it for every task on refresh.
    func clickableLink(for task: CraftTask) async -> URL? {
        if let cached = task.clickableLink, let url = URL(string: cached) { return url }
        do {
            return try await backend.link(for: task)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func updateText(_ task: CraftTask, newText: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let previousText = tasks[idx].text
        tasks[idx].text = newText
        Task {
            do {
                try await backend.updateTaskText(task, markdown: newText)
                if usingEmerson { await refresh() }
            } catch {
                handleTaskWriteFailure(taskId: task.id, error: error) {
                    if let revertIdx = tasks.firstIndex(where: { $0.id == task.id }) {
                        tasks[revertIdx].text = previousText
                    }
                }
            }
        }
    }

    /// Only updates `scheduleDate` — Arthur's inline picker edits the one
    /// date shown in the row (schedule, falling back to deadline only for
    /// display via `taskDate`), and `updateTaskSchedule` only has a
    /// `--schedule` flag to begin with (confirmed live against the real
    /// Craft API; no separate deadline-update path was tested or needed).
    func updateDueDate(_ task: CraftTask, newDate: Date) {
        guard let idx = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let previousDate = tasks[idx].scheduleDate
        tasks[idx].scheduleDate = newDate
        Task {
            do {
                try await backend.updateTaskDue(task, day: Self.isoDay(newDate))
                if usingEmerson { await refresh() }
            } catch {
                handleTaskWriteFailure(taskId: task.id, error: error) {
                    if let revertIdx = tasks.firstIndex(where: { $0.id == task.id }) {
                        tasks[revertIdx].scheduleDate = previousDate
                    }
                }
            }
        }
    }

    /// Adds a task and refreshes. Throws on failure so the caller can keep the
    /// text (or queue it when the device is offline).
    func addTaskNow(text: String, dueDate: Date?, destination: InboxDestination?) async throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let schedule = dueDate.map { Self.isoDay($0) }
        try await backend.addTask(text: text, due: schedule, destinationId: destination?.id)
        await refresh()
    }

    static func isoDay(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = .current
        return f.string(from: date)
    }

    // MARK: - Daily note

    func loadDailyNote(quiet: Bool = false) async {
        guard config.notesConfigured else {
            if !quiet { errorMessage = notConfiguredMessage }
            return
        }
        if !quiet { dailyNoteLoading = true }
        defer { dailyNoteLoading = false }
        do {
            let fresh = try await backend.dailyNote(day: todayKey)
            if fresh != dailyNoteContent { dailyNoteContent = fresh }
        } catch {
            if !quiet { errorMessage = error.localizedDescription }
        }
    }

    /// Set when the last `appendToDailyNote` failed only because the device is
    /// clearly offline, so the caller can queue it.
    private(set) var lastAppendWasOffline = false

    /// Appends `text` to today's note (the "Add" button flow), then reloads
    /// the displayed content so it reflects what's actually in Craft.
    func appendToDailyNote(_ text: String) async -> String? {
        lastAppendWasOffline = false
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard config.notesConfigured else { return notConfiguredMessage }
        dailyNoteSaving = true
        defer { dailyNoteSaving = false }
        do {
            try await backend.appendToDailyNote(day: todayKey, markdown: trimmed)
        } catch {
            lastAppendWasOffline = isClearlyOffline(error)
            return error.localizedDescription
        }
        await loadDailyNote()
        return nil
    }

    /// Replaces the whole daily note's content — Reflection's "Edit" flow,
    /// as opposed to appendToDailyNote's "Add" flow above. Returns whether
    /// the save went through, so the caller can keep the user's draft open
    /// on failure instead of discarding it.
    func saveDailyNote(_ newContent: String) async -> Bool {
        dailyNoteSaving = true
        defer { dailyNoteSaving = false }
        do {
            try await backend.saveDailyNote(day: todayKey, markdown: newContent,
                                            was: dailyNoteBaseline ?? dailyNoteContent)
            dailyNoteContent = newContent
            dailyNoteBaseline = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Clears any stale error before syncing, so a message from a previous
    /// failure doesn't linger and get misread as describing this attempt —
    /// and so a real failure here isn't silently masked by the other call's
    /// success (both refresh() and loadDailyNote() write to the same
    /// errorMessage; whichever fails last wins, which is fine since this
    /// button's whole point is "did *this* sync work or not").
    func forceSync() async {
        errorMessage = nil
        lastActiveRefresh = Date()
        await refresh()
        await loadDailyNote()
        // Rocks was missing here — a manual pull-to-refresh silently left
        // Rocks stale while refreshing everything else, unlike cold launch
        // and the scenePhase-active refetch, which both already include it.
        await loadRocks()
    }

    // MARK: - Rocks

    func loadRocks() async {
        guard config.isConfigured else {
            // Rocks is the one thing that stays on Craft; with Emerson on and no
            // Craft link there is simply nothing to load, which isn't an error.
            if !usingEmerson { errorMessage = CraftError.notConfigured.localizedDescription }
            return
        }
        rocksLoading = true
        defer { rocksLoading = false }
        do {
            rocksContent = try await rocksDocumentOperation { try await client.pageMarkdown(rootBlockId: $0) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Returns whether the save went through — see saveDailyNote.
    func saveRocks(_ newContent: String) async -> Bool {
        rocksSaving = true
        defer { rocksSaving = false }
        do {
            try await rocksDocumentOperation { try await client.replacePageContent(rootBlockId: $0, markdown: newContent) }
            rocksContent = newContent
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Resolves "Rocks" in the "Personal" folder once and caches the id in
    /// Config so Arthur doesn't re-search the folder on every launch. If an
    /// operation using the cached id fails (doc renamed/moved since it was
    /// cached), clears the cache and retries once with a fresh resolve
    /// before giving up — so a stale cache degrades to one extra round-trip
    /// rather than a permanent failure.
    private func rocksDocumentOperation<T>(_ operation: (String) async throws -> T) async throws -> T {
        let docId: String
        if let cached = config.rocksDocumentId {
            docId = cached
        } else {
            docId = try await client.resolveDocument(title: "Rocks", folder: "Personal")
            config.rocksDocumentId = docId
            config.save()
        }
        do {
            return try await operation(docId)
        } catch {
            config.rocksDocumentId = nil
            let freshId = try await client.resolveDocument(title: "Rocks", folder: "Personal")
            config.rocksDocumentId = freshId
            config.save()
            return try await operation(freshId)
        }
    }
}
