import Foundation

// MARK: - Range

public enum PlaybillReelRange: String, CaseIterable, Identifiable, Sendable, Codable {
    case thirtyDays
    case year
    case allTime

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .thirtyDays: return "30 days"
        case .year: return "Year"
        case .allTime: return "All time"
        }
    }

    public var contextLabel: String {
        switch self {
        case .thirtyDays: return "Last 30 days"
        case .year: return "This year"
        case .allTime: return "All time"
        }
    }
}

// MARK: - Shared pieces

public struct PlaybillReelRankedItem: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let label: String
    public let hours: Double
    public let watches: Int
    public let posterPath: String?
    public let kind: PlaybillMediaKind?
    public let targetID: String?
}

public struct PlaybillReelTrendPoint: Identifiable, Sendable, Equatable, Codable {
    public let id: Date
    public let date: Date
    public let label: String
    public let hours: Double
}

public struct PlaybillReelHeatmapDay: Identifiable, Sendable, Equatable, Codable {
    public let id: Date
    public let date: Date
    public let hours: Double
    public let watches: Int

    public var intensity: Double {
        guard hours > 0 else { return 0 }
        return min(1, log2(1 + hours) / log2(1 + 6))
    }
}

public struct PlaybillReelWeekdayStat: Identifiable, Sendable, Equatable, Codable {
    public let id: Int
    public let weekday: Int
    public let shortLabel: String
    public let hours: Double
}

public struct PlaybillReelDaypartStat: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let label: String
    public let detail: String
    public let hours: Double
}

public struct PlaybillReelStreak: Sendable, Equatable, Codable {
    public let currentDays: Int
    public let longestDays: Int
    public let watchedToday: Bool
    public let lastWatchDay: Date?

    public static let empty = PlaybillReelStreak(
        currentDays: 0, longestDays: 0, watchedToday: false, lastWatchDay: nil
    )
}

public struct PlaybillReelCatchUpItem: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let show: CatalogEntry
    public let missedAiredCount: Int
    public let watchedEpisodeCount: Int
    public let nextEpisode: CatalogEntry?
    public let status: TrackedShowStatus
}

public struct PlaybillReelWatchingItem: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let show: CatalogEntry
    public let status: TrackedShowStatus
    public let watchedEpisodeCount: Int
    public let totalEpisodeCount: Int?
    public let nextEpisodeLabel: String?
    public let missedAiredCount: Int

    public var progressFraction: Double {
        guard let total = totalEpisodeCount, total > 0 else { return 0 }
        return min(1, Double(watchedEpisodeCount) / Double(total))
    }
}

public struct PlaybillReelRangeStats: Sendable, Equatable, Codable {
    public let watches: Int
    public let uniqueTitles: Int
    public let replays: Int
    public let hours: Double
    public let activeDays: Int
    public let filmHours: Double
    public let seriesHours: Double
    public let movieWatches: Int
    public let episodeWatches: Int
    public let latestTitle: String?
    public let latestWatchedAt: Date?
    public let trendPoints: [PlaybillReelTrendPoint]
    public let topTitles: [PlaybillReelRankedItem]
    public let topGenres: [PlaybillReelRankedItem]

    public static let empty = PlaybillReelRangeStats(
        watches: 0, uniqueTitles: 0, replays: 0, hours: 0, activeDays: 0,
        filmHours: 0, seriesHours: 0, movieWatches: 0, episodeWatches: 0,
        latestTitle: nil, latestWatchedAt: nil,
        trendPoints: [], topTitles: [], topGenres: []
    )
}

public struct PlaybillReelTrackedCounts: Sendable, Equatable, Codable {
    public let watching: Int
    public let waiting: Int
    public let planToWatch: Int
    public let completed: Int
    public let dropped: Int

    public var activeSeries: Int { watching + waiting }

    public static let empty = PlaybillReelTrackedCounts(
        watching: 0, waiting: 0, planToWatch: 0, completed: 0, dropped: 0
    )
}

// MARK: - Overview (always-on)

public struct PlaybillReelOverview: Sendable, Equatable, Codable {
    public let lifetimeHours: Double
    public let lifetimeWatches: Int
    public let lifetimeMovieWatches: Int
    public let lifetimeEpisodeWatches: Int
    public let streak: PlaybillReelStreak
    public let heatmap: [PlaybillReelHeatmapDay]
    public let weekdayStats: [PlaybillReelWeekdayStat]
    public let daypartStats: [PlaybillReelDaypartStat]
    public let catchUp: [PlaybillReelCatchUpItem]
    /// Full backlog size across all tracked shows (not limited to the catchUp preview list).
    public let catchUpEpisodeCount: Int
    public let catchUpShowCount: Int
    public let watchingNow: [PlaybillReelWatchingItem]
    public let trackedCounts: PlaybillReelTrackedCounts
    public let almostFinished: [PlaybillReelWatchingItem]
    public let serverRevision: Int?
    public let serverTime: Date?

    public static let empty = PlaybillReelOverview(
        lifetimeHours: 0,
        lifetimeWatches: 0,
        lifetimeMovieWatches: 0,
        lifetimeEpisodeWatches: 0,
        streak: .empty,
        heatmap: [],
        weekdayStats: [],
        daypartStats: [],
        catchUp: [],
        catchUpEpisodeCount: 0,
        catchUpShowCount: 0,
        watchingNow: [],
        trackedCounts: .empty,
        almostFinished: [],
        serverRevision: nil,
        serverTime: nil
    )

