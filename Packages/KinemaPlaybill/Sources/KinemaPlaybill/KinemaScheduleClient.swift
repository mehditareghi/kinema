import Foundation

/// Fetches upcoming air schedule from Kinema, with a small disk cache.
@MainActor
public enum KinemaScheduleClient {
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
            case .notSignedIn: return "Sign in to Kinema to load the air schedule."
            case .networkUnavailable: return "Can't reach Kinema right now."
            case .decodingFailed: return "Kinema returned an unexpected schedule payload."
            }
        }
    }

    public static func load(
        horizonDays: Int = PlaybillScheduleBuilder.defaultHorizonDays,
        lookbackDays: Int = PlaybillScheduleBuilder.defaultLookbackDays,
        forceNetwork: Bool = false
    ) async throws -> (PlaybillSchedulePayload, Source) {
        if KinemaAuthStore.isSignedIn {
            do {
                let value = try await fetch(horizonDays: horizonDays, lookbackDays: lookbackDays)
                try? writeCache(value, horizonDays: horizonDays, lookbackDays: lookbackDays)
                return (value, .network)
            } catch {
                if forceNetwork { throw mapError(error) }
                if let cached = cached(horizonDays: horizonDays, lookbackDays: lookbackDays) {
                    return (cached, .cache)
                }
                throw mapError(error)
            }
        }
        if let cached = cached(horizonDays: horizonDays, lookbackDays: lookbackDays) {
            return (cached, .cache)
        }
        throw LoadError.notSignedIn
    }

    public static func cached(
        horizonDays: Int = PlaybillScheduleBuilder.defaultHorizonDays,
        lookbackDays: Int = PlaybillScheduleBuilder.defaultLookbackDays
    ) -> PlaybillSchedulePayload? {
        read(PlaybillSchedulePayload.self, name: cacheName(horizonDays, lookbackDays))
    }

    public static func cacheDate(
        horizonDays: Int = PlaybillScheduleBuilder.defaultHorizonDays,
        lookbackDays: Int = PlaybillScheduleBuilder.defaultLookbackDays
    ) -> Date? {
        let url = cacheDirectory().appendingPathComponent(cacheName(horizonDays, lookbackDays))
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attrs?[.modificationDate] as? Date
    }

    public static func saveCache(
        _ payload: PlaybillSchedulePayload,
        horizonDays: Int = PlaybillScheduleBuilder.defaultHorizonDays,
        lookbackDays: Int = PlaybillScheduleBuilder.defaultLookbackDays
    ) {
        try? writeCache(payload, horizonDays: horizonDays, lookbackDays: lookbackDays)
    }

    public static func fetch(
        horizonDays: Int = PlaybillScheduleBuilder.defaultHorizonDays,
        lookbackDays: Int = PlaybillScheduleBuilder.defaultLookbackDays
    ) async throws -> PlaybillSchedulePayload {
        let data = try await KinemaHTTPClient.requestData(
            method: "GET",
            path: "api/playbill/schedule/",
            queryItems: [
                URLQueryItem(name: "horizonDays", value: String(horizonDays)),
                URLQueryItem(name: "lookbackDays", value: String(lookbackDays)),
            ],
            body: nil
        )
        do {
            return try PlaybillJSON.makeDecoder().decode(PlaybillSchedulePayload.self, from: data)
        } catch {
            throw LoadError.decodingFailed
        }
    }

    private static func cacheName(_ horizonDays: Int, _ lookbackDays: Int) -> String {
        "schedule-\(KinemaAuthStore.accountStorageKey)-\(horizonDays)-lb\(lookbackDays).json"
    }

    private static func cacheDirectory() -> URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = root.appendingPathComponent("Kinema/ReelCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func writeCache(
        _ value: PlaybillSchedulePayload,
        horizonDays: Int,
        lookbackDays: Int
    ) throws {
        try PlaybillJSON.makeEncoder().encode(value).write(
            to: cacheDirectory().appendingPathComponent(cacheName(horizonDays, lookbackDays)),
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
