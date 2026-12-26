import Foundation
import KinemaCore

/// Production sync: paginated resource pulls, small batch upserts, and tombstones.
/// Local `playbill.json` is a cache. No full-diary snapshot download/upload.
@MainActor
public enum KinemaPlaybillSync {
    // Keys are scoped to the signed-in account
    // (`kinema.playbill.<accountHash>.<name>`, or `.local.`) so pending
    // queues, cursors, and sync state never cross accounts. Pre-scoping
    // unscoped keys are migrated once on first load after upgrade.
    private static func scopedKey(_ name: String) -> String {
        "kinema.playbill.\(KinemaAuthStore.accountStorageKey).\(name)"
    }

    private static func unscopedKey(_ name: String) -> String {
        "kinema.playbill.\(name)"
    }

    private static var sinceKey: String { scopedKey("since") }
    private static var revisionKey: String { scopedKey("lastServerRevision") }
    private static var lastSyncedAtKey: String { scopedKey("lastSyncedAt") }

    private static var activityUpsertsKey: String { scopedKey("pendingActivities") }
    private static var activityDeletesKey: String { scopedKey("pendingActivityDeletes") }
    private static var catalogUpsertsKey: String { scopedKey("pendingCatalog") }
    private static var catalogDeletesKey: String { scopedKey("pendingCatalogDeletes") }
    private static var trackedUpsertsKey: String { scopedKey("pendingTracked") }
    private static var trackedDeletesKey: String { scopedKey("pendingTrackedDeletes") }
    private static var resumeUpsertsKey: String { scopedKey("pendingResumeUpserts") }
    private static var resumeDeletesKey: String { scopedKey("pendingResumeDeletes") }
    private static var listsUpsertsKey: String { scopedKey("pendingLists") }
    private static var listsDeletesKey: String { scopedKey("pendingListsDeletes") }
    private static var listItemsUpsertsKey: String { scopedKey("pendingListItems") }
    private static var listItemsDeletesKey: String { scopedKey("pendingListItemsDeletes") }
    private static var memoriesUpsertsKey: String { scopedKey("pendingMemories") }
    private static var memoriesDeletesKey: String { scopedKey("pendingMemoriesDeletes") }
    private static var snapshotsUpsertsKey: String { scopedKey("pendingSnapshots") }
    private static var snapshotsDeletesKey: String { scopedKey("pendingSnapshotsDeletes") }
    private static var mediaLinksUpsertsKey: String { scopedKey("pendingMediaLinks") }
    private static var mediaLinksDeletesKey: String { scopedKey("pendingMediaLinksDeletes") }
    private static var pendingUpsertsKey: String { scopedKey("pendingResolutions") }
    private static var pendingDeletesKey: String { scopedKey("pendingResolutionsDeletes") }

    private static let queueNames = [
        "pendingActivities", "pendingActivityDeletes",
        "pendingCatalog", "pendingCatalogDeletes",
        "pendingTracked", "pendingTrackedDeletes",
        "pendingResumeUpserts", "pendingResumeDeletes",
        "pendingLists", "pendingListsDeletes",
        "pendingListItems", "pendingListItemsDeletes",
        "pendingMemories", "pendingMemoriesDeletes",
        "pendingSnapshots", "pendingSnapshotsDeletes",
        "pendingMediaLinks", "pendingMediaLinksDeletes",
        "pendingResolutions", "pendingResolutionsDeletes",
    ]

    private static var pushTask: Task<Void, Never>?
    private static var backgroundSyncTask: Task<Void, Never>?
    private static var isSyncing = false
    private static var didLoadQueues = false
    private static var accountEpoch = 0

    private static var pendingActivityIDs: Set<String> = []
    private static var pendingDeletedActivityIDs: Set<String> = []
    private static var pendingCatalogIDs: Set<String> = []
    private static var pendingDeletedCatalogIDs: Set<String> = []
    private static var pendingTrackedIDs: Set<String> = []
    private static var pendingDeletedTrackedIDs: Set<String> = []
    private static var pendingResumeKeys: Set<String> = []
    private static var pendingResumeDeleteKeys: Set<String> = []
    private static var pendingListIDs: Set<String> = []
    private static var pendingDeletedListIDs: Set<String> = []
    private static var pendingListItemIDs: Set<String> = []
    private static var pendingDeletedListItemIDs: Set<String> = []
    private static var pendingMemoryKeys: Set<String> = []
    private static var pendingDeletedMemoryKeys: Set<String> = []
    private static var pendingSnapshotKeys: Set<String> = []
    private static var pendingDeletedSnapshotKeys: Set<String> = []
    private static var pendingMediaLinkIDs: Set<String> = []
    private static var pendingDeletedMediaLinkIDs: Set<String> = []
    private static var pendingResolutionIDs: Set<String> = []
    private static var pendingDeletedResolutionIDs: Set<String> = []

    public private(set) static var lastError: String?
    public static var isSyncInProgress: Bool { isSyncing }

    /// When this account last finished a successful sync on this device.
    private static var storedLastSyncedAt: Date?
    private static var lastSyncedScope: String?
    public static var lastSyncedAt: Date? {
        let scope = KinemaAuthStore.accountStorageKey
        if lastSyncedScope != scope {
            lastSyncedScope = scope
            reloadLastSyncedAt()
        }
        return storedLastSyncedAt
    }

