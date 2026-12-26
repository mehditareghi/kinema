import Foundation

/// Loads Up Next from Kinema (ranked). Merges local-only ready shows so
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

    /// Passive views show cached data for this long before a background refresh
    /// is considered. Explicit mutations/sync invalidate immediately.
    public static let cacheTTL: TimeInterval = 15 * 60
    private static let retryCooldown: TimeInterval = 60

    private static var memoryPayload: PlaybillProgrammePayload?
    private static var memoryPayloadAt: Date?
    private static var memoryPayloadAccount: String?
    private static var cacheDirty = false
    private static var lastNetworkAttemptAt: Date?
    private static var localSnapshotCache: [Int: PlaybillProgrammePayload] = [:]

    /// Synchronous, network-free payload for the first frame. Merges the local
    /// Playbill so recent local changes never flash away behind stale server rows.
    public static func snapshot(continuingDays: Int = defaultContinuingDays) -> PlaybillProgrammePayload {
        let local: PlaybillProgrammePayload
        if let cachedLocal = localSnapshotCache[continuingDays] {
            local = cachedLocal
        } else {
            local = buildLocal(continuingDays: continuingDays)
            localSnapshotCache[continuingDays] = local
        }
        if KinemaAuthStore.isSignedIn, let server = cachedServerPayload(continuingDays: continuingDays) {
            return merge(server: server, local: local)
        }
        return local
    }

    /// Shows whose Up next card should carry a NEW marker (one card per show).
    /// Tab badges, section counts, and shelf markers all use this definition so
    /// "N new" always equals the NEW cards visible in the programme.
    public static func newEpisodeShowIDs(
        continuingDays: Int = defaultContinuingDays,
        relativeTo now: Date = Date()
    ) -> Set<String> {
        let payload = snapshot(continuingDays: continuingDays)
        var ids = Set<String>()
        for section in payload.sections {
            for item in section.items where PlaybillShowProgress.isNewlyAired(
                item.nextEpisode.episodeAirDate,
                relativeTo: now
            ) {
                ids.insert(item.id)
            }
        }
        return ids
    }

    /// Cached payload if one is already available, without building local state.
    public static func cachedSnapshot(
        continuingDays: Int = defaultContinuingDays
    ) -> PlaybillProgrammePayload? {
        guard let local = localSnapshotCache[continuingDays] else { return nil }
        if KinemaAuthStore.isSignedIn,
           let server = cachedServerPayload(continuingDays: continuingDays) {
            return merge(server: server, local: local)
        }
        return local
    }

    /// Mark the server programme cache dirty. Called on local Playbill changes,
    /// completed syncs, and account changes. The last payload stays visible
    /// while the next refresh runs (stale-while-revalidate).
    public static func invalidate() {
        cacheDirty = true
        lastNetworkAttemptAt = nil
        localSnapshotCache.removeAll()
    }

    public static func needsRefresh(
        continuingDays: Int = defaultContinuingDays,
        now: Date = Date()
    ) -> Bool {
        guard KinemaAuthStore.isSignedIn else { return false }
        guard networkAttemptAllowed(now: now) else { return false }
        if cacheDirty { return true }
        guard let cached = cachedServerEntry(continuingDays: continuingDays) else { return true }
        let fetchedAt = cached.at ?? .distantPast
        return now.timeIntervalSince(fetchedAt) >= cacheTTL
    }

    public static func load(
        continuingDays: Int = defaultContinuingDays,
        forceNetwork: Bool = false
    ) async -> (payload: PlaybillProgrammePayload, source: KinemaProgrammeClient.Source) {
        let local = buildLocal(continuingDays: continuingDays)
        guard KinemaAuthStore.isSignedIn else {
            return (local, .cache)
        }
        let cached = cachedServerPayload(continuingDays: continuingDays)
        let shouldFetch = forceNetwork || needsRefresh(continuingDays: continuingDays)
        guard shouldFetch else {
            if let cached { return (merge(server: cached, local: local), .cache) }
            return (local, .cache)
        }

        let account = KinemaAuthStore.accountStorageKey
        lastNetworkAttemptAt = Date()
        do {
            let payload = try await KinemaProgrammeClient.fetch(continuingDays: continuingDays)
            guard KinemaAuthStore.accountStorageKey == account else {
                return (buildLocal(continuingDays: continuingDays), .cache)
            }
            KinemaProgrammeClient.saveCache(payload)
            memoryPayload = payload
            memoryPayloadAt = Date()
            memoryPayloadAccount = account
            cacheDirty = false
            return (merge(server: payload, local: local), .network)
        } catch {
            if let cached { return (merge(server: cached, local: local), .cache) }
            return (local, .cache)
        }
    }

    private static func cachedServerEntry(
        continuingDays: Int
    ) -> (payload: PlaybillProgrammePayload, at: Date?)? {
        let account = KinemaAuthStore.accountStorageKey
        if let memoryPayload,
           memoryPayloadAccount == account,
           memoryPayload.continuingDays == continuingDays {
            return (memoryPayload, memoryPayloadAt)
        }
        if let disk = KinemaProgrammeClient.cached(),
           disk.continuingDays == continuingDays {
            memoryPayload = disk
            memoryPayloadAt = KinemaProgrammeClient.cacheDate()
            memoryPayloadAccount = account
            return (disk, memoryPayloadAt)
        }
        return nil
    }

    private static func cachedServerPayload(continuingDays: Int) -> PlaybillProgrammePayload? {
        cachedServerEntry(continuingDays: continuingDays)?.payload
    }

    private static func networkAttemptAllowed(now: Date = Date()) -> Bool {
        guard let last = lastNetworkAttemptAt else { return true }
        return now.timeIntervalSince(last) >= retryCooldown
    }

    /// Prefer Kinema order, but reconcile with local facts: if the server still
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

    /// Offline / unsigned-in mirror of Kinema grouping and ranking.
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
            if last == nil {
                // Never started: keep separate from shows the user paused.
                ready.append(item)
            } else if let last, last >= cutoff {
                continuing.append(item)
            } else {
                catchUp.append(item)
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
                subtitle: "Started earlier, left waiting — easy re-entries first.",
                items: catchUp
            ))
        }
        if !ready.isEmpty {
            sections.append(.init(
                id: "readyToStart",
                title: "Ready to start",
                subtitle: "Not started yet — aired episodes are waiting.",
                items: ready
            ))
        }
        return PlaybillProgrammePayload(continuingDays: continuingDays, sections: sections)
    }

    /// Mirrors Kinema `programme_service._rank_score` so offline order matches.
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
