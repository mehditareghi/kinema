import Foundation

public enum KinemaAppGroup {
    public static let identifier = "group.io.kinema.app"
    public static let snapshotFileName = "widget-snapshot.json"
}

public struct WidgetEpisodeCard: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var showTitle: String
    public var episodeCode: String?
    public var episodeTitle: String?
    public var airDate: Date?
    public var dayLabel: String?
    public var deepLink: String

    public init(
        id: String,
        showTitle: String,
        episodeCode: String? = nil,
        episodeTitle: String? = nil,
        airDate: Date? = nil,
        dayLabel: String? = nil,
        deepLink: String
    ) {
        self.id = id
        self.showTitle = showTitle
        self.episodeCode = episodeCode
        self.episodeTitle = episodeTitle
        self.airDate = airDate
        self.dayLabel = dayLabel
        self.deepLink = deepLink
    }
}

public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public var updatedAt: Date
    public var nextUp: WidgetEpisodeCard?
    public var upcoming: [WidgetEpisodeCard]

    public init(
        updatedAt: Date = Date(),
        nextUp: WidgetEpisodeCard? = nil,
        upcoming: [WidgetEpisodeCard] = []
    ) {
        self.updatedAt = updatedAt
        self.nextUp = nextUp
        self.upcoming = upcoming
    }

    public var isEmpty: Bool {
        nextUp == nil && upcoming.isEmpty
    }
}

public enum WidgetSnapshotStore {
    public static func containerURL() -> URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: KinemaAppGroup.identifier
        )
    }

    public static func snapshotURL() -> URL? {
        containerURL()?.appendingPathComponent(KinemaAppGroup.snapshotFileName)
    }

    public static func write(_ snapshot: WidgetSnapshot) {
        guard let url = snapshotURL() else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: [.atomic])
        } catch {
            // Best-effort — widgets keep the previous snapshot.
        }
    }

    public static func read() -> WidgetSnapshot? {
        guard let url = snapshotURL(),
              let data = try? Data(contentsOf: url)
        else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }
}
