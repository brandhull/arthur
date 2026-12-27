import Foundation
import ArthurKit

/// Captures that were typed while clearly offline, sent in order once the
/// connection returns. A capture is queued only when the device positively
/// has no connection (path unsatisfied, or a "not connected" URLError) —
/// never on a timeout, which could mean the server already got it.
@MainActor
final class OutboxStore: ObservableObject {
    @Published private(set) var items: [OutboxItem] = OutboxStorage.load()
    private let network = NetworkMonitor()
    private var isDraining = false

    /// Called after items are delivered so the list can refresh.
    var onDelivered: (() -> Void)?
    var configProvider: (() -> Config)?

    var isOnline: Bool { network.isOnline }
    var pendingCount: Int { items.filter { $0.failure == nil }.count }
    var attentionCount: Int { items.filter { $0.failure != nil }.count }

    init() {
        network.onReconnect = { [weak self] in
            Task { @MainActor in await self?.drain() }
        }
    }

    func enqueue(_ item: OutboxItem) {
        items.append(item)
        OutboxStorage.save(items)
    }

    func retry(_ item: OutboxItem) async {
        guard let index = items.firstIndex(of: item) else { return }
        items[index].failure = nil
        OutboxStorage.save(items)
        await drain()
    }

    func discard(_ item: OutboxItem) {
        items.removeAll { $0.id == item.id }
        OutboxStorage.save(items)
    }

    /// Sends waiting items oldest-first. Stops at the first "offline" error;
    /// any other error marks that one item as needing attention and moves on.
    func drain() async {
        guard !isDraining, network.isOnline, let config = configProvider?() else { return }
        isDraining = true
        defer { isDraining = false }
        var delivered = false
        for item in items where item.failure == nil {
            do {
                try await send(item, config: config)
                items.removeAll { $0.id == item.id }
                delivered = true
            } catch {
                if isClearlyOffline(error) { break }
                if let index = items.firstIndex(where: { $0.id == item.id }) {
                    items[index].failure = error.localizedDescription
                }
            }
            OutboxStorage.save(items)
        }
        OutboxStorage.save(items)
        if delivered { onDelivered?() }
    }

    private func send(_ item: OutboxItem, config: Config) async throws {
        guard item.kind == OutboxItem.bitKind else { throw RetiredKind() }
        guard config.isConfigured, let tableId = config.bitsTableId else { throw BaserowError.notConfigured }
        try await BitsClient(token: config.baserowToken, tableId: tableId).add(text: item.text)
    }

    private struct RetiredKind: LocalizedError {
        var errorDescription: String? { "Arthur no longer sends this kind of capture. Copy it, then discard it." }
    }
}
