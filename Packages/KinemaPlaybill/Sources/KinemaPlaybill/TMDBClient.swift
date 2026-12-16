import Foundation

public enum TMDBImageSize: String, Sendable {
    case posterW342 = "w342"
    case posterW500 = "w500"
    case backdropW780 = "w780"
}

public struct TMDBSeasonSummary: Sendable {
    public let seasonNumber: Int
    public let episodeCount: Int
    public let name: String?
}

public struct TMDBEpisodeSummary: Sendable {
    public let episodeNumber: Int
    public let name: String
    public let airDate: Date?
    public let runtimeMinutes: Int?
    public let stillPath: String?
}

public enum TMDBClientError: Error, LocalizedError {
    case missingAPIKey
    case invalidResponse
    case httpStatus(Int)
    case notFound
    case networkUnavailable

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Sign in to Backlot in Preferences → Playbill to discover and refresh titles."
        case .invalidResponse:
            return "Could not read TMDB response."
        case .httpStatus(let code):
            return "TMDB request failed (HTTP \(code))."
        case .notFound:
            return "Title not found on TMDB."
        case .networkUnavailable:
            return "Connect to refresh or discover Playbill titles. Your saved data is still available."
        }
    }
}

/// TMDB metadata via Backlot (`/api/tmdb/*`). The API key lives only on the server.
@MainActor
public enum TMDBClient {
    /// Poster CDN URLs do not require auth; keep building them locally.
    public static func posterURL(path: String?, size: TMDBImageSize = .posterW500) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/\(size.rawValue)\(path)")
    }

    public static func search(query: String) async throws -> [PlaybillSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let json = try await backlotGET(
            "api/tmdb/search/",
            queryItems: [URLQueryItem(name: "query", value: trimmed)]
        )
        guard let results = json["results"] as? [[String: Any]] else { return [] }
        return results.compactMap(searchResult(from:))
    }

    public static func fetchMovie(id: Int) async throws -> CatalogEntry {
        let json = try await backlotGET("api/tmdb/movies/\(id)/")
        guard let entry = catalogEntry(fromBacklot: json) else { throw TMDBClientError.invalidResponse }
        return entry
    }

    public static func fetchTVShow(id: Int) async throws -> CatalogEntry {
        let json = try await backlotGET("api/tmdb/tv/\(id)/")
        guard let entry = catalogEntry(fromBacklot: json) else { throw TMDBClientError.invalidResponse }
        return entry
    }

    public static func fetchEpisode(showID: Int, season: Int, episode: Int) async throws -> CatalogEntry {
        let json = try await backlotGET(
            "api/tmdb/tv/\(showID)/seasons/\(season)/episodes/\(episode)/"
        )
        guard let entry = catalogEntry(fromBacklot: json) else { throw TMDBClientError.invalidResponse }
        return entry
    }

    public static func fetchSeasonSummaries(showID: Int) async throws -> [TMDBSeasonSummary] {
        let json = try await backlotGET("api/tmdb/tv/\(showID)/seasons/")
        guard let seasons = json["seasons"] as? [[String: Any]] else { return [] }
        return seasons.compactMap { season in
            guard let number = season["seasonNumber"] as? Int else { return nil }
            return TMDBSeasonSummary(
                seasonNumber: number,
                episodeCount: season["episodeCount"] as? Int ?? 0,
                name: season["name"] as? String
            )
        }
        .sorted { $0.seasonNumber < $1.seasonNumber }
    }

    public static func fetchSeasonEpisodes(showID: Int, season: Int) async throws -> [TMDBEpisodeSummary] {
        let json = try await backlotGET("api/tmdb/tv/\(showID)/seasons/\(season)/")
        guard let episodes = json["episodes"] as? [[String: Any]] else { return [] }
        return episodes.compactMap { episode in
            guard let number = episode["episodeNumber"] as? Int else { return nil }
            return TMDBEpisodeSummary(
                episodeNumber: number,
                name: episode["name"] as? String ?? "Episode \(number)",
                airDate: dateFromString(episode["airDate"] as? String),
                runtimeMinutes: episode["runtimeMinutes"] as? Int,
                stillPath: episode["stillPath"] as? String
            )
        }
        .sorted { $0.episodeNumber < $1.episodeNumber }
    }

    public static func catalogEntry(from result: PlaybillSearchResult) async throws -> CatalogEntry {
        switch result.kind {
        case .movie:
            return try await fetchMovie(id: result.tmdbID)
        case .tvShow:
            return try await fetchTVShow(id: result.tmdbID)
        case .episode:
            throw TMDBClientError.notFound
        }
    }

    public static func searchBestMatch(title: String, year: Int? = nil, kind: PlaybillMediaKind) async throws -> PlaybillSearchResult? {
        var items = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "kind", value: kind == .movie ? "movie" : "tvShow"),
        ]
        if let year {
            items.append(URLQueryItem(name: "year", value: String(year)))
        }
        let json = try await backlotGET("api/tmdb/best-match/", queryItems: items)
        guard let result = json["result"] as? [String: Any] else { return nil }
        return searchResult(from: result)
    }

    /// Bundled trending / popular / top-rated rails for Discover.
    public static func discoverHome(limit: Int = 12) async throws -> [PlaybillDiscoverSection] {
        let json = try await backlotGET(
            "api/tmdb/discover-home/",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
        guard let sections = json["sections"] as? [[String: Any]] else { return [] }
        return sections.compactMap(discoverSection(from:))
    }

    public static func recommendations(
        kind: PlaybillMediaKind,
        tmdbID: Int,
        limit: Int = 12
    ) async throws -> [PlaybillSearchResult] {
        let kindValue = kind == .movie ? "movie" : "tv"
        let json = try await backlotGET(
            "api/tmdb/recommendations/",
            queryItems: [
                URLQueryItem(name: "kind", value: kindValue),
                URLQueryItem(name: "tmdbID", value: String(tmdbID)),
                URLQueryItem(name: "limit", value: String(limit)),
            ]
        )
        guard let results = json["results"] as? [[String: Any]] else { return [] }
        return results.compactMap(searchResult(from:))
    }

    public static func trending(
        mediaType: String = "tv",
        window: String = "week",
        limit: Int = 20
    ) async throws -> [PlaybillSearchResult] {
        let json = try await backlotGET(
            "api/tmdb/trending/",
            queryItems: [
                URLQueryItem(name: "mediaType", value: mediaType),
                URLQueryItem(name: "window", value: window),
                URLQueryItem(name: "limit", value: String(limit)),
            ]
        )
        guard let results = json["results"] as? [[String: Any]] else { return [] }
        return results.compactMap(searchResult(from:))
    }

    // MARK: - Backlot transport

    private static func backlotGET(
        _ path: String,
        queryItems: [URLQueryItem] = []
    ) async throws -> [String: Any] {
        guard PlaybillPreferencesStore.isConfigured else {
            throw TMDBClientError.missingAPIKey
        }
        do {
            return try await BacklotHTTPClient.getJSON(path: path, queryItems: queryItems)
        } catch let error as BacklotClientError {
            throw mapBacklotError(error)
        } catch let error as TMDBClientError {
            throw error
        } catch {
            throw TMDBClientError.invalidResponse
        }
    }

    private static func mapBacklotError(_ error: BacklotClientError) -> TMDBClientError {
        switch error {
        case .notSignedIn, .invalidCredentials, .weakPassword:
            return .missingAPIKey
        case .networkUnavailable:
            return .networkUnavailable
        case .httpStatus(let code):
            return .httpStatus(code)
        case .invalidBaseURL, .invalidResponse, .serverMessage:
            return .invalidResponse
        }
    }

    private static func searchResult(from item: [String: Any]) -> PlaybillSearchResult? {
        guard let id = item["id"] as? String,
              let kindRaw = item["kind"] as? String,
              let kind = PlaybillMediaKind(rawValue: kindRaw),
              let tmdbID = item["tmdbID"] as? Int,
              let title = item["title"] as? String
        else {
            return nil
        }
        return PlaybillSearchResult(
            id: id,
            kind: kind,
            tmdbID: tmdbID,
            title: title,
            subtitle: item["subtitle"] as? String,
            year: item["year"] as? Int,
            overview: item["overview"] as? String,
            posterPath: item["posterPath"] as? String
        )
    }

    private static func discoverSection(from item: [String: Any]) -> PlaybillDiscoverSection? {
        guard let id = item["id"] as? String,
              let title = item["title"] as? String,
              let rawItems = item["items"] as? [[String: Any]]
        else {
            return nil
        }
        return PlaybillDiscoverSection(
            id: id,
            title: title,
            subtitle: item["subtitle"] as? String,
            items: rawItems.compactMap(searchResult(from:))
        )
    }

    private static func catalogEntry(fromBacklot json: [String: Any]) -> CatalogEntry? {
        guard let id = json["id"] as? String,
              let kindRaw = json["kind"] as? String,
              let kind = PlaybillMediaKind(rawValue: kindRaw),
              let tmdbID = json["tmdbID"] as? Int,
              let title = json["title"] as? String
        else {
            return nil
        }
        return CatalogEntry(
            id: id,
            kind: kind,
            tmdbID: tmdbID,
            parentShowID: json["parentShowID"] as? String,
            title: title,
            subtitle: json["subtitle"] as? String,
            year: json["year"] as? Int,
            overview: json["overview"] as? String,
            posterPath: json["posterPath"] as? String,
            backdropPath: json["backdropPath"] as? String,
            genres: json["genres"] as? [String] ?? [],
            runtimeMinutes: json["runtimeMinutes"] as? Int,
            seasonNumber: json["seasonNumber"] as? Int,
            episodeNumber: json["episodeNumber"] as? Int,
            episodeAirDate: dateFromString(json["episodeAirDate"] as? String),
            cachedAt: Date(),
            seriesStatus: json["seriesStatus"] as? String,
            seriesInProduction: json["seriesInProduction"] as? Bool,
            nextEpisodeAirDate: dateFromString(json["nextEpisodeAirDate"] as? String),
            totalEpisodeCount: json["totalEpisodeCount"] as? Int,
            lastAiredSeasonNumber: json["lastAiredSeasonNumber"] as? Int,
            lastAiredEpisodeNumber: json["lastAiredEpisodeNumber"] as? Int,
            lastEpisodeAirDate: dateFromString(json["lastEpisodeAirDate"] as? String)
        )
    }

    private static func dateFromString(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return PlaybillJSON.parseDateString(value)
    }
}
