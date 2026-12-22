import Foundation

/// Air schedule for tracked series — recent aired + upcoming unwatched episodes.
@MainActor
public enum PlaybillScheduleBuilder {
    public static let defaultHorizonDays = 30
    /// Include recently aired unwatched episodes for the Out now lane.
    public static let defaultLookbackDays = 7

    /// Statuses that belong on the air calendar (active + waitlist + plan-to-watch).
    private static let scheduleStatuses: Set<TrackedShowStatus> = [
        .watching, .waiting, .planToWatch
    ]

    /// Lightweight first paint from local snapshots. Call `warmTrackedShows()` to refresh cold maps.
    public static func build(
        horizonDays: Int = defaultHorizonDays,
        lookbackDays: Int = defaultLookbackDays,
        now: Date = Date()
    ) -> [PlaybillScheduleDay] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let endExclusive = calendar.date(byAdding: .day, value: horizonDays + 1, to: today),
              let startInclusive = calendar.date(byAdding: .day, value: -max(0, lookbackDays), to: today)
        else {
            return []
        }

        var items: [PlaybillScheduleItem] = []
        for tracked in PlaybillStore.trackedShows() {
            guard scheduleStatuses.contains(tracked.status) else { continue }
            guard let show = PlaybillStore.entry(for: tracked.targetID), show.kind == .tvShow else { continue }
            guard let snapshot = PlaybillStore.showMetadataSnapshot(for: show.id) else { continue }

            let watched = PlaybillShowProgress.watchedEpisodeIDs(for: show.id)
            let nextUnwatchedID = PlaybillShowProgress.peekNextEpisode(for: show.id, watched: watched)?.id

            for season in snapshot.seasons where season.seasonNumber > 0 {
                for episode in season.episodes {
                    guard let airDate = episode.airDate else { continue }
                    let day = calendar.startOfDay(for: airDate)
                    guard day >= startInclusive, day < endExclusive else { continue }

                    let episodeID = CatalogEntry.episodeID(
                        showTmdbID: show.tmdbID,
                        season: season.seasonNumber,
                        episode: episode.episodeNumber
                    )
                    if watched.contains(episodeID) { continue }

                    let entry = episodeEntry(
                        show: show,
                        season: season.seasonNumber,
                        episode: episode
                    )
                    items.append(
                        PlaybillScheduleItem(
                            id: "\(show.id)-\(episodeID)-\(day.timeIntervalSince1970)",
                            show: show,
                            episode: entry,
                            airDate: airDate,
                            trackedStatus: tracked.status,
                            isNextUnwatched: episodeID == nextUnwatchedID
                        )
                    )
                }
            }
        }

        items.sort { lhs, rhs in
            if lhs.airDate != rhs.airDate { return lhs.airDate < rhs.airDate }
            let lShow = lhs.show.title
            let rShow = rhs.show.title
            if lShow != rShow { return lShow.localizedStandardCompare(rShow) == .orderedAscending }
            let lSeason = lhs.episode.seasonNumber ?? 0
            let rSeason = rhs.episode.seasonNumber ?? 0
            if lSeason != rSeason { return lSeason < rSeason }
            return (lhs.episode.episodeNumber ?? 0) < (rhs.episode.episodeNumber ?? 0)
        }

        var grouped: [(Date, [PlaybillScheduleItem])] = []
        var currentDay: Date?
        var currentItems: [PlaybillScheduleItem] = []
        for item in items {
            let day = calendar.startOfDay(for: item.airDate)
            if currentDay != day {
                if let currentDay, !currentItems.isEmpty {
                    grouped.append((currentDay, currentItems))
                }
                currentDay = day
                currentItems = [item]
            } else {
                currentItems.append(item)
            }
        }
        if let currentDay, !currentItems.isEmpty {
            grouped.append((currentDay, currentItems))
        }

