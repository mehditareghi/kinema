import Foundation

/// Local-only Kinema credentials.
/// Stored under Application Support — **not** iCloud Keychain (no paid Apple / iCloud sync).
@MainActor
public enum KinemaAuthStore {
    private static let fileName = "kinema-auth.json"
    private static let legacyFileName = "backlot-auth.json"
    private static let legacyBaseURLDefaultsKey = "backlot.baseURL"
    private static let deviceIDDefaultsKey = "kinema.deviceID"
    private static let legacyDeviceIDDefaultsKey = "backlot.deviceID"

    /// Production Kinema — baked into the app, not user-editable.
    public static let productionBaseURLString = "https://backlot-coral.vercel.app"

    private struct AuthFile: Codable {
        var username: String // email identity
        var accessToken: String
        var refreshToken: String
        var accessExpiresAt: Date?
    }

    public static var baseURLString: String {
        // Drop any old UserDefaults override from early LAN testing builds.
        if UserDefaults.standard.object(forKey: legacyBaseURLDefaultsKey) != nil {
            UserDefaults.standard.removeObject(forKey: legacyBaseURLDefaultsKey)
        }
        return productionBaseURLString
    }

    public static var defaultBaseURLString: String { productionBaseURLString }

    public static var baseURL: URL? {
        URL(string: productionBaseURLString)
    }

    /// Stable per-install device id (local UserDefaults only).
    public static var deviceID: String {
        if let existing = UserDefaults.standard.string(forKey: deviceIDDefaultsKey), !existing.isEmpty {
            return existing
        }
        if let legacy = UserDefaults.standard.string(forKey: legacyDeviceIDDefaultsKey), !legacy.isEmpty {
            UserDefaults.standard.set(legacy, forKey: deviceIDDefaultsKey)
            UserDefaults.standard.removeObject(forKey: legacyDeviceIDDefaultsKey)
            return legacy
        }
        let created = UUID().uuidString
        UserDefaults.standard.set(created, forKey: deviceIDDefaultsKey)
        return created
    }

    public static var username: String {
        load()?.username ?? ""
    }

    /// Stable namespace for per-account local storage (Playbill cache, sync
    /// queues/cursors). `"local"` when signed out; otherwise a short hash of
    /// the lowercased email so different accounts never share a bucket.
    public static var accountStorageKey: String {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isSignedIn, !trimmed.isEmpty else { return "local" }
        return accountHash(for: trimmed)
    }

    private static func accountHash(for email: String) -> String {
        // FNV-1a (64-bit) ×2 with different seeds — a filename namespace,
        // not a security boundary; collision across one's own accounts is
        // negligible and the value must be stable across launches.
        var first: UInt64 = 0xcbf29ce484222325
        var second: UInt64 = 0x84222325cbf29ce4
        for byte in email.utf8 {
            first ^= UInt64(byte)
            first &*= 0x100000001b3
            second ^= UInt64(byte)
            second &*= 0x100000001b3
            second = (second << 13) | (second >> 51)
        }
        return String(format: "%016llx%016llx", first, second)
    }

    public static var email: String { username }

    public static var isSignedIn: Bool {
        guard let auth = load() else { return false }
        return !auth.refreshToken.isEmpty || !auth.accessToken.isEmpty
    }

    public static var accessToken: String? {
        load()?.accessToken
    }

    public static var refreshToken: String? {
        load()?.refreshToken
    }

