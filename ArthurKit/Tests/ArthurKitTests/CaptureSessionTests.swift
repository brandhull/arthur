import XCTest
@testable import ArthurKit

@MainActor
final class CaptureSessionTests: XCTestCase {
    private var log: [String] = []
    private var nextId = 0
    private var updateError: Error?
    private var creating = false
    private var session: CaptureSession!

    override func setUp() async throws {
        let name = "capture-session-tests"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        session = CaptureSession(defaults: defaults)
    }

    private var create: CaptureSession.Create {
        { text in
            self.creating = true
            try await Task.sleep(nanoseconds: 20_000_000)
            self.nextId += 1
            self.log.append("create \(self.nextId) \(text)")
            return self.nextId
        }
    }
    private var update: CaptureSession.Update {
        { id, text in
            if let error = self.updateError { throw error }
            self.log.append("update \(id) \(text)")
        }
    }

    func testOneBitPerSessionUntilSave() async throws {
        try await session.sync("a", tableId: 1, create: create, update: update)
        try await session.sync("a", tableId: 1, create: create, update: update)
        try await session.sync("ab", tableId: 1, create: create, update: update)
        try await session.finish("abc", tableId: 1, create: create, update: update)
        try await session.sync("next", tableId: 1, create: create, update: update)
        XCTAssertEqual(log, ["create 1 a", "update 1 ab", "update 1 abc", "create 2 next"])
    }

    func testSaveWhileTheFirstSyncIsStillRunningMakesOneBit() async throws {
        let first = Task { try await session.sync("a", tableId: 1, create: create, update: update) }
        while !creating { await Task.yield() }
        try await session.finish("ab", tableId: 1, create: create, update: update)
        _ = try await first.value
        XCTAssertEqual(log, ["create 1 a", "update 1 ab"])
    }

    func testADeletedBitIsMadeAgain() async throws {
        try await session.sync("a", tableId: 1, create: create, update: update)
        updateError = BaserowError.http(404, "")
        try await session.sync("ab", tableId: 1, create: create, update: update)
        XCTAssertEqual(log, ["create 1 a", "create 2 ab"])
    }

    func testAFailedSaveKeepsTheSession() async throws {
        try await session.sync("a", tableId: 1, create: create, update: update)
        updateError = URLError(.notConnectedToInternet)
        do {
            try await session.finish("ab", tableId: 1, create: create, update: update)
            XCTFail("expected an error")
        } catch {}
        XCTAssertTrue(session.hasActiveBit)
    }
}
