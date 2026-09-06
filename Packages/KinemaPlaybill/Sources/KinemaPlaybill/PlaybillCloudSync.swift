import CloudKit
import CryptoKit
import Foundation
import KinemaCore

/// Local-first, record-level synchronization for the user-owned parts of Playbill.
/// Device paths, media bookmarks, artwork, and metadata snapshots intentionally stay local.
@MainActor
public final class PlaybillCloudSync {
    public static let shared = PlaybillCloudSync()

    private static let containerIdentifier = "iCloud.io.kinema.app"
    private static let zoneName = "KinemaPlaybill"
    private static let recordType = "PlaybillEntity"

    private let container: CKContainer
    private let database: CKDatabase
    private let zoneID: CKRecordZone.ID
    private var state: LocalState
    private var started = false
    private var isSynchronizing = false
    private var needsAnotherSync = false
    private var debounceTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?

    private init() {
        container = CKContainer(identifier: Self.containerIdentifier)
        database = container.privateCloudDatabase
        zoneID = CKRecordZone.ID(zoneName: Self.zoneName, ownerName: CKCurrentUserDefaultName)
        state = Self.loadState()
    }

    public func start() {
        guard !started else { return }
        started = true
        captureCurrentState(markAsChanged: state.hashes.isEmpty)
        syncNow()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                guard !Task.isCancelled else { return }
                self?.syncNow()
            }
        }
    }

    public func syncNow() {
        debounceTask?.cancel()
        debounceTask = nil
        guard !isSynchronizing else {
            needsAnotherSync = true
            return
        }
        isSynchronizing = true
        Task { [weak self] in
            await self?.synchronize()
        }
    }

    func noteLocalChange(from previous: PlaybillDatabase?, to database: PlaybillDatabase) {
        let before = previous.map(Self.entities(in:)) ?? [:]
        let after = Self.entities(in: database)
        noteChanges(before: before, after: after)
        scheduleDebouncedSync()
    }

    func noteTMDBCredentialChanged() {
        let key = EntityKey.credential
        let value = TMDBCredentialStore.value
        let now = Date()
        if value.isEmpty {
            state.hashes.removeValue(forKey: key)
            state.modifiedAt[key] = now
            state.pendingUploads.remove(key)
            state.pendingTombstones.insert(key)
        } else {
            let data = Data(value.utf8)
            state.hashes[key] = Self.digest(data)
            state.modifiedAt[key] = now
            state.pendingTombstones.remove(key)
            state.pendingUploads.insert(key)
        }
        persistState()
        scheduleDebouncedSync()
    }

    private func scheduleDebouncedSync() {
        guard started else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.syncNow()
        }
    }

    private func synchronize() async {
        defer {
            isSynchronizing = false
            if needsAnotherSync {
                needsAnotherSync = false
                syncNow()
            }
        }

        do {
            guard try await container.accountStatus() == .available else { return }
            let accountName = try await container.userRecordID().recordName
            handleAccount(accountName)
            _ = try await database.save(CKRecordZone(zoneID: zoneID))
            try await fetchRemoteChanges()
            try await uploadPendingChanges()
        } catch let error as CKError where error.code == .changeTokenExpired {
            state.changeTokenData = nil
            persistState()
            do {
                try await fetchRemoteChanges()
                try await uploadPendingChanges()
            } catch {
                // Cloud sync is best-effort; local Playbill remains authoritative offline.
            }
        } catch {
            // Expected while signed out, offline, restricted, or using an unprovisioned build.
        }
    }

    private func handleAccount(_ accountName: String) {
        guard let previous = state.accountRecordName else {
            state.accountRecordName = accountName
            persistState()
            return
        }
        guard previous != accountName else { return }

        // Never carry a credential into another Apple Account. Existing local history
        // stays usable but becomes a baseline, rather than being uploaded automatically.
        TMDBCredentialStore.set("", synchronize: false)
        state = LocalState(accountRecordName: accountName)
        captureCurrentState(markAsChanged: false)
        EventBus.shared.emit(.playbillUpdated)
    }

    private func captureCurrentState(markAsChanged: Bool) {
        var entities = Self.entities(in: PlaybillStore.rawDatabase())
        if !TMDBCredentialStore.value.isEmpty {
            entities[EntityKey.credential] = Entity(
                key: EntityKey.credential,
                kind: .credential,
                entityID: "tmdb",
                payload: Data(TMDBCredentialStore.value.utf8),
                naturalDate: Date()
            )
        }
        for (key, entity) in entities {
            state.hashes[key] = Self.digest(entity.payload)
            state.modifiedAt[key] = state.modifiedAt[key] ?? entity.naturalDate
            if markAsChanged { state.pendingUploads.insert(key) }
        }
        persistState()
    }

    private func noteChanges(before: [String: Entity], after: [String: Entity]) {
        let now = Date()
        for (key, entity) in after {
            let hash = Self.digest(entity.payload)
            if state.hashes[key] != hash {
                state.hashes[key] = hash
                state.modifiedAt[key] = now
                state.pendingTombstones.remove(key)
                state.pendingUploads.insert(key)
            }
        }

        for key in before.keys where after[key] == nil {
            state.hashes.removeValue(forKey: key)
            state.modifiedAt[key] = now
            state.pendingUploads.remove(key)
            state.pendingTombstones.insert(key)
        }
        persistState()
    }

    private func fetchRemoteChanges() async throws {
        var token = Self.decodeToken(state.changeTokenData)
        var moreComing = true
        var database = PlaybillStore.rawDatabase()
        var changedDatabase = false
        var changedCredential = false

        while moreComing {
            let result = try await self.database.recordZoneChanges(
                inZoneWith: zoneID,
                since: token,
                desiredKeys: ["entityKey", "kind", "modifiedAt", "deleted", "payload"]
            )
            token = result.changeToken
            moreComing = result.moreComing

            for recordResult in result.modificationResultsByID.values {
                guard case let .success(change) = recordResult,
                      let remote = Self.entityRecord(from: change.record) else { continue }
                let localDate = state.modifiedAt[remote.key] ?? .distantPast
                let hasPendingLocalChange = state.pendingUploads.contains(remote.key)
                    || state.pendingTombstones.contains(remote.key)
                guard !hasPendingLocalChange || remote.modifiedAt >= localDate else { continue }

                if remote.deleted {
                    if remote.kind == .credential {
                        TMDBCredentialStore.set("", synchronize: false)
                        changedCredential = true
                    } else {
                        Self.remove(remote, from: &database)
                        changedDatabase = true
                    }
                    state.hashes.removeValue(forKey: remote.key)
                } else if remote.kind == .credential {
                    if let value = String(data: remote.payload, encoding: .utf8) {
                        TMDBCredentialStore.set(value, synchronize: false)
                        state.hashes[remote.key] = Self.digest(remote.payload)
                        changedCredential = true
                    }
                } else if Self.apply(remote, to: &database) {
                    state.hashes[remote.key] = Self.digest(remote.payload)
                    changedDatabase = true
                }

                state.modifiedAt[remote.key] = remote.modifiedAt
                state.pendingUploads.remove(remote.key)
                state.pendingTombstones.remove(remote.key)
            }
            state.changeTokenData = Self.encodeToken(token)
            persistState()
        }

        if changedDatabase { PlaybillStore.applyCloudDatabase(database) }
        if changedCredential && !changedDatabase { EventBus.shared.emit(.playbillUpdated) }
    }

    private func uploadPendingChanges() async throws {
        let current = currentEntities()
        let keys = Array(state.pendingUploads.union(state.pendingTombstones))
        guard !keys.isEmpty else { return }

        for batchStart in stride(from: 0, to: keys.count, by: 150) {
            let batchKeys = Array(keys[batchStart..<min(batchStart + 150, keys.count)])
            let ids = batchKeys.map(recordID(for:))
            let fetched = try await database.records(for: ids)
            var records: [CKRecord] = []

            for (key, id) in zip(batchKeys, ids) {
                let record: CKRecord
                if case let .success(existing)? = fetched[id] {
                    let remoteDate = existing["modifiedAt"] as? Date ?? .distantPast
                    if remoteDate > (state.modifiedAt[key] ?? .distantPast),
                       let remote = Self.entityRecord(from: existing) {
                        applyNewerRemoteBeforeUpload(remote)
                        continue
                    }
                    record = existing
                } else {
                    record = CKRecord(recordType: Self.recordType, recordID: id)
                }

                let parts = Self.splitKey(key)
                record["entityKey"] = key as CKRecordValue
                record["kind"] = parts.kind.rawValue as CKRecordValue
                record["modifiedAt"] = (state.modifiedAt[key] ?? Date()) as CKRecordValue
                let deleted = state.pendingTombstones.contains(key)
                record["deleted"] = deleted as CKRecordValue
                if deleted {
                    record.encryptedValues["payload"] = nil
                } else if let entity = current[key] {
                    record.encryptedValues["payload"] = entity.payload as NSData
                } else {
                    continue
                }
                records.append(record)
            }

            guard !records.isEmpty else { continue }
            let result = try await database.modifyRecords(
                saving: records,
                deleting: [],
                savePolicy: .ifServerRecordUnchanged,
                atomically: false
            )
            for record in records {
                let key = record["entityKey"] as? String ?? ""
                if case .success? = result.saveResults[record.recordID] {
                    state.pendingUploads.remove(key)
                    state.pendingTombstones.remove(key)
                }
            }
            persistState()
        }
    }

    private func applyNewerRemoteBeforeUpload(_ remote: RemoteEntity) {
        var database = PlaybillStore.rawDatabase()
        if remote.deleted {
            if remote.kind == .credential {
                TMDBCredentialStore.set("", synchronize: false)
            } else {
                Self.remove(remote, from: &database)
                PlaybillStore.applyCloudDatabase(database)
            }
            state.hashes.removeValue(forKey: remote.key)
        } else if remote.kind == .credential {
            if let value = String(data: remote.payload, encoding: .utf8) {
                TMDBCredentialStore.set(value, synchronize: false)
                state.hashes[remote.key] = Self.digest(remote.payload)
                EventBus.shared.emit(.playbillUpdated)
            }
        } else if Self.apply(remote, to: &database) {
            PlaybillStore.applyCloudDatabase(database)
            state.hashes[remote.key] = Self.digest(remote.payload)
        }
        state.modifiedAt[remote.key] = remote.modifiedAt
        state.pendingUploads.remove(remote.key)
        state.pendingTombstones.remove(remote.key)
    }

    private func currentEntities() -> [String: Entity] {
        var entities = Self.entities(in: PlaybillStore.rawDatabase())
        let credential = TMDBCredentialStore.value
        if !credential.isEmpty {
            entities[EntityKey.credential] = Entity(
                key: EntityKey.credential,
                kind: .credential,
                entityID: "tmdb",
                payload: Data(credential.utf8),
                naturalDate: state.modifiedAt[EntityKey.credential] ?? Date()
            )
        }
        return entities
    }

    private func recordID(for key: String) -> CKRecord.ID {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return CKRecord.ID(recordName: "entity-\(digest)", zoneID: zoneID)
    }

    private static func entities(in database: PlaybillDatabase) -> [String: Entity] {
        var result: [String: Entity] = [:]
        func add<T: Encodable>(_ kind: EntityKind, _ id: String, _ value: T, _ date: Date) {
            guard let payload = encode(value) else { return }
            let key = "\(kind.rawValue)|\(id)"
            result[key] = Entity(key: key, kind: kind, entityID: id, payload: payload, naturalDate: date)
        }
        for value in database.catalog.values { add(.catalog, value.id, value, value.cachedAt) }
        for value in database.activities { add(.activity, value.id.uuidString, value, value.createdAt) }
        for (id, value) in database.playbackProgress { add(.progress, id, value, value.updatedAt) }
        for value in database.trackedShows { add(.tracked, value.targetID, value, value.trackedAt) }
        for value in database.lists { add(.list, value.id.uuidString, value, value.updatedAt) }
        for value in database.listItems { add(.listItem, value.id.uuidString, value, value.addedAt) }
        for value in database.showMemories { add(.showMemory, value.showKey, value, value.confirmedAt) }
        return result
    }

    private static func apply(_ remote: RemoteEntity, to database: inout PlaybillDatabase) -> Bool {
        switch remote.kind {
        case .catalog:
            guard let value: CatalogEntry = decode(remote.payload) else { return false }
            if let existing = database.catalog[value.id], existing.cachedAt > value.cachedAt { return false }
            database.catalog[value.id] = value
        case .activity:
            guard let value: WatchActivity = decode(remote.payload) else { return false }
            database.activities.removeAll { $0.id == value.id }
            database.activities.append(value)
        case .progress:
            guard let value: TitlePlaybackProgress = decode(remote.payload) else { return false }
            if let existing = database.playbackProgress[remote.entityID], existing.updatedAt > value.updatedAt { return false }
            database.playbackProgress[remote.entityID] = value
        case .tracked:
            guard let value: TrackedShow = decode(remote.payload) else { return false }
            database.trackedShows.removeAll { $0.targetID == value.targetID }
            database.trackedShows.append(value)
        case .list:
            guard let value: PlaybillList = decode(remote.payload) else { return false }
            database.lists.removeAll { $0.id == value.id }
            database.lists.append(value)
        case .listItem:
            guard let value: PlaybillListItem = decode(remote.payload) else { return false }
            database.listItems.removeAll { $0.id == value.id }
            database.listItems.append(value)
        case .showMemory:
            guard let value: ShowMatchMemory = decode(remote.payload) else { return false }
            database.showMemories.removeAll { $0.showKey == value.showKey }
            database.showMemories.append(value)
        case .credential:
            return false
        }
        return true
    }

    private static func remove(_ remote: RemoteEntity, from database: inout PlaybillDatabase) {
        switch remote.kind {
        case .catalog: database.catalog.removeValue(forKey: remote.entityID)
        case .activity: database.activities.removeAll { $0.id.uuidString == remote.entityID }
        case .progress: database.playbackProgress.removeValue(forKey: remote.entityID)
        case .tracked: database.trackedShows.removeAll { $0.targetID == remote.entityID }
        case .list:
            database.lists.removeAll { $0.id.uuidString == remote.entityID }
            database.listItems.removeAll { $0.listID.uuidString == remote.entityID }
        case .listItem: database.listItems.removeAll { $0.id.uuidString == remote.entityID }
        case .showMemory: database.showMemories.removeAll { $0.showKey == remote.entityID }
        case .credential: break
        }
    }

    private static func entityRecord(from record: CKRecord) -> RemoteEntity? {
        guard let key = record["entityKey"] as? String,
              let kindName = record["kind"] as? String,
              let kind = EntityKind(rawValue: kindName),
              let modifiedAt = record["modifiedAt"] as? Date else { return nil }
        let deleted = (record["deleted"] as? NSNumber)?.boolValue ?? false
        let payload = (record.encryptedValues["payload"] as? Data) ?? Data()
        let parts = splitKey(key)
        return RemoteEntity(
            key: key,
            kind: kind,
            entityID: parts.id,
            payload: payload,
            modifiedAt: modifiedAt,
            deleted: deleted
        )
    }

    private static func splitKey(_ key: String) -> (kind: EntityKind, id: String) {
        let parts = key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let kind = parts.first.flatMap { EntityKind(rawValue: String($0)) } ?? .catalog
        let id = parts.count > 1 ? String(parts[1]) : ""
        return (kind, id)
    }

    private static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(value)
    }

    private static func decode<T: Decodable>(_ data: Data) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func stateURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("Kinema", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("playbill-cloud-state.json")
    }

    private static func loadState() -> LocalState {
        guard let data = try? Data(contentsOf: stateURL()),
              let state = try? JSONDecoder().decode(LocalState.self, from: data) else { return LocalState() }
        return state
    }

    private func persistState() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: Self.stateURL(), options: .atomic)
    }

    private static func encodeToken(_ token: CKServerChangeToken?) -> Data? {
        guard let token else { return nil }
        return try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
    }

    private static func decodeToken(_ data: Data?) -> CKServerChangeToken? {
        guard let data else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }
}

private extension PlaybillCloudSync {
    enum EntityKind: String, Codable {
        case catalog, activity, progress, tracked, list, listItem, showMemory, credential
    }

    enum EntityKey {
        static let credential = "credential|tmdb"
    }

    struct Entity {
        let key: String
        let kind: EntityKind
        let entityID: String
        let payload: Data
        let naturalDate: Date
    }

    struct RemoteEntity {
        let key: String
        let kind: EntityKind
        let entityID: String
        let payload: Data
        let modifiedAt: Date
        let deleted: Bool
    }

    struct LocalState: Codable {
        var accountRecordName: String?
        var hashes: [String: String] = [:]
        var modifiedAt: [String: Date] = [:]
        var pendingUploads: Set<String> = []
        var pendingTombstones: Set<String> = []
        var changeTokenData: Data?

        init(accountRecordName: String? = nil) {
            self.accountRecordName = accountRecordName
        }
    }
}
