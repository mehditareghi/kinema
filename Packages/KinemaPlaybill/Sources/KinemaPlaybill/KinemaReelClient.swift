import Foundation

/// Fetches My Reel overview + period from Kinema, with independent caches.
@MainActor
public enum KinemaReelClient {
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
            case .notSignedIn: return "Sign in to Kinema to load My Reel."
            case .networkUnavailable: return "Can't reach Kinema right now."
            case .decodingFailed: return "Kinema returned an unexpected reel payload."
            }
        }
    }

    // MARK: - Overview

    public static func loadOverview(forceNetwork: Bool = false) async throws -> (PlaybillReelOverview, Source) {
        if KinemaAuthStore.isSignedIn {
            do {
                let value = try await fetchOverview()
                try? writeOverviewCache(value)
                return (value, .network)
            } catch {
                if forceNetwork { throw mapError(error) }
                if let cached = cachedOverview() { return (cached, .cache) }
                throw mapError(error)
            }
        }
        if let cached = cachedOverview() { return (cached, .cache) }
        throw LoadError.notSignedIn
    }

    public static func cachedOverview() -> PlaybillReelOverview? {
        read(PlaybillReelOverview.self, name: "reel-overview.json")
    }

    public static func fetchOverview() async throws -> PlaybillReelOverview {
        let data = try await KinemaHTTPClient.requestData(
            method: "GET",
            path: "api/playbill/reel/overview/",
            queryItems: [],
            body: nil
        )
        do {
            return try PlaybillJSON.makeDecoder().decode(PlaybillReelOverview.self, from: data)
        } catch {
            throw LoadError.decodingFailed
        }
    }

    // MARK: - Period

    public static func loadPeriod(
        range: PlaybillReelRange,
        forceNetwork: Bool = false
    ) async throws -> (PlaybillReelPeriod, Source) {
        if KinemaAuthStore.isSignedIn {
            do {
                let value = try await fetchPeriod(range: range)
                try? writePeriodCache(value, range: range)
                return (value, .network)
            } catch {
                if forceNetwork { throw mapError(error) }
                if let cached = cachedPeriod(range: range) { return (cached, .cache) }
                throw mapError(error)
            }
        }
        if let cached = cachedPeriod(range: range) { return (cached, .cache) }
        throw LoadError.notSignedIn
    }

    public static func cachedPeriod(range: PlaybillReelRange) -> PlaybillReelPeriod? {
        read(PlaybillReelPeriod.self, name: "reel-period-\(range.rawValue).json")
    }

    public static func fetchPeriod(range: PlaybillReelRange) async throws -> PlaybillReelPeriod {
        let data = try await KinemaHTTPClient.requestData(
            method: "GET",
            path: "api/playbill/reel/period/",
            queryItems: [URLQueryItem(name: "range", value: range.rawValue)],
            body: nil
        )
        do {
            return try PlaybillJSON.makeDecoder().decode(PlaybillReelPeriod.self, from: data)
        } catch {
            throw LoadError.decodingFailed
        }
    }

    // MARK: - Cache IO

    private static func cacheDirectory() -> URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = root.appendingPathComponent("Kinema/ReelCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func writeOverviewCache(_ value: PlaybillReelOverview) throws {
        try PlaybillJSON.makeEncoder().encode(value).write(
            to: cacheDirectory().appendingPathComponent("reel-overview.json"),
            options: .atomic
        )
    }

    private static func writePeriodCache(_ value: PlaybillReelPeriod, range: PlaybillReelRange) throws {
        try PlaybillJSON.makeEncoder().encode(value).write(
            to: cacheDirectory().appendingPathComponent("reel-period-\(range.rawValue).json"),
            options: .atomic
        )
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
