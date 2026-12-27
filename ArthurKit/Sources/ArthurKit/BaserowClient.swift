import Foundation

public enum BaserowError: LocalizedError {
    case notConfigured
    case http(Int, String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "Add your Baserow token and Bits table in Settings."
        case .http(let code, let detail): return "Baserow API returned \(code): \(detail)"
        case .badResponse: return "Unexpected response from Baserow"
        }
    }
}

/// Minimal Baserow REST client, ported from the baserow-quick-push Chrome
/// extension's background.js. Database-token auth (not JWT), talking
/// directly to api.baserow.io — no CORS concerns since this runs in a native
/// app rather than a browser extension.
public struct BaserowClient {
    public let apiURL: String
    public let token: String

    public init(apiURL: String = "https://api.baserow.io", token: String) {
        self.apiURL = apiURL.hasSuffix("/") ? String(apiURL.dropLast()) : apiURL
        self.token = token
    }

    /// Reads (GET) time out after 15s and are retried once on a connection
    /// stall — a connection left open for days (Arthur stays running, the Mac
    /// sleeps) can go dead, and the first request on it just hangs until the
    /// timeout. Retrying a read is harmless. Writes are never retried
    /// automatically: a request that timed out may still have gone through,
    /// and repeating it would create a duplicate.
    private func request(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        guard !token.isEmpty else { throw BaserowError.notConfigured }
        guard let url = URL(string: "\(apiURL)\(path)") else { throw BaserowError.badResponse }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = method == "GET" ? 15 : 30
        req.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let attempts = method == "GET" ? 2 : 1
        var lastError: Error = BaserowError.badResponse
        for attempt in 1...attempts {
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    let detail = String(decoding: data, as: UTF8.self)
                    throw BaserowError.http(http.statusCode, String(detail.prefix(400)))
                }
                return data
            } catch let error as URLError where attempt < attempts && Self.isTransient(error) {
                lastError = error
            }
        }
        throw lastError
    }

    private static func isTransient(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost: return true
        default: return false
        }
    }

    /// Database tokens can't list one database's tables (JWT-only), so this
    /// asks for every table the token can see and filters.
    public func listTables(databaseId: Int) async throws -> [BaserowTable] {
        let data = try await request("/api/database/tables/all-tables/")
        return try JSONDecoder().decode([BaserowTable].self, from: data).filter { $0.databaseId == databaseId }
    }

    @discardableResult
    public func createRow(tableId: Int, fields: [String: Any]) async throws -> BaserowRow? {
        let body = try JSONSerialization.data(withJSONObject: fields)
        let data = try await request("/api/database/rows/table/\(tableId)/?user_field_names=true", method: "POST", body: body)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = obj["id"] as? Int else { return nil }
        return BaserowRow(id: id, fields: obj)
    }

    /// One page of rows, keyed by field name. `extraQuery` is appended as is
    /// (already percent-encoded, no leading `&`).
    public func listRows(tableId: Int, size: Int, extraQuery: String) async throws -> [BaserowRow] {
        let data = try await request("/api/database/rows/table/\(tableId)/?user_field_names=true&size=\(size)&\(extraQuery)")
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["results"] as? [[String: Any]]
        else { throw BaserowError.badResponse }
        return results.compactMap { row in
            (row["id"] as? Int).map { BaserowRow(id: $0, fields: row) }
        }
    }

    /// Patches several fields on an existing row at once.
    public func updateRow(tableId: Int, rowId: Int, fields: [String: Any]) async throws {
        let body = try JSONSerialization.data(withJSONObject: fields)
        _ = try await request("/api/database/rows/table/\(tableId)/\(rowId)/?user_field_names=true", method: "PATCH", body: body)
    }

    /// Permanently removes a row. A 404 (already gone) counts as success.
    public func deleteRow(tableId: Int, rowId: Int) async throws {
        do {
            _ = try await request("/api/database/rows/table/\(tableId)/\(rowId)/", method: "DELETE")
        } catch BaserowError.http(404, _) {
            return
        }
    }
}