        return grouped.map { day, dayItems in
            PlaybillScheduleDay(
                date: day,
                title: dayTitle(day, calendar: calendar),
                items: dayItems
            )
        }
    }

    /// Opportunistically warm episode maps for schedule-eligible shows (network when configured).
    public static func warmTrackedShows() async {
        let targets = PlaybillStore.trackedShows()
            .filter { scheduleStatuses.contains($0.status) }
            // Prefer actively watching / waiting before plan-to-watch.
            .sorted { lhs, rhs in
                scheduleWarmPriority(lhs.status) < scheduleWarmPriority(rhs.status)
            }
            .map(\.targetID)
        for targetID in targets {
            let snapshot = PlaybillStore.showMetadataSnapshot(for: targetID)
            if snapshot?.hasCompleteEpisodeMap == true { continue }
            await PlaybillShowProgress.warmCache(for: targetID)
        }
    }

    /// Prefer Kinema when it has rows; never let an empty server wipe a richer local map.
    public static func load(
        horizonDays: Int = defaultHorizonDays,
        lookbackDays: Int = defaultLookbackDays,
        forceNetwork: Bool = false
    ) async -> (days: [PlaybillScheduleDay], source: KinemaScheduleClient.Source) {
        let local = build(horizonDays: horizonDays, lookbackDays: lookbackDays)
        if KinemaAuthStore.isSignedIn {
            do {
                let (payload, source) = try await KinemaScheduleClient.load(
                    horizonDays: horizonDays,
                    lookbackDays: lookbackDays,
                    forceNetwork: forceNetwork
                )
                let serverDays = localizeTitles(payload.days)
                if serverDays.isEmpty, !local.isEmpty {
                    return (local, .cache)
                }
                return (serverDays, source)
            } catch {
                if !local.isEmpty { return (local, .cache) }
                if let cached = KinemaScheduleClient.cached(horizonDays: horizonDays, lookbackDays: lookbackDays) {
                    return (localizeTitles(cached.days), .cache)
                }
                return (local, .cache)
            }
        }
        return (local, .cache)
    }

    private static func scheduleWarmPriority(_ status: TrackedShowStatus) -> Int {
        switch status {
        case .watching: return 0
        case .waiting: return 1
        case .planToWatch: return 2
        case .completed, .dropped: return 9
        }
    }

    public static func localizeTitles(_ days: [PlaybillScheduleDay]) -> [PlaybillScheduleDay] {
        let calendar = Calendar.current
        return days.map { day in
            PlaybillScheduleDay(
                date: calendar.startOfDay(for: day.date),
                title: dayTitle(calendar.startOfDay(for: day.date), calendar: calendar),
                items: day.items
            )
        }
    }

    private static func dayTitle(_ day: Date, calendar: Calendar) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        if calendar.isDateInTomorrow(day) { return "Tomorrow" }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMM d"
        return formatter.string(from: day)
    }

    private static func episodeEntry(
        show: CatalogEntry,
        season: Int,
        episode: PlaybillCachedEpisode
    ) -> CatalogEntry {
        let episodeID = CatalogEntry.episodeID(
            showTmdbID: show.tmdbID,
            season: season,
            episode: episode.episodeNumber
        )
        if let existing = PlaybillStore.entry(for: episodeID) {
            return existing
        }
        return CatalogEntry(
            id: episodeID,
            kind: .episode,
            tmdbID: show.tmdbID,
            parentShowID: show.id,
            title: show.title,
            subtitle: episode.name,
            year: nil,
            overview: nil,
            posterPath: episode.stillPath ?? show.posterPath,
            backdropPath: episode.stillPath,
            genres: [],
            runtimeMinutes: episode.runtimeMinutes,
            seasonNumber: season,
            episodeNumber: episode.episodeNumber,
            episodeAirDate: episode.airDate,
            cachedAt: Date(),
            voteAverage: episode.voteAverage,
            voteCount: episode.voteCount
        )
    }
}
