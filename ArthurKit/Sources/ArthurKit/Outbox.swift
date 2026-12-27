import Foundation
import Network

/// A Bit that couldn't be sent because the device was clearly offline,
/// waiting on disk until it can be.
public struct OutboxItem: Codable, Identifiable, Equatable {
    public static let bitKind = "bit"

    public let id: UUID
    /// "bit" for everything this app queues. A queue left by the full app may
    /// hold other kinds; they are kept so their words can still be copied.
    public let kind: String
    public let text: String
    /// Only on old queued new pages, whose title is part of what was typed.
    public let title: String?
    public let createdAt: Date
    /// Set when a send failed for a reason other than being offline. Items
    /// with a failure are never retried automatically; the user decides.
    public var failure: String?

    public init(text: String) {
        id = UUID()
        kind = Self.bitKind
        self.text = text
        title = nil
        createdAt = Date()
        failure = nil
    }

    /// Everything the person typed.
    public var fullText: String {
        [title, text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// On-disk persistence for the outbox (atomic writes, like the other caches).
public enum OutboxStorage {
    private static var fileURL: URL { Config.supportDir.appendingPathComponent("outbox.json") }

    public static func load() -> [OutboxItem] {
        (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([OutboxItem].self, from: $0) } ?? []
    }

    public static func save(_ items: [OutboxItem]) {
        if items.isEmpty {
            try? FileManager.default.removeItem(at: fileURL)
        } else if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// True only when the error says the device itself has no usable connection.
/// Timeouts and server errors are deliberately NOT included: the request may
/// have reached the server, and queueing then could create duplicates.
public func isClearlyOffline(_ error: Error) -> Bool {
    guard let urlError = error as? URLError else { return false }
    switch urlError.code {
    case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .cannotFindHost, .dnsLookupFailed:
        return true
    default:
        return false
    }
}

/// Watches the system's network path. `isOnline` stays true until the OS
/// positively reports no connection, so a slow first callback never queues
/// something unnecessarily.
public final class NetworkMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "arthur.network")
    private let lock = NSLock()
    private var online = true
    public var onReconnect: (@Sendable () -> Void)?

    public var isOnline: Bool { lock.lock(); defer { lock.unlock() }; return online }

    public init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let nowOnline = path.status == .satisfied
            self.lock.lock()
            let wasOnline = self.online
            self.online = nowOnline
            self.lock.unlock()
            if nowOnline && !wasOnline { self.onReconnect?() }
        }
        monitor.start(queue: queue)
    }
}
