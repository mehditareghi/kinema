import Foundation

/// Loads Up Next from Backlot (ordered). Merges local-only ready shows so
/// missing server snapshots never make an episode flash then vanish.
@MainActor
public enum PlaybillProgrammeBuilder {
    public static let defaultContinuingDays = 14

    public static func load(
        continuingDays: Int = defaultContinuingDays,
        forceNetwork: Bool = false
    ) async -> (payload: PlaybillProgrammePayload, source: BacklotProgrammeClient.Source) {
        let local = buildLocal(continuingDays: continuingDays)
        if BacklotAuthStore.isSignedIn {
            do {
                let (payload, source) = try await BacklotProgrammeClient.load(
                    continuingDays: continuingDays,
                    forceNetwork: forceNetwork
                )
                return (merge(server: payload, local: local), source)
            } catch {
                if !local.sections.isEmpty { return (local, .cache) }
                if let cached = BacklotProgrammeClient.cached() {
                    return (merge(server: cached, local: local), .cache)
                }
                return (local, .cache)
            }
        }
        return (local, .cache)
    }

    /// Prefer Backlot order; keep local ready items the server omitted (usually cold snapshots).
    public static func merge(
        server: PlaybillProgrammePayload,
        local: PlaybillProgrammePayload
    ) -> PlaybillProgrammePayload {
        let serverIDs = Set(server.sections.flatMap(\.items).map(\.id))
        var sectionItems: [String: [PlaybillProgrammeItem]] = [:]
        var sectionMeta: [String: (title: String, subtitle: String?)] = [:]
        var order: [String] = []

        for section in server.sections {
            order.append(section.id)
            sectionMeta[section.id] = (section.title, section.subtitle)
            sectionItems[section.id] = section.items
        }

        for section in local.sections {
            let missing = section.items.filter { !serverIDs.contains($0.id) }
            guard !missing.isEmpty else { continue }
            if sectionItems[section.id] == nil {
                order.append(section.id)
                sectionMeta[section.id] = (section.title, section.subtitle)
                sectionItems[section.id] = []
            }
            sectionItems[section.id, default: []].append(contentsOf: missing)
            sectionItems[section.id]?.sort(by: lastWatchedDescending)
        }

        let sections = order.compactMap { id -> PlaybillProgrammeSection? in
            guard let items = sectionItems[id], !items.isEmpty else { return nil }
            let meta = sectionMeta[id] ?? (id, nil)
            return PlaybillProgrammeSection(
                id: id,
                title: meta.title,
                subtitle: meta.subtitle,
                items: items
            )
        }
        return PlaybillProgrammePayload(
            serverTime: server.serverTime,
            continuingDays: server.continuingDays,
            sections: sections
        )
    }

    /// Offline / unsigned-in mirror of Backlot grouping.
    public static func buildLocal(continuingDays: Int = defaultContinuingDays) -> PlaybillProgrammePayload {
        let cutoff = Date().addingTimeInterval(-TimeInterval(continuingDays) * 24 * 60 * 60)
        let feeds = PlaybillShowFeedBuilder.buildLightweight()
        var continuing: [PlaybillProgrammeItem] = []
        var catchUp: [PlaybillProgrammeItem] = []
        var ready: [PlaybillProgrammeItem] = []

        for feed in feeds {
            guard let episode = feed.nextEpisode else { continue }
            guard PlaybillShowProgress.episodeAvailability(for: episode, in: feed.show.id).canMarkWatched else {
                continue
            }
            let last = feed.recentWatched.map(\.watchedAt).max()
            let item = PlaybillProgrammeItem(
                id: feed.id,
                show: feed.show,
                nextEpisode: episode,
                missedCount: feed.missedCount,
                lastWatchedAt: last,
                hasEpisodeMetadata: feed.hasEpisodeMetadata
            )
            if let last, last >= cutoff {
                continuing.append(item)
            } else if feed.missedCount > 1 || last != nil {
                catchUp.append(item)
            } else {
                ready.append(item)
            }
        }

        continuing.sort(by: lastWatchedDescending)
        catchUp.sort(by: lastWatchedDescending)
        ready.sort(by: lastWatchedDescending)

        var sections: [PlaybillProgrammeSection] = []
        if !continuing.isEmpty {
            sections.append(.init(
                id: "upNext",
                title: "Up next",
                subtitle: "Picked up where you left off — most recent first.",
                items: continuing
            ))
        }
        if !catchUp.isEmpty {
            sections.append(.init(
                id: "catchUp",
                title: "Catch up",
                subtitle: "Episodes waiting from shows you’ve been in.",
                items: catchUp
            ))
        }
        if !ready.isEmpty {
            sections.append(.init(
                id: "readyToStart",
                title: "Ready to start",
                subtitle: "Aired and available — you haven’t opened these yet.",
                items: ready
            ))
        }
        return PlaybillProgrammePayload(continuingDays: continuingDays, sections: sections)
    }

    private static func lastWatchedDescending(_ lhs: PlaybillProgrammeItem, _ rhs: PlaybillProgrammeItem) -> Bool {
        switch (lhs.lastWatchedAt, rhs.lastWatchedAt) {
        case let (l?, r?) where l != r: return l > r
        case (_?, nil): return true
        case (nil, _?): return false
        default: return lhs.show.title.localizedStandardCompare(rhs.show.title) == .orderedAscending
        }
    }
}
