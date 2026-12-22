import Foundation

/// Loads Up Next from Backlot (ranked). Merges local-only ready shows so
/// missing server snapshots never make an episode flash then vanish, and keeps
/// locally-watched progress ahead of a stale server payload.
@MainActor
public enum PlaybillProgrammeBuilder {
    public static let defaultContinuingDays = 14
    private static let recencyHalfLifeDays = 7.0
    private static let touchWindowDays = 30.0
    private static let touchTargetWatches = 4.0
    private static let continuityTargetWatches = 8.0
    private static let staleNudgeDays = 14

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

    /// Prefer Backlot order, but reconcile with local facts: if the server still
    /// points at an episode we already watched locally, swap in the local next
    /// episode (or drop the card when nothing is left). Keeps local-only ready
    /// items the server omitted (usually cold snapshots).
    public static func merge(
        server: PlaybillProgrammePayload,
        local: PlaybillProgrammePayload
    ) -> PlaybillProgrammePayload {
        var localItems: [String: PlaybillProgrammeItem] = [:]
        for section in local.sections {
            for item in section.items {
                localItems[item.id] = item
            }
        }

        var seenIDs = Set<String>()
        var sectionItems: [String: [PlaybillProgrammeItem]] = [:]
        var sectionMeta: [String: (title: String, subtitle: String?)] = [:]
        var order: [String] = []

        for section in server.sections {
            order.append(section.id)
            sectionMeta[section.id] = (section.title, section.subtitle)
            var items: [PlaybillProgrammeItem] = []
            for serverItem in section.items {
                let serverEpisodeWatched = isLocallyWatched(
                    episodeID: serverItem.nextEpisode.id,
                    showID: serverItem.id
                )
                if let localItem = localItems[serverItem.id] {
                    seenIDs.insert(serverItem.id)
                    if shouldPreferLocal(localItem, over: serverItem, serverEpisodeWatched: serverEpisodeWatched) {
                        items.append(localItem)
                    } else if !serverEpisodeWatched {
                        items.append(serverItem)
                    }
                } else if serverEpisodeWatched {
                    // Local store knows this episode is watched but cannot resolve
                    // the next slot yet — do not show a stale card.
                    continue
                } else {
                    seenIDs.insert(serverItem.id)
                    items.append(serverItem)
                }
            }
            if !items.isEmpty {
                sectionItems[section.id] = items
            }
        }

        for section in local.sections {
            let missing = section.items.filter { !seenIDs.contains($0.id) }
            guard !missing.isEmpty else { continue }
            if sectionItems[section.id] == nil {
                if sectionMeta[section.id] == nil {
                    order.append(section.id)
                }
                sectionMeta[section.id] = (section.title, section.subtitle)
                sectionItems[section.id] = []
            }
            seenIDs.formUnion(missing.map(\.id))
            sectionItems[section.id, default: []].append(contentsOf: missing)
            sectionItems[section.id]?.sort(by: rankedBefore)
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

    private static func shouldPreferLocal(
        _ local: PlaybillProgrammeItem,
        over server: PlaybillProgrammeItem,
        serverEpisodeWatched: Bool
    ) -> Bool {
        guard local.nextEpisode.id != server.nextEpisode.id else { return false }
        if serverEpisodeWatched { return true }
        if let localAt = local.lastWatchedAt, let serverAt = server.lastWatchedAt,
           localAt > serverAt.addingTimeInterval(1) {
            return true
        }
        return false
    }

    private static func isLocallyWatched(episodeID: String, showID: String) -> Bool {
        PlaybillShowProgress.watchedEpisodeIDs(for: showID).contains(episodeID)
    }

    /// Offline / unsigned-in mirror of Backlot grouping and ranking.
    public static func buildLocal(continuingDays: Int = defaultContinuingDays) -> PlaybillProgrammePayload {
        let now = Date()
        let cutoff = now.addingTimeInterval(-TimeInterval(continuingDays) * 24 * 60 * 60)
        let touchCutoff = now.addingTimeInterval(-touchWindowDays * 24 * 60 * 60)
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
            let recentWatchCount = feed.recentWatched.filter { $0.watchedAt >= touchCutoff }.count
            let watchedCount = feed.recentWatched.count
            let score = rankScore(
                lastWatched: last,
                watchedCount: watchedCount,
                recentWatchCount: recentWatchCount,
                missedCount: feed.missedCount,
                now: now
            )
            let daysSince = last.map { max(0, Int(now.timeIntervalSince($0) / 86_400)) }
            let item = PlaybillProgrammeItem(
                id: feed.id,
                show: feed.show,
                nextEpisode: episode,
                missedCount: feed.missedCount,
                watchedEpisodeCount: watchedCount,
                lastWatchedAt: last,
                hasEpisodeMetadata: feed.hasEpisodeMetadata,
                rankScore: score,
                daysSinceLastWatch: daysSince,
                staleNudge: (daysSince ?? 0) >= staleNudgeDays
            )
            if let last, last >= cutoff {
                continuing.append(item)
            } else if feed.missedCount > 1 || last != nil {
                catchUp.append(item)
            } else {
                ready.append(item)
            }
        }

        continuing.sort(by: rankedBefore)
        catchUp.sort(by: rankedBefore)
        ready.sort(by: rankedBefore)

        var sections: [PlaybillProgrammeSection] = []
        if !continuing.isEmpty {
            sections.append(.init(
                id: "upNext",
                title: "Up next",
                subtitle: "Picked up where you left off — active shows first, weights fading with time.",
                items: continuing
            ))
        }
        if !catchUp.isEmpty {
            sections.append(.init(
                id: "catchUp",
                title: "Catch up",
                subtitle: "Waiting for a return — recently stalled shows and easy re-entries first.",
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

    /// Mirrors Backlot `programme_service._rank_score` so offline order matches.
    public static func rankScore(
        lastWatched: Date?,
        watchedCount: Int,
        recentWatchCount: Int,
        missedCount: Int,
        now: Date = Date()
    ) -> Double {
        guard let lastWatched else { return 0 }
        let daysSince = max(0, now.timeIntervalSince(lastWatched) / 86_400)
        let recency = pow(0.5, daysSince / recencyHalfLifeDays)
        let touch = min(1, Double(recentWatchCount) / touchTargetWatches)
        let continuity = min(1, Double(watchedCount) / continuityTargetWatches)
        let quickWin = missedCount == 1 ? 0.04 : 0
        let score = 0.60 * recency + 0.25 * touch + 0.15 * continuity + quickWin
        return (score * 1_000_000).rounded() / 1_000_000
    }

    private static func rankedBefore(_ lhs: PlaybillProgrammeItem, _ rhs: PlaybillProgrammeItem) -> Bool {
        let lhsScore = lhs.rankScore ?? 0
        let rhsScore = rhs.rankScore ?? 0
        if lhsScore != rhsScore { return lhsScore > rhsScore }
        return lastWatchedDescending(lhs, rhs)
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
