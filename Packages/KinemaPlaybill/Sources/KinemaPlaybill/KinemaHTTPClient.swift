import Foundation

/// Authenticated HTTP helper for Kinema APIs (JWT Bearer, local token file).
@MainActor
enum KinemaHTTPClient {
    static func getJSON(
        path: String,
        queryItems: [URLQueryItem] = []
    ) async throws -> [String: Any] {
        try await requestJSON(method: "GET", path: path, queryItems: queryItems, body: nil)
    }

    static func putJSON(
        path: String,
        body: Data
    ) async throws -> [String: Any] {
        try await requestJSON(method: "PUT", path: path, queryItems: [], body: body)
    }

    static func postJSON(
        path: String,
        body: Data
    ) async throws -> [String: Any] {
        try await requestJSON(method: "POST", path: path, queryItems: [], body: body)
    }

    static func requestJSON(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data?
    ) async throws -> [String: Any] {
        let data = try await requestData(method: method, path: path, queryItems: queryItems, body: body)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw KinemaClientError.invalidResponse
        }
        return json
    }

    static func requestData(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data?,
        allowingRetry: Bool = true
    ) async throws -> Data {
        guard let root = KinemaAuthStore.baseURL ?? URL(string: KinemaAuthStore.defaultBaseURLString) else {
            throw KinemaClientError.invalidBaseURL
        }
        // Build path manually — appendingPathComponent percent-encodes slashes.
        // Django APPEND_SLASH: always end with / so POST/PUT are not redirected (500).
        let trimmedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var components = URLComponents(url: root, resolvingAgainstBaseURL: false)
        let rootPath = (components?.path ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let joined = [rootPath, trimmedPath].filter { !$0.isEmpty }.joined(separator: "/")
        components?.path = "/" + joined + "/"
        if !queryItems.isEmpty {
            components?.queryItems = queryItems
        }
        guard let url = components?.url else { throw KinemaClientError.invalidBaseURL }

        var access = try await KinemaAuthStore.validAccessToken()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        request.setValue(KinemaAuthStore.deviceID, forHTTPHeaderField: "X-Kinema-Device-Id")
        request.timeoutInterval = 120
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where [
            .notConnectedToInternet,
            .networkConnectionLost,
            .cannotFindHost,
            .cannotConnectToHost,
            .timedOut
        ].contains(error.code) {
            throw KinemaClientError.networkUnavailable
        }

        guard let http = response as? HTTPURLResponse else {
            throw KinemaClientError.invalidResponse
        }

        if http.statusCode == 401, allowingRetry {
            access = try await KinemaAuthStore.refreshAccessToken()
            return try await requestData(
                method: method,
                path: path,
                queryItems: queryItems,
                body: body,
                allowingRetry: false
            )
        }

        if http.statusCode == 401 {
            throw KinemaClientError.notSignedIn
        }
        guard (200...299).contains(http.statusCode) else {
            throw KinemaClientError.httpStatus(http.statusCode)
        }
        return data
    }
}