    public init(
        lifetimeHours: Double,
        lifetimeWatches: Int,
        lifetimeMovieWatches: Int,
        lifetimeEpisodeWatches: Int,
        streak: PlaybillReelStreak,
        heatmap: [PlaybillReelHeatmapDay],
        weekdayStats: [PlaybillReelWeekdayStat],
        daypartStats: [PlaybillReelDaypartStat],
        catchUp: [PlaybillReelCatchUpItem],
        catchUpEpisodeCount: Int,
        catchUpShowCount: Int,
        watchingNow: [PlaybillReelWatchingItem],
        trackedCounts: PlaybillReelTrackedCounts,
        almostFinished: [PlaybillReelWatchingItem],
        serverRevision: Int?,
        serverTime: Date?
    ) {
        self.lifetimeHours = lifetimeHours
        self.lifetimeWatches = lifetimeWatches
        self.lifetimeMovieWatches = lifetimeMovieWatches
        self.lifetimeEpisodeWatches = lifetimeEpisodeWatches
        self.streak = streak
        self.heatmap = heatmap
        self.weekdayStats = weekdayStats
        self.daypartStats = daypartStats
        self.catchUp = catchUp
        self.catchUpEpisodeCount = catchUpEpisodeCount
        self.catchUpShowCount = catchUpShowCount
        self.watchingNow = watchingNow
        self.trackedCounts = trackedCounts
        self.almostFinished = almostFinished
        self.serverRevision = serverRevision
        self.serverTime = serverTime
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lifetimeHours = try c.decode(Double.self, forKey: .lifetimeHours)
        lifetimeWatches = try c.decode(Int.self, forKey: .lifetimeWatches)
        lifetimeMovieWatches = try c.decode(Int.self, forKey: .lifetimeMovieWatches)
        lifetimeEpisodeWatches = try c.decode(Int.self, forKey: .lifetimeEpisodeWatches)
        streak = try c.decode(PlaybillReelStreak.self, forKey: .streak)
        heatmap = try c.decode([PlaybillReelHeatmapDay].self, forKey: .heatmap)
        weekdayStats = try c.decode([PlaybillReelWeekdayStat].self, forKey: .weekdayStats)
        daypartStats = try c.decode([PlaybillReelDaypartStat].self, forKey: .daypartStats)
        catchUp = try c.decode([PlaybillReelCatchUpItem].self, forKey: .catchUp)
        watchingNow = try c.decode([PlaybillReelWatchingItem].self, forKey: .watchingNow)
        trackedCounts = try c.decode(PlaybillReelTrackedCounts.self, forKey: .trackedCounts)
        almostFinished = try c.decode([PlaybillReelWatchingItem].self, forKey: .almostFinished)
        serverRevision = try c.decodeIfPresent(Int.self, forKey: .serverRevision)
        serverTime = try c.decodeIfPresent(Date.self, forKey: .serverTime)

        let previewMissed = catchUp.reduce(0) { $0 + $1.missedAiredCount }
        catchUpEpisodeCount = try c.decodeIfPresent(Int.self, forKey: .catchUpEpisodeCount) ?? previewMissed
        catchUpShowCount = try c.decodeIfPresent(Int.self, forKey: .catchUpShowCount) ?? catchUp.count
    }
}

// MARK: - Period (date-ranged)

public struct PlaybillReelPeriod: Sendable, Equatable, Codable {
    public let range: PlaybillReelRange
    public let previous30DaysHours: Double
    public let stats: PlaybillReelRangeStats
    public let serverRevision: Int?
    public let serverTime: Date?

    public static func empty(range: PlaybillReelRange = .thirtyDays) -> PlaybillReelPeriod {
        PlaybillReelPeriod(
            range: range,
            previous30DaysHours: 0,
            stats: .empty,
            serverRevision: nil,
            serverTime: nil
        )
    }
}

// MARK: - Duration formatting

public enum PlaybillDurationFormatter {
    private static let hoursPerDay = 24.0
    private static let hoursPerMonth = 24.0 * 30.4375
    private static let hoursPerYear = 24.0 * 365.25

    public static func compact(hours: Double) -> String {
        guard hours.isFinite, hours > 0 else { return "0m" }
        if hours < 1 {
            return "\(max(1, Int((hours * 60).rounded())))m"
        }
        if hours < hoursPerDay {
            let decimals = hours >= 10 ? 0 : 1
            let value = (hours * pow(10, Double(decimals))).rounded() / pow(10, Double(decimals))
            if decimals == 0 { return "\(Int(value))h" }
            return String(format: "%.\(decimals)fh", value)
        }
        return compound(hours: hours)
    }

    private static func compound(hours: Double) -> String {
        var remaining = Int((hours * 60).rounded())
        let units: [(label: String, minutes: Int)] = [
            ("y", Int(hoursPerYear * 60)),
            ("mo", Int(hoursPerMonth * 60)),
            ("d", Int(hoursPerDay * 60)),
            ("h", 60)
        ]
        var parts: [String] = []
        for unit in units {
            let value = remaining / unit.minutes
            guard value > 0 else { continue }
            parts.append("\(value)\(unit.label)")
            remaining -= value * unit.minutes
            if parts.count == 2 { break }
        }
        return parts.isEmpty ? "\(max(1, remaining))m" : parts.joined(separator: " ")
    }
}
