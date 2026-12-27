import Foundation
#if os(macOS)
import CoreServices
#endif

/// Tells when anything in Emerson's notes folder changes, whoever changed it:
/// Emerson, another device arriving through iCloud, or Arthur itself. Changes
/// come in bursts, so `onChange` is called once, a second after things settle.
///
/// Mac: file system events on the folder, as Emerson does. iPhone and iPad:
/// iCloud's metadata query (the signal other iCloud apps go by), plus a
/// look every few seconds, because a query can miss a change in a folder the
/// user picked rather than the app's own container.
@MainActor
public final class EmersonWatcher {
    public let folder: String
    private let onChange: @MainActor () -> Void
    private var pending: Task<Void, Never>?

    #if os(macOS)
    private var stream: FSEventStreamRef?
    #else
    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    #endif

    public init(folder: String, onChange: @escaping @MainActor () -> Void) {
        self.folder = folder
        self.onChange = onChange
        start()
    }

    private func fire() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.onChange()
        }
    }

    public func stop() {
        pending?.cancel()
        #if os(macOS)
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        #else
        query?.stop()
        query = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        timer?.invalidate()
        timer = nil
        #endif
    }

    #if os(macOS)
    private func start() {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let heard: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<EmersonWatcher>.fromOpaque(info).takeUnretainedValue()
            // The stream is given the main queue below.
            MainActor.assumeIsolated { watcher.fire() }
        }
        stream = FSEventStreamCreate(nil, heard, &context, [folder] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }
    #else
    private func start() {
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope, NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope]
        q.predicate = NSPredicate(format: "%K BEGINSWITH %@", NSMetadataItemPathKey, folder)
        q.notificationBatchingInterval = 1
        for name in [Notification.Name.NSMetadataQueryDidUpdate, .NSMetadataQueryDidFinishGathering] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: q, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.fire() }
            })
        }
        q.start()
        query = q
        timer = Timer.scheduledTimer(withTimeInterval: 6, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.fire() }
        }
    }
    #endif
}
