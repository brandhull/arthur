import Foundation

/// Auto-save for the capture canvas, matching the Bits web app. The first sync
/// creates a Bit, later ones update that same Bit, and Save ends the session.
/// The draft and the Bit it belongs to are kept on the device, so both survive
/// a quit. Calls run one at a time, so a sync and a Save that overlap can't
/// create two Bits.
@MainActor
public final class CaptureSession {
    public typealias Create = (String) async throws -> Int
    public typealias Update = (Int, String) async throws -> Void

    private let defaults: UserDefaults
    private static let draftKey = "arthur.draft"
    private static let idKey = "arthur.activeBit"
    private static let tableKey = "arthur.activeBitTable"
    private var lastSynced: String?
    private var tail: Task<Void, Never>?

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var draft: String {
        get { defaults.string(forKey: Self.draftKey) ?? "" }
        set { defaults.set(newValue, forKey: Self.draftKey) }
    }

    /// Whether some of this capture is already in Baserow.
    public var hasActiveBit: Bool { defaults.object(forKey: Self.idKey) != nil }

    /// Sends the text if it changed since the last send. Returns whether it did.
    @discardableResult
    public func sync(_ text: String, tableId: Int, create: @escaping Create, update: @escaping Update) async throws -> Bool {
        try await inTurn { try await self.push(text, tableId: tableId, create: create, update: update) }
    }

    /// Save: sends anything not sent yet and ends the session. On failure the
    /// session stays, so a retry updates the same Bit.
    public func finish(_ text: String, tableId: Int, create: @escaping Create, update: @escaping Update) async throws {
        try await inTurn {
            _ = try await self.push(text, tableId: tableId, create: create, update: update)
            self.end()
        }
    }

    private func end() {
        lastSynced = nil
        defaults.removeObject(forKey: Self.idKey)
        defaults.removeObject(forKey: Self.tableKey)
    }

    private func push(_ text: String, tableId: Int, create: Create, update: Update) async throws -> Bool {
        // A Bit started in another table can't be updated in this one.
        if hasActiveBit, defaults.integer(forKey: Self.tableKey) != tableId { end() }
        guard !text.isEmpty, text != lastSynced else { return false }
        if hasActiveBit {
            do {
                try await update(defaults.integer(forKey: Self.idKey), text)
                lastSynced = text
                return true
            } catch BaserowError.http(404, _) {
                end()  // deleted meanwhile: start a new one
            }
        }
        let id = try await create(text)
        defaults.set(id, forKey: Self.idKey)
        defaults.set(tableId, forKey: Self.tableKey)
        lastSynced = text
        return true
    }

    private func inTurn<T>(_ body: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return try await body()
        }
        tail = Task { _ = await task.result }
        return try await task.value
    }
}
