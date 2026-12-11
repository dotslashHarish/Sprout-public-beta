import Foundation

struct APIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Talks to the Sprout server. On the Mac that's http://127.0.0.1:5173 (no token needed);
/// on iPhone it's the Mac's address on your network plus the device token from pairing.
final class SproutAPI: @unchecked Sendable {
    var baseURL: URL
    var token: String?
    /// On iPhone: Sprout's own engine on the phone answers instead of a server.
    var local: LocalEngine?

    init(baseURL: URL, token: String? = nil) {
        self.baseURL = baseURL
        self.token = token
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 120
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    private func request(_ method: String, _ path: String, query: [String: String] = [:], body: [String: Any]? = nil) -> URLRequest {
        var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.setValue("1", forHTTPHeaderField: "X-Sprout")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    func raw(_ method: String, _ path: String, query: [String: String] = [:], body: [String: Any]? = nil) async throws -> Data {
        if let local {
            do { return try await local.handle(method, path, query: query, body: body) }
            catch let e as APIError { throw e }
            catch { throw APIError(message: error.localizedDescription) }
        }
        let req = request(method, path, query: query, body: body)
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await session.data(for: req)
        } catch {
            throw APIError(message: "Can't reach Sprout on your Mac. Check that it's running and you're on the same network.")
        }
        guard let http = resp as? HTTPURLResponse else { throw APIError(message: "Unexpected response from Sprout.") }
        if !(200..<300).contains(http.statusCode) {
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let msg = obj["error"] as? String {
                throw APIError(message: msg)
            }
            if http.statusCode == 403 { throw APIError(message: "Sprout on your Mac didn't accept this device. Pair again in Settings.") }
            throw APIError(message: "Sprout returned an error (\(http.statusCode)).")
        }
        return data
    }

    func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try Self.decode(try await raw("GET", path, query: query))
    }

    func send<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> T {
        try Self.decode(try await raw(method, path, body: body))
    }

    static func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try decoder.decode(T.self, from: data) }
        catch { throw APIError(message: "Sprout sent data this app version doesn't understand. Update both apps.") }
    }
}
