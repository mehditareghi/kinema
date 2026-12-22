import Foundation
import KinemaCore

/// Production sync: paginated resource pulls + small batch upserts.
/// Local `playbill.json` is a cache. No full-diary snapshot download/upload.
@MainActor
public enum BacklotPlaybillSync {
    private static let sinceKey = "backlot.playbill.since"
    private static let revisionKey = "backlot.playbill.lastServerRevision"
    private static var pushTask: Task<Void, Never>?
    private static var isApplyingRemote = false
    private static var isSyncing = false
    private static var pendingActivityIDs: Set<UUID> = []
    private static var pendingDeletedActivityIDs: Set<UUID> = []
    private static var pendingCatalogIDs: Set<String> = []
    private static var pendingTrackedIDs: Set<String> = []
    private static var pendingResumeKeys: Set<String> = []
    private static var pendingResumeDeleteKeys: Set<String> = []
    private static let pendingDeletesKey = "backlot.playbill.pendingActivityDeletes"
    private static let pendingResumeDeletesKey = "backlot.playbill.pendingResumeDeletes"

    public private(set) static var lastError: String?
    public static var isSyncInProgress: Bool { isSyncing }

    /// Match server MAX_LIMIT — fewer round-trips on first sync.
    private static let pageLimit = 500
    private static var backgroundSyncTask: Task<Void, Never>?

    public static var lastSince: String? {
        get { UserDefaults.standard.string(forKey: sinceKey) }
        set { UserDefaults.standard.set(newValue, forKey: sinceKey) }
    }

    public static var lastServerRevision: Int {
        get { UserDefaults.standard.integer(forKey: revisionKey) }
        set { UserDefaults.standard.set(newValue, forKey: revisionKey) }
    }

