import Foundation
import KinemaWidgetSupport
#if canImport(WidgetKit) && os(iOS)
import WidgetKit
#endif

/// Publishes a slim Up Next + On the air snapshot for home/lock-screen widgets (L1).
@MainActor
public enum PlaybillWidgetSnapshotPublisher {
    public static let playbillDeepLink = "kinema://playbill"
    public static let airDeepLink = "kinema://playbill?section=air"

    /// Rebuild from current programme + schedule caches and reload widget timelines.
    public static func publish() async {
        #if os(iOS)
        let snapshot = await build()
        WidgetSnapshotStore.write(snapshot)
        reloadTimelines()
        #endif
    }

    public static func build() async -> WidgetSnapshot {
        let (programme, _) = await PlaybillProgrammeBuilder.load(forceNetwork: false)
        let (days, _) = await PlaybillScheduleBuilder.load(
            horizonDays: PlaybillScheduleBuilder.defaultHorizonDays,
            lookbackDays: 0,
            forceNetwork: false
        )

        let nextUp = firstProgrammeCard(from: programme)
        let upcoming = upcomingCards(from: days, limit: 4)
        return WidgetSnapshot(updatedAt: Date(), nextUp: nextUp, upcoming: upcoming)
    }

    private static func firstProgrammeCard(from payload: PlaybillProgrammePayload) -> WidgetEpisodeCard? {
        let preferred = ["upNext", "catchUp", "readyToStart"]
        for id in preferred {
            if let item = payload.sections.first(where: { $0.id == id })?.items.first {
                return card(from: item, deepLink: playbillDeepLink)
            }
        }
        if let item = payload.sections.flatMap(\.items).first {
            return card(from: item, deepLink: playbillDeepLink)
        }
        return nil
    }

    private static func card(from item: PlaybillProgrammeItem, deepLink: String) -> WidgetEpisodeCard {
        let episode = item.nextEpisode
        let code: String?
        if let season = episode.seasonNumber, let number = episode.episodeNumber {
            code = String(format: "S%02dE%02d", season, number)
        } else {
            code = nil
        }
        let episodeTitle = episode.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        return WidgetEpisodeCard(
            id: item.id,
            showTitle: item.show.title,
            episodeCode: code,
            episodeTitle: (episodeTitle?.isEmpty == false) ? episodeTitle : nil,
            airDate: episode.episodeAirDate,
            dayLabel: nil,
            deepLink: deepLink
        )
    }

    private static func upcomingCards(from days: [PlaybillScheduleDay], limit: Int) -> [WidgetEpisodeCard] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var cards: [WidgetEpisodeCard] = []
        for day in days {
            let airDay = calendar.startOfDay(for: day.date)
            guard airDay >= today else { continue }
            for item in day.items where item.isNextUnwatched {
                cards.append(
                    WidgetEpisodeCard(
                        id: item.id,
                        showTitle: item.show.title,
                        episodeCode: item.episodeCode,
                        episodeTitle: {
                            let title = item.episode.subtitle
                                ?? item.episode.title
                            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty { return nil }
                            if trimmed.caseInsensitiveCompare(item.show.title) == .orderedSame { return nil }
                            return trimmed
                        }(),
                        airDate: item.airDate,
                        dayLabel: dayLabel(for: airDay, calendar: calendar),
                        deepLink: airDeepLink
                    )
                )
                if cards.count >= limit { return cards }
            }
        }
        return cards
    }

    private static func dayLabel(for day: Date, calendar: Calendar) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInTomorrow(day) { return "Tomorrow" }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE"
        return formatter.string(from: day)
    }

    private static func reloadTimelines() {
        #if canImport(WidgetKit) && os(iOS)
        WidgetCenter.shared.reloadTimelines(ofKind: "KinemaPlaybillWidget")
        #endif
    }
}
