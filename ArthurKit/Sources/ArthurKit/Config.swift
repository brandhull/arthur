import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    public var id: String { rawValue }

    /// First-launch default: dark on iPhone and iPad, light on the Mac.
    public static var platformDefault: AppearanceMode {
        #if os(macOS)
        return .light
        #else
        return .dark
        #endif
    }
}

/// Arthur's settings, synced across devices through iCloud Key-Value Storage.
/// `appearance` is the exception: it stays on each device.
///
/// Saved under its own file and iCloud key. The full app (before 2.0) kept a
/// much larger blob under "config"; that one is only ever read, to carry the
/// Baserow settings over, and is left untouched so an older build still works.
public struct Config: Codable, Equatable {
    public var baserowToken: String
    public var bitsDatabaseId: Int?
    public var bitsTableId: Int?
    /// Mac only: keep the window above other windows.
    public var pinOnTop: Bool
    /// Bumped on every save(), to tell whether the local file or iCloud is newer.
    public var lastModified: Date

    public init(baserowToken: String = "", bitsDatabaseId: Int? = nil, bitsTableId: Int? = nil,
                pinOnTop: Bool = false, lastModified: Date = .distantPast) {
        self.baserowToken = baserowToken
        self.bitsDatabaseId = bitsDatabaseId
        self.bitsTableId = bitsTableId
        self.pinOnTop = pinOnTop
        self.lastModified = lastModified
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baserowToken = try c.decodeIfPresent(String.self, forKey: .baserowToken) ?? ""
        bitsDatabaseId = try c.decodeIfPresent(Int.self, forKey: .bitsDatabaseId)
        bitsTableId = try c.decodeIfPresent(Int.self, forKey: .bitsTableId)
        pinOnTop = try c.decodeIfPresent(Bool.self, forKey: .pinOnTop) ?? false
        lastModified = try c.decodeIfPresent(Date.self, forKey: .lastModified) ?? .distantPast
    }

    public var isConfigured: Bool { !baserowToken.isEmpty && bitsTableId != nil }

    private static let appearanceKey = "arthur.localAppearance"

    public var appearance: AppearanceMode {
        get { UserDefaults.standard.string(forKey: Self.appearanceKey).flatMap(AppearanceMode.init) ?? .platformDefault }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.appearanceKey) }
    }

    // MARK: - Storage

    public static var supportDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Arthur", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var file: URL { supportDir.appendingPathComponent("capture.json") }
    private static var legacyFile: URL { supportDir.appendingPathComponent("config.json") }
    private static let cloudKey = "capture"
    private static let legacyCloudKey = "config"
    private static var cloud: NSUbiquitousKeyValueStore { .default }

    public static func synchronizeCloud() { cloud.synchronize() }

    private static func decode(_ data: Data?) -> Config? {
        data.flatMap { try? JSONDecoder().decode(Config.self, from: $0) }
    }

    /// Whichever of two copies was saved last.
    static func newer(_ a: Config?, _ b: Config?) -> Config? {
        guard let a else { return b }
        guard let b else { return a }
        return b.lastModified > a.lastModified ? b : a
    }

    public static func load() -> Config {
        let local = decode(try? Data(contentsOf: file))
        let remote = decode(cloud.data(forKey: cloudKey))
        if let winner = newer(local, remote) {
            if winner != local { winner.write(toCloud: false) }
            else if winner != remote { winner.write(toCloud: true) }
            return winner
        }
        return newer(decode(try? Data(contentsOf: legacyFile)), decode(cloud.data(forKey: legacyCloudKey))) ?? Config()
    }

    private func write(toCloud: Bool) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        if toCloud {
            Self.cloud.set(data, forKey: Self.cloudKey)
            Self.cloud.synchronize()
        } else {
            try? data.write(to: Self.file, options: .atomic)
        }
    }

    public func save() {
        var copy = self
        copy.lastModified = Date()
        copy.write(toCloud: false)
        copy.write(toCloud: true)
    }
}
