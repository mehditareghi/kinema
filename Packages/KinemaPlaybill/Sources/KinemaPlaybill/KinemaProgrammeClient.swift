import Foundation

/// Fetches server-ordered Up Next programme sections from Kinema.
@MainActor
public enum KinemaProgrammeClient {
    public enum Source: String, Sendable {
        case network
        case cache
    }

    public enum LoadError: Error, LocalizedError, Sendable {
        case notSignedIn
        case networkUnavailable
        case decodingFailed

        public var errorDescription: String? {
            switch self {
            case .notSignedIn: return "Sign in to Kinema to load Up next."
            case .networkUnavailable: return "Can't reach Kinema right now."
            case .decodingFailed: return "Kinema returned an unexpected programme payload."
            }
        }
    }

    public static func load(
        continuingDays: Int = 14,
        forceNetwork: Bool = false
    ) async throws -> (PlaybillProgrammePayload, Source) {
        if KinemaAuthStore.isSignedIn {
            do {
                let value = try await fetch(continuingDays: continuingDays)
                try? writeCache(value)
                return (value, .network)
            } catch {
                // Prefer a good cache over wiping Up Next when decode/network fails.
                if let cached = cached() { return (cached, .cache) }
                if forceNetwork { throw mapError(error) }
                throw mapError(error)
            }
        }
        if let cached = cached() { return (cached, .cache) }
        throw LoadError.notSignedIn
    }

    public static func cached() -> PlaybillProgrammePayload? {
        read(PlaybillProgrammePayload.self, name: cacheName())
    }

    public static func cacheDate() -> Date? {
        let url = cacheDirectory().appendingPathComponent(cacheName())
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attrs?[.modificationDate] as? Date
    }

    public static func saveCache(_ payload: PlaybillProgrammePayload) {
        try? writeCache(payload)
    }

    private static func cacheName() -> String {
        "programme-v2-\(KinemaAuthStore.accountStorageKey).json"
    }

    public static func fetch(continuingDays: Int = 14) async throws -> PlaybillProgrammePayload {
        let data = try await KinemaHTTPClient.requestData(
            method: "GET",
            path: "api/playbill/programme/",
            queryItems: [URLQueryItem(name: "continuingDays", value: String(continuingDays))],
            body: nil
        )
        do {
            return try PlaybillJSON.makeDecoder().decode(PlaybillProgrammePayload.self, from: data)
        } catch {
            throw LoadError.decodingFailed
        }
    }

    private static func writeCache(_ value: PlaybillProgrammePayload) throws {
        try PlaybillJSON.makeEncoder().encode(value).write(
            to: cacheDirectory().appendingPathComponent(cacheName()),
            options: .atomic
        )
    }

    private static func cacheDirectory() -> URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = root.appendingPathComponent("Kinema/ReelCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func read<T: Decodable>(_ type: T.Type, name: String) -> T? {
        let url = cacheDirectory().appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PlaybillJSON.makeDecoder().decode(T.self, from: data)
    }

    private static func mapError(_ error: Error) -> Error {
        if let client = error as? KinemaClientError {
            switch client {
            case .notSignedIn: return LoadError.notSignedIn
            case .networkUnavailable: return LoadError.networkUnavailable
            default: return error
            }
        }
        if error is LoadError { return error }
        return error
    }
}