    /// Fire-and-forget sync for sign-in / app launch — never block the UI.
    public static func syncInBackground() {
        guard BacklotAuthStore.isSignedIn else { return }
        backgroundSyncTask?.cancel()
        backgroundSyncTask = Task { @MainActor in
            do {
                _ = try await syncNow()
            } catch is CancellationError {
                // superseded
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    /// Pull changed pages, then flush small local mutation queues.
    @discardableResult
    public static func syncNow() async throws -> SyncResult {
        guard BacklotAuthStore.isSignedIn else { throw BacklotClientError.notSignedIn }
        guard !isSyncing else {
            return SyncResult(pulledActivities: 0, serverRevision: lastServerRevision, pushed: false)
        }
        isSyncing = true
        defer { isSyncing = false }
        lastError = nil
        loadPersistedDeletes()
        loadPersistedResumeDeletes()
        // Clear local finish-time ghosts before pull can rehydrate Continue.
        _ = PlaybillStore.scrubSupersededPlaybackProgress()

        do {
            let status = try await fetchStatus()
            let sinceBeforePull = lastSince
            // Diary first so the UI fills before heavy catalog pages finish.
            let pulled = try await pullPriorityThenRest(since: sinceBeforePull)
            let localCount = PlaybillStore.rawDatabase().activities.count
            if status.activityCount > 0, localCount == 0 {
                throw BacklotClientError.serverMessage(
                    "Cloud Playbill is available but did not load into this device."
                )
            }
            // Push local watches that may have been logged without a queue note
            // (e.g. older builds / batch mark-watched paths).
            enqueueLocalActivitiesForPush(since: sinceBeforePull)
            let pushed = try await flushPendingUpserts()
            return SyncResult(
                pulledActivities: pulled,
                serverRevision: lastServerRevision,
                pushed: pushed
            )
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    // MARK: - Mutation hooks (write-through queues)

    private static func enqueueLocalActivitiesForPush(since: String?) {
        // Re-upsert recent local watches (idempotent by UUID) so mark-watched
        // paths that forgot to queue still reach Backlot after the next sync.
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        let sinceDate = since.flatMap(PlaybillJSON.parseDateString)
        let cutoff = sinceDate.map { min($0, weekAgo) } ?? weekAgo
        let recent = PlaybillStore.rawDatabase().activities.filter { $0.watchedAt >= cutoff }
        for activity in recent {
            pendingActivityIDs.insert(activity.id)
            pendingCatalogIDs.insert(activity.targetID)
        }
    }

    public static func noteActivityChanged(_ id: UUID) {
        guard BacklotAuthStore.isSignedIn else { return }
        pendingDeletedActivityIDs.remove(id)
        persistPendingDeletes()
        pendingActivityIDs.insert(id)
        scheduleFlush()
    }

    public static func noteActivityRemoved(_ id: UUID) {
        guard BacklotAuthStore.isSignedIn else { return }
        pendingActivityIDs.remove(id)
        pendingDeletedActivityIDs.insert(id)
        persistPendingDeletes()
        scheduleFlush()
    }

    public static func noteCatalogChanged(_ targetID: String) {
        guard BacklotAuthStore.isSignedIn else { return }
        pendingCatalogIDs.insert(targetID)
        scheduleFlush()
    }

    public static func noteTrackedChanged(_ targetID: String) {
        guard BacklotAuthStore.isSignedIn else { return }
        pendingTrackedIDs.insert(targetID)
        scheduleFlush()
    }

    public static func noteResumeChanged(_ key: String) {
        guard BacklotAuthStore.isSignedIn else { return }
        pendingResumeDeleteKeys.remove(key)
        persistPendingResumeDeletes()
        pendingResumeKeys.insert(key)
        scheduleFlush()
    }

    public static func noteResumeRemoved(_ key: String) {
        guard BacklotAuthStore.isSignedIn else { return }
        pendingResumeKeys.remove(key)
        pendingResumeDeleteKeys.insert(key)
        persistPendingResumeDeletes()
        scheduleFlush()
    }

    public static func schedulePushAfterLocalSave() {
        // Kept for call sites; full-document push is gone.
        scheduleFlush()
    }

    // MARK: - Pull (paginated)

    @discardableResult
    private static func pullPriorityThenRest(since: String?) async throws -> Int {
        isApplyingRemote = true
        defer { isApplyingRemote = false }

        var latestServerTime = since
        var activityAdds = 0

        // Priority: diary + continue-watching so Playbill isn't empty during catalog hydrate.
        activityAdds += try await pullResource(
            path: "api/playbill/activities/",
            since: since,
            serverTime: &latestServerTime
        ) { results in
            try PlaybillStore.applyRemoteActivities(results)
        }

        try await pullResource(
            path: "api/playbill/tracked/",
            since: since,
            serverTime: &latestServerTime
        ) { results in
            try PlaybillStore.applyRemoteTracked(results)
        }

        try await pullResource(
            path: "api/playbill/resume/",
            since: since,
            serverTime: &latestServerTime
        ) { results in
            try PlaybillStore.applyRemoteResume(results)
        }

        try await pullResource(
            path: "api/playbill/lists/",
            since: since,
            serverTime: &latestServerTime
        ) { results in
            try PlaybillStore.applyRemoteLists(results)
        }

        try await pullResource(
            path: "api/playbill/list-items/",
            since: since,
            serverTime: &latestServerTime
        ) { results in
            try PlaybillStore.applyRemoteListItems(results)
        }

        try await pullResource(
            path: "api/playbill/catalog/",
            since: since,
            serverTime: &latestServerTime
        ) { results in
            try PlaybillStore.applyRemoteCatalog(results)
        }

        try await pullResource(
            path: "api/playbill/memories/",
            since: since,
            serverTime: &latestServerTime
        ) { results in
            try PlaybillStore.applyRemoteMemories(results)
        }

        try await pullResource(
            path: "api/playbill/snapshots/",
            since: since,
            serverTime: &latestServerTime
        ) { results in
            try PlaybillStore.applyRemoteSnapshots(results)
        }

        try await pullResource(
            path: "api/playbill/media-links/",
            since: since,
            serverTime: &latestServerTime
        ) { results in
            try PlaybillStore.applyRemoteMediaLinks(results)
        }

        if let latestServerTime {
            lastSince = latestServerTime
        }
        return activityAdds
    }

    @discardableResult
    private static func pullResource(
        path: String,
        since: String?,
        serverTime: inout String?,
        apply: ([Any]) throws -> Int
    ) async throws -> Int {
        var cursor: String?
        var total = 0
        repeat {
            var items: [URLQueryItem] = [
                URLQueryItem(name: "limit", value: String(pageLimit))
            ]
            if let since, !since.isEmpty {
                items.append(URLQueryItem(name: "since", value: since))
            }
            if let cursor, !cursor.isEmpty {
                items.append(URLQueryItem(name: "cursor", value: cursor))
            }
            let json = try await BacklotHTTPClient.getJSON(path: path, queryItems: items)
            if let t = json["serverTime"] as? String {
                serverTime = t
            }
            let results = json["results"] as? [Any] ?? []
            total += try apply(results)
            let hasMore = json["hasMore"] as? Bool ?? false
            cursor = json["nextCursor"] as? String
            if !hasMore { break }
        } while true
        return total
    }

    // MARK: - Push (pending only)

    private static func scheduleFlush() {
        guard BacklotAuthStore.isSignedIn, !isApplyingRemote else { return }
        loadPersistedDeletes()
        pushTask?.cancel()
        pushTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            do {
                _ = try await flushPendingUpserts()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    @discardableResult
    private static func flushPendingUpserts() async throws -> Bool {
        let db = PlaybillStore.rawDatabase()
        var didPush = false

        if !pendingDeletedActivityIDs.isEmpty {
            let deleteIDs = Array(pendingDeletedActivityIDs)
            try await postActivityMutations(upserts: [] as [WatchActivity], deletes: deleteIDs)
            pendingDeletedActivityIDs.subtract(deleteIDs)
            persistPendingDeletes()
            didPush = true
        }

        if !pendingActivityIDs.isEmpty {
            let batch = db.activities.filter { pendingActivityIDs.contains($0.id) }
            if !batch.isEmpty {
                try await postActivityMutations(upserts: batch, deletes: [])
                pendingActivityIDs.subtract(batch.map(\.id))
                didPush = true
            } else {
                // IDs were queued then removed locally — drop stale upsert queue.
                pendingActivityIDs.removeAll()
            }
        }

        if !pendingCatalogIDs.isEmpty {
            let batch = pendingCatalogIDs.compactMap { db.catalog[$0] }
            if !batch.isEmpty {
                try await postUpserts(path: "api/playbill/catalog/", values: batch)
                pendingCatalogIDs.subtract(batch.map(\.id))
                didPush = true
            }
        }

        if !pendingTrackedIDs.isEmpty {
            let batch = db.trackedShows.filter { pendingTrackedIDs.contains($0.targetID) }
            if !batch.isEmpty {
                try await postUpserts(path: "api/playbill/tracked/", values: batch)
                pendingTrackedIDs.subtract(batch.map(\.targetID))
                didPush = true
            }
        }

        // Resume deletes first so a finish can't race with a stale upsert.
        if !pendingResumeDeleteKeys.isEmpty {
            let deletes = Array(pendingResumeDeleteKeys)
            pendingResumeKeys.subtract(deletes)
            let body = try JSONSerialization.data(withJSONObject: ["deletes": deletes])
            _ = try await BacklotHTTPClient.postJSON(path: "api/playbill/resume/", body: body)
            pendingResumeDeleteKeys.subtract(deletes)
            persistPendingResumeDeletes()
            didPush = true
        }

        if !pendingResumeKeys.isEmpty {
            let keys = Array(pendingResumeKeys)
            let payload: [[String: Any]] = keys.compactMap { key in
                guard let progress = db.playbackProgress[key] else { return nil }
                return [
                    "stableKey": key,
                    "targetID": key,
                    "position": progress.position,
                    "duration": progress.duration,
                    "updatedAt": ISO8601DateFormatter().string(from: progress.updatedAt),
                ]
            }
            let upsertedKeys = Set(payload.compactMap { $0["stableKey"] as? String })
            let missing = Set(keys).subtracting(upsertedKeys)
            if !payload.isEmpty {
                let body = try JSONSerialization.data(withJSONObject: ["upserts": payload])
                _ = try await BacklotHTTPClient.postJSON(path: "api/playbill/resume/", body: body)
                pendingResumeKeys.subtract(upsertedKeys)
                didPush = true
            }
            // Queued keys with no local progress → treat as deletes.
            if !missing.isEmpty {
                pendingResumeKeys.subtract(missing)
                let body = try JSONSerialization.data(withJSONObject: ["deletes": Array(missing)])
                _ = try await BacklotHTTPClient.postJSON(path: "api/playbill/resume/", body: body)
                didPush = true
            }
        }

        if didPush {
            EventBus.shared.emit(.playbillSynced)
        }
        return didPush
    }

    private static func postActivityMutations(upserts: [WatchActivity], deletes: [UUID]) async throws {
        let encoder = PlaybillJSON.makeEncoder()
        var bodyObject: [String: Any] = [:]
        if !upserts.isEmpty {
            let encoded = try encoder.encode(upserts)
            bodyObject["upserts"] = try JSONSerialization.jsonObject(with: encoded)
        }
        if !deletes.isEmpty {
            bodyObject["deletes"] = deletes.map(\.uuidString)
        }
        let body = try JSONSerialization.data(withJSONObject: bodyObject)
        let json = try await BacklotHTTPClient.postJSON(path: "api/playbill/activities/", body: body)
        if let rev = json["serverRevision"] as? Int {
            lastServerRevision = rev
        }
    }

    private static func loadPersistedDeletes() {
        let raw = UserDefaults.standard.stringArray(forKey: pendingDeletesKey) ?? []
        for value in raw {
            if let id = UUID(uuidString: value) {
                pendingDeletedActivityIDs.insert(id)
            }
        }
    }

    private static func persistPendingDeletes() {
        UserDefaults.standard.set(
            pendingDeletedActivityIDs.map(\.uuidString).sorted(),
            forKey: pendingDeletesKey
        )
    }

    private static func loadPersistedResumeDeletes() {
        let raw = UserDefaults.standard.stringArray(forKey: pendingResumeDeletesKey) ?? []
        pendingResumeDeleteKeys.formUnion(raw)
    }

    private static func persistPendingResumeDeletes() {
        UserDefaults.standard.set(
            Array(pendingResumeDeleteKeys).sorted(),
            forKey: pendingResumeDeletesKey
        )
    }

    private static func postUpserts<T: Encodable>(path: String, values: [T]) async throws {
        let encoder = PlaybillJSON.makeEncoder()
        let encoded = try encoder.encode(values)
        let array = try JSONSerialization.jsonObject(with: encoded)
        let body = try JSONSerialization.data(withJSONObject: ["upserts": array])
        let json = try await BacklotHTTPClient.postJSON(path: path, body: body)
        if let rev = json["serverRevision"] as? Int {
            lastServerRevision = rev
        }
    }

    private static func fetchStatus() async throws -> Status {
        let json = try await BacklotHTTPClient.getJSON(path: "api/playbill/status/")
        if let rev = json["serverRevision"] as? Int {
            lastServerRevision = rev
        }
        let counts = json["counts"] as? [String: Any] ?? [:]
        return Status(activityCount: (counts["activities"] as? Int) ?? 0)
    }

    public struct SyncResult: Sendable {
        public var pulledActivities: Int
        public var serverRevision: Int
        public var pushed: Bool
    }

    private struct Status {
        var activityCount: Int
    }
}
