import Foundation

public struct BaserowTable: Codable, Identifiable, Hashable {
    public var id: Int
    public var name: String
    public var databaseId: Int

    enum CodingKeys: String, CodingKey {
        case id, name
        case databaseId = "database_id"
    }
}

/// A row's raw field values, keyed by field name.
public struct BaserowRow: Identifiable {
    public let id: Int
    public let fields: [String: Any]
}