    /// Local changes still waiting to push for the current account (all queues).
    public static var pendingChangeCount: Int {
        loadPersistedQueues()
        return pendingActivityIDs.count + pendingDeletedActivityIDs.count
            + pendingCatalogIDs.count + pendingDeletedCatalogIDs.count
            + pendingTrackedIDs.count + pendingDeletedTrackedIDs.count
            + pendingResumeKeys.count + pendingResumeDeleteKeys.count
            + pendingListIDs.count + pendingDeletedListIDs.count
            + pendingListItemIDs.count + pendingDeletedListItemIDs.count
            + pendingMemoryKeys.count + pendingDeletedMemoryKeys.count
            + pendingSnapshotKeys.count + pendingDeletedSnapshotKeys.count
            + pendingMediaLinkIDs.count + pendingDeletedMediaLinkIDs.count
            + pendingResolutionIDs.count + pendingDeletedResolutionIDs.count
    }

    /// User-meaningful edits still waiting to push. Internal metadata caches,
    /// snapshots, memories, and periodic resume progress sync silently and must
    /// not surface as "changes waiting to sync".
    public static var pendingVisibleChangeCount: Int {
        loadPersistedQueues()
        return pendingActivityIDs.count + pendingDeletedActivityIDs.count
            + pendingTrackedIDs.count + pendingDeletedTrackedIDs.count
            + pendingListIDs.count + pendingDeletedListIDs.count
            + pendingListItemIDs.count + pendingDeletedListItemIDs.count
            + pendingMediaLinkIDs.count + pendingDeletedMediaLinkIDs.count
            + pendingResolutionIDs.count + pendingDeletedResolutionIDs.count
    }

