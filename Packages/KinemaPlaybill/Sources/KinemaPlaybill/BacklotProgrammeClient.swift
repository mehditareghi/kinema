import Foundation

/// Fetches server-ordered Up Next programme sections from Backlot.
@MainActor
public enum BacklotProgrammeClient {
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
            case .notSignedIn: return "Sign in to Backlot to load Up next."
            case .networkUnavailable: return "Can't reach Backlot right now."
            case .decodingFailed: return "Backlot returned an unexpected programme payload."
            }
        }
    }

    public static func load(
        continuingDays: Int = 14,
        forceNetwork: Bool = false
    ) async throws -> (PlaybillProgrammePayload, Source) {
        if BacklotAuthStore.isSignedIn {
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
        read(PlaybillProgrammePayload.self, name: "programme.json")
    }

    public static func fetch(continuingDays: Int = 14) async throws -> PlaybillProgrammePayload {
        let data = try await BacklotHTTPClient.requestData(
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
            to: cacheDirectory().appendingPathComponent("programme.json"),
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
        if let client = error as? BacklotClientError {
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
