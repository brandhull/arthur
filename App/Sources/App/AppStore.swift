import Foundation
import ArthurKit

/// Holds the settings and picks up changes that arrive from iCloud.
@MainActor
final class AppStore: ObservableObject {
    @Published var config: Config
    private var observer: NSObjectProtocol?

    init() {
        Config.synchronizeCloud()
        config = Config.load()
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.config = Config.load() }
        }
    }
}