    private static func recordSuccessfulSync() {
        let now = Date()
        storedLastSyncedAt = now
        lastSyncedScope = KinemaAuthStore.accountStorageKey
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastSyncedAtKey)
        EventBus.shared.emit(.playbillSynced)
        EventBus.shared.emit(.playbillUpdated)
    }

    private static func reloadLastSyncedAt() {
        let interval = UserDefaults.standard.double(forKey: lastSyncedAtKey)
        storedLastSyncedAt = interval > 0 ? Date(timeIntervalSince1970: interval) : nil
        lastSyncedScope = KinemaAuthStore.accountStorageKey
    }

    /// Match server MAX_LIMIT — fewer round-trips on first sync.
    private static let pageLimit = 500

    private static func backlotKey(forName name: String) -> String {
        "backlot.playbill.\(name)"
    }

    /// True when pre-account-scoping sync cursors exist — i.e. this install
    /// previously synced under some account. Used to tell a never-signed-in
    /// local diary (adoptable on first sign-in) from a previous account's
    /// leftover cache (must never be adopted into another account).
    public static var hasPriorSyncState: Bool {
        for key in [
            unscopedKey("since"), unscopedKey("lastServerRevision"),
            backlotKey(forName: "since"), backlotKey(forName: "lastServerRevision"),
        ] where UserDefaults.standard.object(forKey: key) != nil {
            return true
        }
        return false
    }

    /// Scoped key first, then one-time migration from the pre-scoping
    /// unscoped key, then the even older `backlot.*` key.
    private static func stringValue(forName name: String) -> String? {
        let scoped = scopedKey(name)
        if let value = UserDefaults.standard.string(forKey: scoped) {
            return value
        }
        for fallback in [unscopedKey(name), backlotKey(forName: name)] {
            if let value = UserDefaults.standard.string(forKey: fallback) {
                UserDefaults.standard.set(value, forKey: scoped)
                UserDefaults.standard.removeObject(forKey: fallback)
                return value
            }
        }
        return nil
    }

    public static var lastSince: String? {
        get { stringValue(forName: "since") }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: sinceKey)
            } else {
                UserDefaults.standard.removeObject(forKey: sinceKey)
            }
        }
    }

    public static var lastServerRevision: Int {
        get {
            let scoped = revisionKey
            if UserDefaults.standard.object(forKey: scoped) != nil {
                return UserDefaults.standard.integer(forKey: scoped)
            }
            for fallback in [unscopedKey("lastServerRevision"), backlotKey(forName: "lastServerRevision")] {
                if UserDefaults.standard.object(forKey: fallback) != nil {
                    let value = UserDefaults.standard.integer(forKey: fallback)
                    UserDefaults.standard.set(value, forKey: scoped)
                    UserDefaults.standard.removeObject(forKey: fallback)
                    return value
                }
            }
            return 0
        }
        set { UserDefaults.standard.set(newValue, forKey: revisionKey) }
    }

    /// Switch to the (new) signed-in account's bucket. Other accounts'
    /// queues, cursors, and cache stay on disk untouched — signing back
    /// in resumes them; nothing is pushed to the wrong account.
    public static func resetForAccountChange() {
        accountEpoch += 1
        pushTask?.cancel()
        pushTask = nil
        backgroundSyncTask?.cancel()
        backgroundSyncTask = nil
        isSyncing = false
        lastError = nil
        pendingActivityIDs.removeAll()
        pendingDeletedActivityIDs.removeAll()
        pendingCatalogIDs.removeAll()
        pendingDeletedCatalogIDs.removeAll()
        pendingTrackedIDs.removeAll()
        pendingDeletedTrackedIDs.removeAll()
        pendingResumeKeys.removeAll()
        pendingResumeDeleteKeys.removeAll()
        pendingListIDs.removeAll()
        pendingDeletedListIDs.removeAll()
        pendingListItemIDs.removeAll()
        pendingDeletedListItemIDs.removeAll()
        pendingMemoryKeys.removeAll()
        pendingDeletedMemoryKeys.removeAll()
        pendingSnapshotKeys.removeAll()
        pendingDeletedSnapshotKeys.removeAll()
        pendingMediaLinkIDs.removeAll()
        pendingDeletedMediaLinkIDs.removeAll()
        pendingResolutionIDs.removeAll()
        pendingDeletedResolutionIDs.removeAll()
        didLoadQueues = false
        reloadLastSyncedAt()
        loadPersistedQueues()
        // The just-loaded account consumed any pre-scoping unscoped keys
        // it needed; retire remnants so they can't be adopted twice.
        // (Signed-out resets leave them for the next signed-in account,
        // matching the one-time cache-file migration in PlaybillStore.)
        if KinemaAuthStore.isSignedIn {
            for name in queueNames + ["since", "lastServerRevision"] {
                UserDefaults.standard.removeObject(forKey: unscopedKey(name))
            }
        }
        PlaybillStore.resetForAccountChange()
        EventBus.shared.emit(.playbillUpdated)
    }

    /// Fire-and-forget sync for sign-in / app launch — never block the UI.
    public static func syncInBackground() {
        guard KinemaAuthStore.isSignedIn else { return }
        backgroundSyncTask?.cancel()
        backgroundSyncTask = Task { @MainActor in
            do {
                _ = try await syncNow()
            } catch is CancellationError {
                // superseded
            } catch {
                lastError = error.localizedDescription
                EventBus.shared.emit(.playbillUpdated)
            }
        }
    }

    /// Manual "Refresh Playbill": flush pending changes, then re-pull
    /// everything (ignoring the revision short-circuit) and push any
    /// local-only recent activity the pull didn't know about.
    @discardableResult
    public static func refreshPlaybill() async throws -> SyncResult {
        try await syncNow(forceFullPull: true)
    }

    /// Retry pushing pending changes, then pull if the server moved.
    @discardableResult
    public static func retrySync() async throws -> SyncResult {
        try await syncNow()
    }

    /// Push local mutations, then pull changed pages unless the server is unchanged.
    /// `forceFullPull` re-pulls from scratch (manual refresh).
    @discardableResult
    public static func syncNow(forceFullPull: Bool = false) async throws -> SyncResult {
        guard KinemaAuthStore.isSignedIn else { throw KinemaClientError.notSignedIn }
        guard !isSyncing else {
            return SyncResult(pulledActivities: 0, serverRevision: lastServerRevision, pushed: false)
        }
        isSyncing = true
        defer {
            isSyncing = false
            EventBus.shared.emit(.playbillUpdated)
        }
        lastError = nil
        EventBus.shared.emit(.playbillUpdated)
        pushTask?.cancel()
        pushTask = nil
        let epoch = accountEpoch
        loadPersistedQueues()
        // Clear local finish-time ghosts before pull can rehydrate Continue.
        _ = PlaybillStore.scrubSupersededPlaybackProgress()

        do {
            let sinceBeforePull = lastSince
            let isFirstSync = sinceBeforePull == nil
            let persistedRevision = lastServerRevision
            let status = try await fetchStatus(includeCounts: isFirstSync || forceFullPull)
            guard epoch == accountEpoch else {
                return SyncResult(pulledActivities: 0, serverRevision: lastServerRevision, pushed: false)
            }

            if isFirstSync || forceFullPull {
                if forceFullPull && !isFirstSync {
                    // Push first so the full re-pull can't clobber local edits.
                    _ = try await flushPendingUpserts()
                    guard epoch == accountEpoch else {
                        return SyncResult(pulledActivities: 0, serverRevision: lastServerRevision, pushed: false)
                    }
                }
                // First sync: merge cloud data first so local stale rows cannot
                // overwrite the server; then push local-only/queued changes.
                let pull = try await pullPriorityThenRest(since: nil)
                guard epoch == accountEpoch else {
                    return SyncResult(pulledActivities: 0, serverRevision: lastServerRevision, pushed: false)
                }
                applyPullWatermark(pull)
                if let activityCount = status.activityCount, activityCount > 0 {
                    let localCount = PlaybillStore.rawDatabase().activities.count
                    if localCount == 0 {
                        throw KinemaClientError.serverMessage(
                            "Cloud Playbill is available but did not load into this device."
                        )
                    }
                }
                enqueueRecentLocalActivitiesForPush()
                let pushed = try await flushPendingUpserts()
                guard epoch == accountEpoch else {
                    return SyncResult(pulledActivities: 0, serverRevision: lastServerRevision, pushed: pushed)
                }
                recordSuccessfulSync()
                return SyncResult(
                    pulledActivities: pull.pulled,
                    serverRevision: lastServerRevision,
                    pushed: pushed
                )
            }

            // Subsequent syncs: flush local edits first so a pull can't overwrite
            // them with the server's previous version.
            let hadPending = hasPendingQueues()
            let pushed = hadPending ? try await flushPendingUpserts() : false
            guard epoch == accountEpoch else {
                return SyncResult(pulledActivities: 0, serverRevision: lastServerRevision, pushed: pushed)
            }
            let serverChanged = status.serverRevision != persistedRevision
            var pulled = 0
            if serverChanged || pushed {
                let pull = try await pullPriorityThenRest(since: sinceBeforePull)
                guard epoch == accountEpoch else {
                    return SyncResult(pulledActivities: 0, serverRevision: lastServerRevision, pushed: pushed)
                }
                applyPullWatermark(pull)
                pulled = pull.pulled
            }
            if epoch == accountEpoch {
                recordSuccessfulSync()
            }
            return SyncResult(
                pulledActivities: pulled,
                serverRevision: lastServerRevision,
                pushed: pushed
            )
        } catch {
            if epoch == accountEpoch {
                lastError = error.localizedDescription
                EventBus.shared.emit(.playbillUpdated)
            }
            throw error
        }
    }

    // MARK: - Mutation hooks (write-through queues)

    private static func loadPersistedQueues() {
        guard !didLoadQueues else { return }
        didLoadQueues = true
        pendingActivityIDs.formUnion(loadStrings(activityUpsertsKey))
        pendingDeletedActivityIDs.formUnion(loadStrings(activityDeletesKey))
        pendingCatalogIDs.formUnion(loadStrings(catalogUpsertsKey))
        pendingDeletedCatalogIDs.formUnion(loadStrings(catalogDeletesKey))
        pendingTrackedIDs.formUnion(loadStrings(trackedUpsertsKey))
        pendingDeletedTrackedIDs.formUnion(loadStrings(trackedDeletesKey))
        pendingResumeKeys.formUnion(loadStrings(resumeUpsertsKey))
        pendingResumeDeleteKeys.formUnion(loadStrings(resumeDeletesKey))
        pendingListIDs.formUnion(loadStrings(listsUpsertsKey))
        pendingDeletedListIDs.formUnion(loadStrings(listsDeletesKey))
        pendingListItemIDs.formUnion(loadStrings(listItemsUpsertsKey))
        pendingDeletedListItemIDs.formUnion(loadStrings(listItemsDeletesKey))
        pendingMemoryKeys.formUnion(loadStrings(memoriesUpsertsKey))
        pendingDeletedMemoryKeys.formUnion(loadStrings(memoriesDeletesKey))
        pendingSnapshotKeys.formUnion(loadStrings(snapshotsUpsertsKey))
        pendingDeletedSnapshotKeys.formUnion(loadStrings(snapshotsDeletesKey))
        pendingMediaLinkIDs.formUnion(loadStrings(mediaLinksUpsertsKey))
        pendingDeletedMediaLinkIDs.formUnion(loadStrings(mediaLinksDeletesKey))
        pendingResolutionIDs.formUnion(loadStrings(pendingUpsertsKey))
        pendingDeletedResolutionIDs.formUnion(loadStrings(pendingDeletesKey))
    }

    private static func loadStrings(_ key: String) -> Set<String> {
        var result = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        // One-time migration: pre-scoping unscoped key, then `backlot.*`.
        // Union (not replace) so a bucket that already has entries keeps them.
        guard let name = key.split(separator: ".").last.map(String.init) else {
            return result
        }
        for fallback in [unscopedKey(name), backlotKey(forName: name)] {
            if let values = UserDefaults.standard.stringArray(forKey: fallback) {
                result.formUnion(values)
                UserDefaults.standard.removeObject(forKey: fallback)
            }
        }
        if result != Set(UserDefaults.standard.stringArray(forKey: key) ?? []) {
            persistStrings(result, key: key)
        }
        return result
    }

    private static func persistStrings(_ values: Set<String>, key: String) {
        if values.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(values.sorted(), forKey: key)
        }
    }

    private static func persistAllQueues() {
        persistStrings(pendingActivityIDs, key: activityUpsertsKey)
        persistStrings(pendingDeletedActivityIDs, key: activityDeletesKey)
        persistStrings(pendingCatalogIDs, key: catalogUpsertsKey)
        persistStrings(pendingDeletedCatalogIDs, key: catalogDeletesKey)
        persistStrings(pendingTrackedIDs, key: trackedUpsertsKey)
        persistStrings(pendingDeletedTrackedIDs, key: trackedDeletesKey)
        persistStrings(pendingResumeKeys, key: resumeUpsertsKey)
        persistStrings(pendingResumeDeleteKeys, key: resumeDeletesKey)
        persistStrings(pendingListIDs, key: listsUpsertsKey)
        persistStrings(pendingDeletedListIDs, key: listsDeletesKey)
        persistStrings(pendingListItemIDs, key: listItemsUpsertsKey)
        persistStrings(pendingDeletedListItemIDs, key: listItemsDeletesKey)
        persistStrings(pendingMemoryKeys, key: memoriesUpsertsKey)
        persistStrings(pendingDeletedMemoryKeys, key: memoriesDeletesKey)
        persistStrings(pendingSnapshotKeys, key: snapshotsUpsertsKey)
        persistStrings(pendingDeletedSnapshotKeys, key: snapshotsDeletesKey)
        persistStrings(pendingMediaLinkIDs, key: mediaLinksUpsertsKey)
        persistStrings(pendingDeletedMediaLinkIDs, key: mediaLinksDeletesKey)
        persistStrings(pendingResolutionIDs, key: pendingUpsertsKey)
        persistStrings(pendingDeletedResolutionIDs, key: pendingDeletesKey)
    }

    private static func hasPendingQueues() -> Bool {
        !pendingActivityIDs.isEmpty || !pendingDeletedActivityIDs.isEmpty
            || !pendingCatalogIDs.isEmpty || !pendingDeletedCatalogIDs.isEmpty
            || !pendingTrackedIDs.isEmpty || !pendingDeletedTrackedIDs.isEmpty
            || !pendingResumeKeys.isEmpty || !pendingResumeDeleteKeys.isEmpty
            || !pendingListIDs.isEmpty || !pendingDeletedListIDs.isEmpty
            || !pendingListItemIDs.isEmpty || !pendingDeletedListItemIDs.isEmpty
            || !pendingMemoryKeys.isEmpty || !pendingDeletedMemoryKeys.isEmpty
            || !pendingSnapshotKeys.isEmpty || !pendingDeletedSnapshotKeys.isEmpty
            || !pendingMediaLinkIDs.isEmpty || !pendingDeletedMediaLinkIDs.isEmpty
            || !pendingResolutionIDs.isEmpty || !pendingDeletedResolutionIDs.isEmpty
    }

    private enum QueueResource {
        case activity
        case catalog
        case tracked
        case resume
        case lists
        case listItems
        case memories
        case snapshots
        case mediaLinks
        case pendingResolution
    }

    private static func markChanged(_ id: String, resource: QueueResource) {
        guard KinemaAuthStore.isSignedIn else { return }
        loadPersistedQueues()
        switch resource {
        case .activity:
            pendingDeletedActivityIDs.remove(id)
            persistStrings(pendingDeletedActivityIDs, key: activityDeletesKey)
            pendingActivityIDs.insert(id)
            persistStrings(pendingActivityIDs, key: activityUpsertsKey)
        case .catalog:
            pendingDeletedCatalogIDs.remove(id)
            persistStrings(pendingDeletedCatalogIDs, key: catalogDeletesKey)
            pendingCatalogIDs.insert(id)
            persistStrings(pendingCatalogIDs, key: catalogUpsertsKey)
        case .tracked:
            pendingDeletedTrackedIDs.remove(id)
            persistStrings(pendingDeletedTrackedIDs, key: trackedDeletesKey)
            pendingTrackedIDs.insert(id)
            persistStrings(pendingTrackedIDs, key: trackedUpsertsKey)
        case .resume:
            pendingResumeDeleteKeys.remove(id)
            persistStrings(pendingResumeDeleteKeys, key: resumeDeletesKey)
            pendingResumeKeys.insert(id)
            persistStrings(pendingResumeKeys, key: resumeUpsertsKey)
        case .lists:
            pendingDeletedListIDs.remove(id)
            persistStrings(pendingDeletedListIDs, key: listsDeletesKey)
            pendingListIDs.insert(id)
            persistStrings(pendingListIDs, key: listsUpsertsKey)
        case .listItems:
            pendingDeletedListItemIDs.remove(id)
            persistStrings(pendingDeletedListItemIDs, key: listItemsDeletesKey)
            pendingListItemIDs.insert(id)
            persistStrings(pendingListItemIDs, key: listItemsUpsertsKey)
        case .memories:
            pendingDeletedMemoryKeys.remove(id)
            persistStrings(pendingDeletedMemoryKeys, key: memoriesDeletesKey)
            pendingMemoryKeys.insert(id)
            persistStrings(pendingMemoryKeys, key: memoriesUpsertsKey)
        case .snapshots:
            pendingDeletedSnapshotKeys.remove(id)
            persistStrings(pendingDeletedSnapshotKeys, key: snapshotsDeletesKey)
            pendingSnapshotKeys.insert(id)
            persistStrings(pendingSnapshotKeys, key: snapshotsUpsertsKey)
        case .mediaLinks:
            pendingDeletedMediaLinkIDs.remove(id)
            persistStrings(pendingDeletedMediaLinkIDs, key: mediaLinksDeletesKey)
            pendingMediaLinkIDs.insert(id)
            persistStrings(pendingMediaLinkIDs, key: mediaLinksUpsertsKey)
        case .pendingResolution:
            pendingDeletedResolutionIDs.remove(id)
            persistStrings(pendingDeletedResolutionIDs, key: pendingDeletesKey)
            pendingResolutionIDs.insert(id)
            persistStrings(pendingResolutionIDs, key: pendingUpsertsKey)
        }
        if shouldNotifyUI(resource) {
            EventBus.shared.emit(.playbillUpdated)
        }
        scheduleFlush()
    }

    private static func shouldNotifyUI(_ resource: QueueResource) -> Bool {
        switch resource {
        case .catalog, .snapshots, .resume, .memories:
            return false
        case .activity, .tracked, .lists, .listItems, .mediaLinks, .pendingResolution:
            return true
        }
    }

    private static func markDeleted(_ id: String, resource: QueueResource) {
        guard KinemaAuthStore.isSignedIn else { return }
        loadPersistedQueues()
        switch resource {
        case .activity:
            pendingActivityIDs.remove(id)
            persistStrings(pendingActivityIDs, key: activityUpsertsKey)
            pendingDeletedActivityIDs.insert(id)
            persistStrings(pendingDeletedActivityIDs, key: activityDeletesKey)
        case .catalog:
            pendingCatalogIDs.remove(id)
            persistStrings(pendingCatalogIDs, key: catalogUpsertsKey)
            pendingDeletedCatalogIDs.insert(id)
            persistStrings(pendingDeletedCatalogIDs, key: catalogDeletesKey)
        case .tracked:
            pendingTrackedIDs.remove(id)
            persistStrings(pendingTrackedIDs, key: trackedUpsertsKey)
            pendingDeletedTrackedIDs.insert(id)
            persistStrings(pendingDeletedTrackedIDs, key: trackedDeletesKey)
        case .resume:
            pendingResumeKeys.remove(id)
            persistStrings(pendingResumeKeys, key: resumeUpsertsKey)
            pendingResumeDeleteKeys.insert(id)
            persistStrings(pendingResumeDeleteKeys, key: resumeDeletesKey)
        case .lists:
            pendingListIDs.remove(id)
            persistStrings(pendingListIDs, key: listsUpsertsKey)
            pendingDeletedListIDs.insert(id)
            persistStrings(pendingDeletedListIDs, key: listsDeletesKey)
        case .listItems:
            pendingListItemIDs.remove(id)
            persistStrings(pendingListItemIDs, key: listItemsUpsertsKey)
            pendingDeletedListItemIDs.insert(id)
            persistStrings(pendingDeletedListItemIDs, key: listItemsDeletesKey)
        case .memories:
            pendingMemoryKeys.remove(id)
            persistStrings(pendingMemoryKeys, key: memoriesUpsertsKey)
            pendingDeletedMemoryKeys.insert(id)
            persistStrings(pendingDeletedMemoryKeys, key: memoriesDeletesKey)
        case .snapshots:
            pendingSnapshotKeys.remove(id)
            persistStrings(pendingSnapshotKeys, key: snapshotsUpsertsKey)
            pendingDeletedSnapshotKeys.insert(id)
            persistStrings(pendingDeletedSnapshotKeys, key: snapshotsDeletesKey)
        case .mediaLinks:
            pendingMediaLinkIDs.remove(id)
            persistStrings(pendingMediaLinkIDs, key: mediaLinksUpsertsKey)
            pendingDeletedMediaLinkIDs.insert(id)
            persistStrings(pendingDeletedMediaLinkIDs, key: mediaLinksDeletesKey)
        case .pendingResolution:
            pendingResolutionIDs.remove(id)
            persistStrings(pendingResolutionIDs, key: pendingUpsertsKey)
            pendingDeletedResolutionIDs.insert(id)
            persistStrings(pendingDeletedResolutionIDs, key: pendingDeletesKey)
        }
        if shouldNotifyUI(resource) {
            EventBus.shared.emit(.playbillUpdated)
        }
        scheduleFlush()
    }

    public static func noteActivityChanged(_ id: UUID) {
        markChanged(id.uuidString, resource: .activity)
    }

    public static func noteActivityRemoved(_ id: UUID) {
        markDeleted(id.uuidString, resource: .activity)
    }

    public static func noteCatalogChanged(_ targetID: String) {
        markChanged(targetID, resource: .catalog)
    }

    public static func noteCatalogRemoved(_ targetID: String) {
        markDeleted(targetID, resource: .catalog)
    }

    public static func noteTrackedChanged(_ targetID: String) {
        markChanged(targetID, resource: .tracked)
    }

    public static func noteTrackedRemoved(_ targetID: String) {
        markDeleted(targetID, resource: .tracked)
    }

    public static func noteResumeChanged(_ key: String) {
        markChanged(key, resource: .resume)
    }

    public static func noteResumeRemoved(_ key: String) {
        markDeleted(key, resource: .resume)
    }

    public static func noteListChanged(_ id: UUID) {
        markChanged(id.uuidString, resource: .lists)
    }

    public static func noteListRemoved(_ id: UUID) {
        markDeleted(id.uuidString, resource: .lists)
    }

    public static func noteListItemChanged(_ id: UUID) {
        markChanged(id.uuidString, resource: .listItems)
    }

    public static func noteListItemRemoved(_ id: UUID) {
        markDeleted(id.uuidString, resource: .listItems)
    }

    public static func noteMemoryChanged(_ showKey: String) {
        markChanged(showKey, resource: .memories)
    }

    public static func noteSnapshotChanged(_ showTargetID: String) {
        markChanged(showTargetID, resource: .snapshots)
    }

    public static func noteSnapshotRemoved(_ showTargetID: String) {
        markDeleted(showTargetID, resource: .snapshots)
    }

    public static func noteMediaLinkChanged(_ id: UUID) {
        markChanged(id.uuidString, resource: .mediaLinks)
    }

    public static func noteMediaLinkRemoved(_ id: UUID) {
        markDeleted(id.uuidString, resource: .mediaLinks)
    }

    public static func notePendingResolutionChanged(_ id: UUID) {
        markChanged(id.uuidString, resource: .pendingResolution)
    }

    public static func notePendingResolutionRemoved(_ id: UUID) {
        markDeleted(id.uuidString, resource: .pendingResolution)
    }

    public static func schedulePushAfterLocalSave() {
        // Kept for call sites; full-document push is gone.
        scheduleFlush()
    }

    // MARK: - Pull (paginated)

    private struct PullResult {
        var pulled: Int
        var serverTime: String?
        var serverRevision: Int?
    }

    @discardableResult
    private static func pullPriorityThenRest(since: String?) async throws -> PullResult {
        var latestServerTime = since
        var latestRevision: Int?
        var activityAdds = 0

        func pull(
            path: String,
            extraQueryItems: [URLQueryItem] = [],
            apply: ([Any]) throws -> Int
        ) async throws {
            try await pullResource(
                path: path,
                extraQueryItems: extraQueryItems,
                since: since,
                serverTime: &latestServerTime,
                serverRevision: &latestRevision,
                apply: apply
            )
        }

        // Priority: diary + continue-watching so Playbill isn't empty during catalog hydrate.
        activityAdds += try await pullResource(
            path: "api/playbill/activities/",
            since: since,
            serverTime: &latestServerTime,
            serverRevision: &latestRevision
        ) { results in
            try PlaybillStore.applyRemoteActivities(results)
        }

        try await pull(path: "api/playbill/tracked/") {
            try PlaybillStore.applyRemoteTracked($0)
        }
        try await pull(path: "api/playbill/resume/") {
            try PlaybillStore.applyRemoteResume($0)
        }
        try await pull(path: "api/playbill/lists/") {
            try PlaybillStore.applyRemoteLists($0)
        }
        try await pull(path: "api/playbill/list-items/") {
            try PlaybillStore.applyRemoteListItems($0)
        }
        try await pull(path: "api/playbill/catalog/") {
            try PlaybillStore.applyRemoteCatalog($0)
        }
        try await pull(path: "api/playbill/memories/") {
            try PlaybillStore.applyRemoteMemories($0)
        }
        try await pull(path: "api/playbill/snapshots/") {
            try PlaybillStore.applyRemoteSnapshots($0)
        }
        try await pull(path: "api/playbill/media-links/") {
            try PlaybillStore.applyRemoteMediaLinks($0)
        }
        try await pull(
            path: "api/playbill/pending/",
            extraQueryItems: [URLQueryItem(name: "deviceKey", value: KinemaAuthStore.deviceID)]
        ) {
            try PlaybillStore.applyRemotePending($0)
        }

        return PullResult(
            pulled: activityAdds,
            serverTime: latestServerTime,
            serverRevision: latestRevision
        )
    }

    private static func applyPullWatermark(_ pull: PullResult) {
        if let serverTime = pull.serverTime {
            lastSince = serverTime
        }
        if let serverRevision = pull.serverRevision {
            lastServerRevision = serverRevision
        }
    }

    @discardableResult
    private static func pullResource(
        path: String,
        extraQueryItems: [URLQueryItem] = [],
        since: String?,
        serverTime: inout String?,
        serverRevision: inout Int?,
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
            items.append(contentsOf: extraQueryItems)
            let json = try await KinemaHTTPClient.getJSON(path: path, queryItems: items)
            if let t = json["serverTime"] as? String {
                serverTime = t
            }
            if let rev = json["serverRevision"] as? Int {
                serverRevision = max(serverRevision ?? rev, rev)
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
        guard KinemaAuthStore.isSignedIn else { return }
        loadPersistedQueues()
        guard hasPendingQueues() else { return }
        pushTask?.cancel()
        pushTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            do {
                _ = try await flushPendingUpserts()
            } catch {
                lastError = error.localizedDescription
                EventBus.shared.emit(.playbillUpdated)
            }
        }
    }

    private static func enqueueRecentLocalActivitiesForPush() {
        guard KinemaAuthStore.isSignedIn else { return }
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        let recent = PlaybillStore.rawDatabase().activities.filter { $0.watchedAt >= weekAgo }
        guard !recent.isEmpty else { return }
        for activity in recent {
            let id = activity.id.uuidString
            pendingDeletedActivityIDs.remove(id)
            pendingActivityIDs.insert(id)
            pendingCatalogIDs.insert(activity.targetID)
        }
        persistStrings(pendingActivityIDs, key: activityUpsertsKey)
        persistStrings(pendingDeletedActivityIDs, key: activityDeletesKey)
        persistStrings(pendingCatalogIDs, key: catalogUpsertsKey)
    }

    private struct ResolvedBatch<T> {
        var values: [T]
        var sent: [String]
        var stale: [String]
    }

    private static func take<T>(
        _ ids: Set<String>,
        limit: Int,
        resolve: (String) -> T?
    ) -> ResolvedBatch<T> {
        var values: [T] = []
        var sent: [String] = []
        var stale: [String] = []
        for id in ids.sorted() {
            guard let value = resolve(id) else {
                stale.append(id)
                continue
            }
            guard values.count < limit else { continue }
            values.append(value)
            sent.append(id)
        }
        return ResolvedBatch(values: values, sent: sent, stale: stale)
    }

    private static func encodeArray<T: Encodable>(_ values: [T]) throws -> [Any] {
        let data = try PlaybillJSON.makeEncoder().encode(values)
        return (try JSONSerialization.jsonObject(with: data) as? [Any]) ?? []
    }

    private static func removeSent(
        resource: String,
        upsertIDs: [String],
        deleteIDs: [String]
    ) {
        switch resource {
        case "activities":
            pendingActivityIDs.subtract(upsertIDs)
            pendingDeletedActivityIDs.subtract(deleteIDs)
        case "catalog":
            pendingCatalogIDs.subtract(upsertIDs)
            pendingDeletedCatalogIDs.subtract(deleteIDs)
        case "tracked":
            pendingTrackedIDs.subtract(upsertIDs)
            pendingDeletedTrackedIDs.subtract(deleteIDs)
        case "resume":
            pendingResumeKeys.subtract(upsertIDs)
            pendingResumeDeleteKeys.subtract(deleteIDs)
        case "lists":
            pendingListIDs.subtract(upsertIDs)
            pendingDeletedListIDs.subtract(deleteIDs)
        case "listItems":
            pendingListItemIDs.subtract(upsertIDs)
            pendingDeletedListItemIDs.subtract(deleteIDs)
        case "memories":
            pendingMemoryKeys.subtract(upsertIDs)
            pendingDeletedMemoryKeys.subtract(deleteIDs)
        case "snapshots":
            pendingSnapshotKeys.subtract(upsertIDs)
            pendingDeletedSnapshotKeys.subtract(deleteIDs)
        case "mediaLinks":
            pendingMediaLinkIDs.subtract(upsertIDs)
            pendingDeletedMediaLinkIDs.subtract(deleteIDs)
        case "pending":
            pendingResolutionIDs.subtract(upsertIDs)
            pendingDeletedResolutionIDs.subtract(deleteIDs)
        default:
            break
        }
    }

    private static func removeStale(resource: String, ids: [String]) {
        guard !ids.isEmpty else { return }
        switch resource {
        case "activities":
            pendingActivityIDs.subtract(ids)
        case "catalog":
            pendingCatalogIDs.subtract(ids)
        case "tracked":
            pendingTrackedIDs.subtract(ids)
        case "resume":
            pendingResumeKeys.subtract(ids)
        case "lists":
            pendingListIDs.subtract(ids)
        case "listItems":
            pendingListItemIDs.subtract(ids)
        case "memories":
            pendingMemoryKeys.subtract(ids)
        case "snapshots":
            pendingSnapshotKeys.subtract(ids)
        case "mediaLinks":
            pendingMediaLinkIDs.subtract(ids)
        case "pending":
            pendingResolutionIDs.subtract(ids)
        default:
            break
        }
    }

    @discardableResult
    private static func flushPendingUpserts() async throws -> Bool {
        loadPersistedQueues()
        guard hasPendingQueues() else { return false }
        let epoch = accountEpoch
        var didPush = false

        while epoch == accountEpoch {
            let db = PlaybillStore.rawDatabase()
            var resources: [String: [String: Any]] = [:]
            var upsertSent: [String: [String]] = [:]
            var deleteSent: [String: [String]] = [:]

            func addEncodable<T: Encodable>(
                resource: String,
                changedIDs: Set<String>,
                deleteIDs: Set<String>,
                resolve: (String) -> T?
            ) throws {
                let batch = take(changedIDs, limit: pageLimit, resolve: resolve)
                removeStale(resource: resource, ids: batch.stale)
                let deletes = Array(deleteIDs.sorted().prefix(pageLimit))
                var payload: [String: Any] = [:]
                if !batch.values.isEmpty {
                    payload["upserts"] = try encodeArray(batch.values)
                    upsertSent[resource] = batch.sent
                }
                if !deletes.isEmpty {
                    payload["deletes"] = deletes
                    deleteSent[resource] = deletes
                }
                if !payload.isEmpty {
                    resources[resource] = payload
                }
            }

            try addEncodable(
                resource: "catalog",
                changedIDs: pendingCatalogIDs,
                deleteIDs: pendingDeletedCatalogIDs
            ) { (id: String) -> CatalogEntry? in db.catalog[id] }
            try addEncodable(
                resource: "activities",
                changedIDs: pendingActivityIDs,
                deleteIDs: pendingDeletedActivityIDs
            ) { (id: String) -> WatchActivity? in
                guard let uuid = UUID(uuidString: id) else { return nil }
                return db.activities.first { $0.id == uuid }
            }
            try addEncodable(
                resource: "tracked",
                changedIDs: pendingTrackedIDs,
                deleteIDs: pendingDeletedTrackedIDs
            ) { (id: String) -> TrackedShow? in
                db.trackedShows.first { $0.targetID == id }
            }
            try addEncodable(
                resource: "lists",
                changedIDs: pendingListIDs,
                deleteIDs: pendingDeletedListIDs
            ) { (id: String) -> PlaybillList? in
                guard let uuid = UUID(uuidString: id) else { return nil }
                return db.lists.first { $0.id == uuid }
            }
            try addEncodable(
                resource: "listItems",
                changedIDs: pendingListItemIDs,
                deleteIDs: pendingDeletedListItemIDs
            ) { (id: String) -> PlaybillListItem? in
                guard let uuid = UUID(uuidString: id) else { return nil }
                return db.listItems.first { $0.id == uuid }
            }
            try addEncodable(
                resource: "memories",
                changedIDs: pendingMemoryKeys,
                deleteIDs: pendingDeletedMemoryKeys
            ) { (id: String) -> ShowMatchMemory? in
                db.showMemories.first { $0.showKey == id }
            }
            let resumeBatch = take(pendingResumeKeys, limit: pageLimit) { key -> [String: Any]? in
                guard let progress = db.playbackProgress[key] else { return nil }
                return [
                    "stableKey": key,
                    "targetID": key,
                    "position": progress.position,
                    "duration": progress.duration,
                    "updatedAt": ISO8601DateFormatter().string(from: progress.updatedAt),
                ]
            }
            removeStale(resource: "resume", ids: resumeBatch.stale)
            let resumeDeletes = Array(pendingResumeDeleteKeys.sorted().prefix(pageLimit))
            var resumePayload: [String: Any] = [:]
            if !resumeBatch.values.isEmpty {
                resumePayload["upserts"] = resumeBatch.values
                upsertSent["resume"] = resumeBatch.sent
            }
            if !resumeDeletes.isEmpty {
                resumePayload["deletes"] = resumeDeletes
                deleteSent["resume"] = resumeDeletes
            }
            if !resumePayload.isEmpty {
                resources["resume"] = resumePayload
            }
            try addEncodable(
                resource: "snapshots",
                changedIDs: pendingSnapshotKeys,
                deleteIDs: pendingDeletedSnapshotKeys
            ) { (id: String) -> PlaybillShowMetadataSnapshot? in db.showMetadataSnapshots[id] }
            try addEncodable(
                resource: "mediaLinks",
                changedIDs: pendingMediaLinkIDs,
                deleteIDs: pendingDeletedMediaLinkIDs
            ) { (id: String) -> MediaLink? in
                guard let uuid = UUID(uuidString: id) else { return nil }
                return db.mediaLinks.first { $0.id == uuid }
            }
            try addEncodable(
                resource: "pending",
                changedIDs: pendingResolutionIDs,
                deleteIDs: pendingDeletedResolutionIDs
            ) { (id: String) -> PendingWatchResolution? in
                guard let uuid = UUID(uuidString: id) else { return nil }
                return db.pendingWatchResolutions.first { $0.id == uuid }
            }

            guard !resources.isEmpty else {
                persistAllQueues()
                break
            }
            let body = try JSONSerialization.data(withJSONObject: ["resources": resources])
            let json = try await KinemaHTTPClient.postJSON(
                path: "api/playbill/sync/push/",
                body: body
            )
            guard epoch == accountEpoch else { return didPush }
            if let rev = json["serverRevision"] as? Int {
                lastServerRevision = rev
            }
            for resource in resources.keys {
                removeSent(
                    resource: resource,
                    upsertIDs: upsertSent[resource] ?? [],
                    deleteIDs: deleteSent[resource] ?? []
                )
            }
            persistAllQueues()
            didPush = true
            if !hasPendingQueues() { break }
        }

        if didPush {
            EventBus.shared.emit(.playbillSynced)
        }
        return didPush
    }

    private static func fetchStatus(includeCounts: Bool) async throws -> Status {
        let path = includeCounts ? "api/playbill/status/" : "api/playbill/sync/"
        let json = try await KinemaHTTPClient.getJSON(path: path)
        let rev = json["serverRevision"] as? Int ?? 0
        var activityCount: Int?
        if let counts = json["counts"] as? [String: Any] {
            activityCount = counts["activities"] as? Int
        }
        return Status(serverRevision: rev, activityCount: activityCount)
    }

    public struct SyncResult: Sendable {
        public var pulledActivities: Int
        public var serverRevision: Int
        public var pushed: Bool
    }

    private struct Status {
        var serverRevision: Int
        var activityCount: Int?
    }
}