    public static func signIn(email: String, password: String) async throws {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            throw KinemaClientError.invalidCredentials
        }
        guard let url = endpointURL("api/auth/token/") else {
            throw KinemaClientError.invalidBaseURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": trimmedEmail,
            "password": password,
        ])

        let json = try await sendAuthJSON(request)
        try persistTokens(email: trimmedEmail, json: json)
        KinemaPlaybillSync.resetForAccountChange()
        PlaybillRemoteAlerts.resetForAccountChange()
        Task { @MainActor in await PlaybillRemoteAlerts.activate() }
    }

    public static func register(email: String, password: String) async throws {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            throw KinemaClientError.invalidCredentials
        }
        guard password.count >= 8 else {
            throw KinemaClientError.weakPassword
        }
        guard let url = endpointURL("api/auth/register/") else {
            throw KinemaClientError.invalidBaseURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": trimmedEmail,
            "password": password,
        ])

        let json = try await sendAuthJSON(request, createdOK: true)
        try persistTokens(email: trimmedEmail, json: json)
        KinemaPlaybillSync.resetForAccountChange()
        PlaybillRemoteAlerts.resetForAccountChange()
        Task { @MainActor in await PlaybillRemoteAlerts.activate() }
    }

    /// Backward-compatible alias.
    public static func signIn(username: String, password: String) async throws {
        try await signIn(email: username, password: password)
    }

    private static var refreshInFlight: Task<String, Error>?

    private static func clearLocalSession() {
        try? FileManager.default.removeItem(at: storeURL())
        try? FileManager.default.removeItem(at: storeURL(legacy: true))
        KinemaPlaybillSync.resetForAccountChange()
        PlaybillRemoteAlerts.resetForAccountChange()
    }

    /// Sign out locally immediately, then revoke the refresh token best-effort.
    public static func signOut() {
        let accessToken = PlaybillRemoteAlerts.prepareForSignOut()
        let auth = load()
        clearLocalSession()
        if let accessToken, !accessToken.isEmpty {
            PlaybillRemoteAlerts.unregisterAfterSignOut(accessToken: accessToken)
        }
        guard let refresh = auth?.refreshToken, !refresh.isEmpty,
              let url = endpointURL("api/auth/logout/") else { return }
        Task {
            await revokeSession(url: url, refreshToken: refresh)
        }
    }

    private static func revokeSession(url: URL, refreshToken: String) async {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 10
        guard let body = try? JSONSerialization.data(withJSONObject: ["refresh": refreshToken]) else {
            return
        }
        request.httpBody = body
        _ = try? await URLSession.shared.data(for: request)
    }

    public static func validAccessToken() async throws -> String {
        if let auth = load(), !auth.accessToken.isEmpty {
            if let expires = auth.accessExpiresAt, expires > Date().addingTimeInterval(60) {
                return auth.accessToken
            }
            if !auth.refreshToken.isEmpty {
                return try await refreshAccessToken()
            }
            return auth.accessToken
        }
        throw KinemaClientError.notSignedIn
    }

    @discardableResult
    public static func refreshAccessToken() async throws -> String {
        if let task = refreshInFlight {
            return try await task.value
        }
        let task = Task { @MainActor in
            try await performRefresh()
        }
        refreshInFlight = task
        defer { refreshInFlight = nil }
        return try await task.value
    }

    private static func performRefresh() async throws -> String {
        guard let refresh = load()?.refreshToken, !refresh.isEmpty else {
            throw KinemaClientError.notSignedIn
        }
        guard let url = endpointURL("api/auth/token/refresh/") else {
            throw KinemaClientError.invalidBaseURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: ["refresh": refresh])

        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else { throw KinemaClientError.invalidResponse }
        if http.statusCode == 401 {
            clearLocalSession()
            throw KinemaClientError.notSignedIn
        }
        guard (200...299).contains(http.statusCode) else {
            throw KinemaClientError.httpStatus(http.statusCode)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access"] as? String
        else {
            throw KinemaClientError.invalidResponse
        }

        var auth = load() ?? AuthFile(username: "", accessToken: "", refreshToken: refresh, accessExpiresAt: nil)
        auth.accessToken = access
        // Rotation is enabled on Kinema; persist the new refresh token.
        if let rotated = json["refresh"] as? String, !rotated.isEmpty {
            auth.refreshToken = rotated
        }
        auth.accessExpiresAt = Date().addingTimeInterval(12 * 60 * 60)
        save(auth)
        return access
    }

    // MARK: - Local file persistence (no Keychain / no iCloud)

    private static func persistTokens(email: String, json: [String: Any]) throws {
        guard let access = json["access"] as? String,
              let refresh = json["refresh"] as? String
        else {
            throw KinemaClientError.invalidResponse
        }
        PlaybillPreferencesStore.clearLegacyTMDBAPIKey()
        save(
            AuthFile(
                username: email,
                accessToken: access,
                refreshToken: refresh,
                accessExpiresAt: Date().addingTimeInterval(12 * 60 * 60)
            )
        )
    }

    private static func sendAuthJSON(
        _ request: URLRequest,
        createdOK: Bool = false
    ) async throws -> [String: Any] {
        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else { throw KinemaClientError.invalidResponse }
        if http.statusCode == 401 {
            throw KinemaClientError.invalidCredentials
        }
        if http.statusCode == 400 {
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let detail = firstErrorMessage(in: json) {
                throw KinemaClientError.serverMessage(detail)
            }
            throw KinemaClientError.invalidResponse
        }
        let ok = createdOK ? (200...299).contains(http.statusCode) : (200...299).contains(http.statusCode)
        guard ok else { throw KinemaClientError.httpStatus(http.statusCode) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw KinemaClientError.invalidResponse
        }
        return json
    }

    private static func firstErrorMessage(in json: [String: Any]) -> String? {
        for key in ["email", "password", "detail", "non_field_errors"] {
            if let value = json[key] as? String { return value }
            if let values = json[key] as? [String], let first = values.first { return first }
        }
        return nil
    }

    private static func endpointURL(_ path: String) -> URL? {
        guard let root = baseURL else { return nil }
        var components = URLComponents(url: root, resolvingAgainstBaseURL: false)
        // Django APPEND_SLASH: keep trailing slash or POSTs 500 on redirect.
        let trimmedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let rootPath = (components?.path ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let joined = [rootPath, trimmedPath].filter { !$0.isEmpty }.joined(separator: "/")
        components?.path = "/" + joined + "/"
        return components?.url
    }

    private static func storeURL(legacy: Bool = false) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("Kinema", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(legacy ? legacyFileName : fileName)
    }

    private static func load() -> AuthFile? {
        let url = storeURL()
        if let data = try? Data(contentsOf: url),
           let auth = try? JSONDecoder().decode(AuthFile.self, from: data) {
            return auth
        }
        // Migrate the pre-rename local credential file once.
        let legacyURL = storeURL(legacy: true)
        guard let data = try? Data(contentsOf: legacyURL),
              let auth = try? JSONDecoder().decode(AuthFile.self, from: data) else {
            return nil
        }
        if let encoded = try? JSONEncoder().encode(auth) {
            try? encoded.write(to: url, options: .atomic)
        }
        try? FileManager.default.removeItem(at: legacyURL)
        return auth
    }

    private static func save(_ auth: AuthFile) {
        let url = storeURL()
        guard let data = try? JSONEncoder().encode(auth) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    private static func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await URLSession.shared.data(for: request)
        } catch let error as URLError where [
            .notConnectedToInternet,
            .networkConnectionLost,
            .cannotFindHost,
            .cannotConnectToHost,
            .timedOut
        ].contains(error.code) {
            throw KinemaClientError.networkUnavailable
        }
    }
}

public enum KinemaClientError: Error, LocalizedError {
    case notSignedIn
    case invalidCredentials
    case weakPassword
    case invalidBaseURL
    case invalidResponse
    case serverMessage(String)
    case httpStatus(Int)
    case networkUnavailable

    public var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Sign in to Kinema in Preferences → Playbill."
        case .invalidCredentials:
            return "Wrong Kinema email or password."
        case .weakPassword:
            return "Password must be at least 8 characters."
        case .invalidBaseURL:
            return "Kinema is misconfigured."
        case .invalidResponse:
            return "Could not read Kinema response."
        case .serverMessage(let message):
            return message
        case .httpStatus(let code):
            return "Kinema request failed (HTTP \(code))."
        case .networkUnavailable:
            return "Cannot reach Kinema. Check your network connection."
        }
    }
}
