import XCTest
@testable import ArthurKit

/// Runs against a small invented folder built in a temp directory, never the real notes.
final class EmersonNotesTests: XCTestCase {
    var root: String!
    var notes: EmersonNotes!

    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "emerson-test-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        notes = EmersonNotes(root: root)
        try put("Church/Talks.md", header(id: "AAAAAAAA-0000-0000-0000-000000000001", title: "Talks", extra: ["starred: true"]) + """
        Some words.

        - [ ] Write the outline <!-- due: 2026-12-02 -->
        - [ ] Pick a hymn

        [Sub talk](Talks/Sub%20talk.md)

        #### Completed

        - [x] Old thing <!-- from:  -->
        """)
        try put("Church/Talks/Sub talk.md", header(id: "AAAAAAAA-0000-0000-0000-000000000002", title: "Sub talk") + "- [ ] Nested task\n")
        try put("Templates/Weekly.md", header(id: "AAAAAAAA-0000-0000-0000-000000000003", title: "Weekly") + "- [ ] Template task\n")
        try put("Recently Deleted/Gone.md", header(id: "AAAAAAAA-0000-0000-0000-000000000004", title: "Gone") + "- [ ] Deleted task\n")
        try put("Inbox/Idea.md", header(id: "AAAAAAAA-0000-0000-0000-000000000005", title: "Idea") + "Plain.\n")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: root)
    }

    func header(id: String, title: String, extra: [String] = []) -> String {
        (["---", "id: \(id)", "created: 2026-05-27T14:00:00Z", "title: \"\(title)\""] + extra + ["---", "", ""]).joined(separator: "\n")
    }

    func put(_ rel: String, _ text: String) throws {
        let path = root + "/" + rel
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
    }

    func read(_ rel: String) throws -> String { try String(contentsOfFile: root + "/" + rel, encoding: .utf8) }

    /// The file's header lines, which only Emerson may change.
    func headerLines(_ rel: String) throws -> [String] {
        let lines = try read(rel).components(separatedBy: "\n")
        return Array(lines[..<(TaskLines.bodyStart(lines))])
    }

    func testListsNotesAndSkipsTheRest() throws {
        let snap = try notes.snapshot()
        let paths = Set(snap.notes.map(\.path))
        XCTAssertEqual(paths, ["Church/Talks.md", "Church/Talks/Sub talk.md", "Inbox/Idea.md"])
        let sub = try XCTUnwrap(snap.notes.first { $0.title == "Sub talk" })
        XCTAssertEqual(sub.parentPath, "Church/Talks.md")
        XCTAssertEqual(sub.context, "Church › Talks")
        XCTAssertEqual(sub.noteID, "AAAAAAAA-0000-0000-0000-000000000002")
    }

    func testFoldersLeaveOutSubNoteFoldersAndAddInbox() throws {
        let folders = try notes.folders().map(\.path)
        XCTAssertTrue(folders.contains("Church"))
        XCTAssertTrue(folders.contains("Inbox"))
        XCTAssertFalse(folders.contains("Church/Talks"), "a folder beside a note of its name holds its sub-notes")
        XCTAssertFalse(folders.contains("Templates"))
    }

    func testOpenTasksSkipCompletedTemplatesAndTrash() throws {
        let tasks = try notes.openTasks().tasks
        XCTAssertEqual(Set(tasks.map(\.text)), ["Write the outline", "Pick a hymn", "Nested task"])
        let due = try XCTUnwrap(tasks.first { $0.text == "Write the outline" })
        XCTAssertEqual(due.due, "2026-12-02")
        XCTAssertEqual(due.noteTitle, "Talks")
    }

    func testCheckingATaskMovesItToCompletedAndKeepsTheHeader() throws {
        let before = try headerLines("Church/Talks.md")
        let task = try XCTUnwrap(try notes.openTasks().tasks.first { $0.text == "Pick a hymn" })
        try notes.toggle(task)
        let text = try read("Church/Talks.md")
        XCTAssertEqual(try headerLines("Church/Talks.md"), before)
        let afterCompleted = try XCTUnwrap(text.components(separatedBy: "#### Completed").last)
        XCTAssertTrue(afterCompleted.contains("- [x] Pick a hymn"))
        XCTAssertFalse(try notes.openTasks().tasks.contains { $0.text == "Pick a hymn" })
    }

    func testSetDueAndEditText() throws {
        var task = try XCTUnwrap(try notes.openTasks().tasks.first { $0.text == "Pick a hymn" })
        try notes.setDue(task, to: "2026-12-09")
        task = try XCTUnwrap(try notes.openTasks().tasks.first { $0.text == "Pick a hymn" })
        XCTAssertEqual(task.due, "2026-12-09")
        try notes.setText(task, to: "Pick two hymns")
        let again = try XCTUnwrap(try notes.openTasks().tasks.first { $0.text == "Pick two hymns" })
        XCTAssertEqual(again.due, "2026-12-09")
        try notes.setDue(again, to: nil)
        XCTAssertNil(try notes.openTasks().tasks.first { $0.text == "Pick two hymns" }?.due)
    }

    func testStaleTaskIsRefusedNotGuessed() throws {
        let task = try XCTUnwrap(try notes.openTasks().tasks.first { $0.text == "Pick a hymn" })
        var text = try read("Church/Talks.md")
        text = text.replacingOccurrences(of: "Pick a hymn", with: "Pick a song")
        try text.write(toFile: root + "/Church/Talks.md", atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try notes.toggle(task))
    }

    func testAppendGoesAboveCompletedAndKeepsHeader() throws {
        let before = try headerLines("Church/Talks.md")
        try notes.append("A new paragraph.", to: "Church/Talks.md")
        let text = try read("Church/Talks.md")
        XCTAssertEqual(try headerLines("Church/Talks.md"), before)
        let range = try XCTUnwrap(text.range(of: "A new paragraph."))
        let completed = try XCTUnwrap(text.range(of: "#### Completed"))
        XCTAssertLessThan(range.lowerBound, completed.lowerBound)
    }

    func testNewNoteAndNewSubNote() throws {
        let rel = try notes.createNote(title: "Brand new: idea/one", body: "Words here.", in: nil)
        XCTAssertEqual(rel, "Inbox/Brand new- idea-one.md")
        let text = try read(rel)
        XCTAssertTrue(text.hasPrefix("---\nid: "))
        XCTAssertEqual(Library.title(of: text), "Brand new: idea/one")
        XCTAssertTrue(text.contains("Words here."))
        // A second note with the same title is numbered, never overwritten.
        XCTAssertEqual(try notes.createNote(title: "Brand new: idea/one", body: "", in: nil), "Inbox/Brand new- idea-one 2.md")

        let sub = try notes.createSubNote(title: "Part one", body: "Child words.", under: "Church/Talks.md")
        XCTAssertEqual(sub, "Church/Talks/Part one.md")
        XCTAssertTrue(try read("Church/Talks.md").contains("[Part one](Talks/Part%20one.md)"))
        XCTAssertTrue(try read(sub).contains("Child words."))
        XCTAssertEqual(try notes.subNotes(of: "Church/Talks.md").map(\.title).sorted(), ["Part one", "Sub talk"])
    }

    func testDailyNoteIsMadeOnceAndEditedBodyOnly() throws {
        XCTAssertEqual(try notes.dailyBody("2026-12-05"), "")
        try notes.appendToDaily("2026-12-05", markdown: "First thought.")
        let rel = "Daily/2026-12-05.md"
        let created = try headerLines(rel)
        XCTAssertEqual(Library.title(of: try read(rel)), "2026-12-05")
        let was = try notes.dailyBody("2026-12-05")
        XCTAssertEqual(was, "First thought.")
        XCTAssertTrue(try notes.saveDailyBody("2026-12-05", body: "Rewritten.", was: was))
        XCTAssertEqual(try notes.dailyBody("2026-12-05"), "Rewritten.")
        XCTAssertEqual(try headerLines(rel), created, "the header, with its id, is never rewritten")
    }

    func testEditingOverAChangedDailyNoteMakesACopyInstead() throws {
        try notes.appendToDaily("2026-12-06", markdown: "Mine.")
        let was = try notes.dailyBody("2026-12-06")
        try notes.appendToDaily("2026-12-06", markdown: "Added on another device.")
        XCTAssertFalse(try notes.saveDailyBody("2026-12-06", body: "Replace everything.", was: was))
        XCTAssertTrue(try read("Daily/2026-12-06.md").contains("Added on another device."))
    }

    func testTaskWithNoNoteGoesToTheDailyNoteOfItsDueDay() throws {
        try notes.addTask("Call the plumber", due: "2026-12-10", to: nil)
        XCTAssertTrue(try read("Daily/2026-12-10.md").contains("- [ ] Call the plumber <!-- due: 2026-12-10 -->"))
        try notes.addTask("Pay the bill", due: nil, to: "Inbox/Idea.md")
        XCTAssertTrue(try read("Inbox/Idea.md").contains("- [ ] Pay the bill"))
    }

    func testPicturesAreKeptBesideTheNote() throws {
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        try notes.appendPicture(png, named: "shot.png", to: "Inbox/Idea.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/Inbox/Idea/_files/shot.png"))
        XCTAssertTrue(try read("Inbox/Idea.md").contains("](Idea/_files/shot.png)"))
    }

    func testPathsCannotLeaveTheNotesFolder() throws {
        XCTAssertThrowsError(try notes.append("x", to: "../outside.md"))
        XCTAssertThrowsError(try notes.createNote(title: "x", body: "", in: "../elsewhere"))
    }

    func testMissingFolderIsAnErrorNotAnEmptyList() throws {
        XCTAssertThrowsError(try EmersonNotes(root: root + "/nope").snapshot())
    }

    /// Optional: set EMERSON_THROWAWAY to a folder made by fake_notes.py to run
    /// the same checks over its invented notes (copied first; never edited in place).
    func testThrowawayCopyReadsCleanly() throws {
        guard let path = ProcessInfo.processInfo.environment["EMERSON_THROWAWAY"] else { throw XCTSkip("EMERSON_THROWAWAY not set") }
        let copy = NSTemporaryDirectory() + "emerson-copy-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: path, toPath: copy)
        defer { try? FileManager.default.removeItem(atPath: copy) }
        let n = EmersonNotes(root: copy)
        let snap = try n.snapshot()
        XCTAssertGreaterThan(snap.notes.count, 20)
        let tasks = try n.openTasks().tasks
        XCTAssertFalse(tasks.isEmpty)
        let task = try XCTUnwrap(tasks.first)
        let before = try headerLines2(copy, task.path)
        try n.toggle(task)
        XCTAssertEqual(try headerLines2(copy, task.path), before)
    }

    func headerLines2(_ base: String, _ rel: String) throws -> [String] {
        let lines = try String(contentsOfFile: base + "/" + rel, encoding: .utf8).components(separatedBy: "\n")
        return Array(lines[..<TaskLines.bodyStart(lines)])
    }
}
