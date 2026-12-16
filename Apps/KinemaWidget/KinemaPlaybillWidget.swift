import WidgetKit
import SwiftUI
import KinemaWidgetSupport

struct KinemaPlaybillWidget: Widget {
    let kind = "KinemaPlaybillWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PlaybillTimelineProvider()) { entry in
            PlaybillWidgetEntryView(entry: entry)
                .containerBackground(for: .widget) {
                    PlaybillWidgetChrome.background
                }
        }
        .configurationDisplayName("Playbill")
        .description("Up next and what’s airing soon.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryRectangular,
        ])
    }
}

struct PlaybillTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> PlaybillWidgetEntry {
        PlaybillWidgetEntry.placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (PlaybillWidgetEntry) -> Void) {
        completion(PlaybillWidgetEntry(date: Date(), snapshot: WidgetSnapshotStore.read() ?? .placeholder))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PlaybillWidgetEntry>) -> Void) {
        let snapshot = WidgetSnapshotStore.read() ?? WidgetSnapshot()
        let entry = PlaybillWidgetEntry(date: Date(), snapshot: snapshot)
        let refresh = Calendar.current.date(byAdding: .hour, value: 6, to: Date()) ?? Date().addingTimeInterval(6 * 3600)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

struct PlaybillWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot

    static let placeholder = PlaybillWidgetEntry(
        date: Date(),
        snapshot: .placeholder
    )
}

extension WidgetSnapshot {
    static let placeholder = WidgetSnapshot(
        updatedAt: Date(),
        nextUp: WidgetEpisodeCard(
            id: "placeholder-next",
            showTitle: "Nocturne",
            episodeCode: "S01E04",
            episodeTitle: "The Mask",
            deepLink: "kinema://playbill"
        ),
        upcoming: [
            WidgetEpisodeCard(
                id: "placeholder-air",
                showTitle: "Nocturne",
                episodeCode: "S01E05",
                dayLabel: "Friday",
                deepLink: "kinema://playbill?section=air"
            )
        ]
    )
}

struct PlaybillWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: PlaybillWidgetEntry

    var body: some View {
        switch family {
        case .systemSmall:
            smallBody
        case .systemMedium:
            mediumBody
        case .accessoryRectangular:
            accessoryBody
        default:
            smallBody
        }
    }

    private var smallBody: some View {
        Group {
            if let next = entry.snapshot.nextUp {
                Link(destination: URL(string: next.deepLink) ?? URL(string: "kinema://playbill")!) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("UP NEXT")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(PlaybillWidgetChrome.brass)
                        Text(next.showTitle)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(PlaybillWidgetChrome.paper)
                            .lineLimit(2)
                        if let code = next.episodeCode {
                            Text(code)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(PlaybillWidgetChrome.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                emptyState(title: "Up next", message: "Open Playbill to track a series.")
            }
        }
        .widgetURL(URL(string: entry.snapshot.nextUp?.deepLink ?? "kinema://playbill"))
    }

    private var mediumBody: some View {
        HStack(alignment: .top, spacing: 14) {
            Link(destination: URL(string: entry.snapshot.nextUp?.deepLink ?? "kinema://playbill")!) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("UP NEXT")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(PlaybillWidgetChrome.brass)
                    if let next = entry.snapshot.nextUp {
                        Text(next.showTitle)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(PlaybillWidgetChrome.paper)
                            .lineLimit(2)
                        subtitle(for: next)
                    } else {
                        Text("Nothing queued")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(PlaybillWidgetChrome.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }

            Rectangle()
                .fill(PlaybillWidgetChrome.hairline.opacity(0.55))
                .frame(width: 1)
                .padding(.vertical, 2)

            Link(destination: URL(string: "kinema://playbill?section=air")!) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ON THE AIR")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(PlaybillWidgetChrome.brass)
                    if entry.snapshot.upcoming.isEmpty {
                        Text("Nothing scheduled")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(PlaybillWidgetChrome.secondary)
                    } else {
                        ForEach(entry.snapshot.upcoming.prefix(3)) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.showTitle)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(PlaybillWidgetChrome.paper)
                                    .lineLimit(1)
                                HStack(spacing: 4) {
                                    if let day = item.dayLabel {
                                        Text(day)
                                    }
                                    if let code = item.episodeCode {
                                        Text(code)
                                    }
                                }
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(PlaybillWidgetChrome.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private var accessoryBody: some View {
        Group {
            if let next = entry.snapshot.nextUp {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Up next")
                        .font(.caption2)
                    Text(next.showTitle)
                        .font(.headline)
                        .lineLimit(1)
                    if let code = next.episodeCode {
                        Text(code)
                            .font(.caption2)
                    }
                }
            } else if let air = entry.snapshot.upcoming.first {
                VStack(alignment: .leading, spacing: 1) {
                    Text(air.dayLabel ?? "Soon")
                        .font(.caption2)
                    Text(air.showTitle)
                        .font(.headline)
                        .lineLimit(1)
                    if let code = air.episodeCode {
                        Text(code)
                            .font(.caption2)
                    }
                }
            } else {
                Text("Playbill is quiet")
                    .font(.caption)
            }
        }
        .widgetURL(URL(string: entry.snapshot.nextUp?.deepLink ?? "kinema://playbill?section=air"))
    }

    private func subtitle(for card: WidgetEpisodeCard) -> some View {
        Group {
            if let code = card.episodeCode, let title = card.episodeTitle {
                Text("\(code) · \(title)")
            } else if let code = card.episodeCode {
                Text(code)
            } else if let title = card.episodeTitle {
                Text(title)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(PlaybillWidgetChrome.secondary)
        .lineLimit(2)
    }

    private func emptyState(title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(PlaybillWidgetChrome.brass)
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(PlaybillWidgetChrome.secondary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

enum PlaybillWidgetChrome {
    static let paper = Color(red: 0.96, green: 0.94, blue: 0.90)
    static let brass = Color(red: 0.78, green: 0.62, blue: 0.36)
    static let secondary = Color(red: 0.72, green: 0.68, blue: 0.62)
    static let hairline = Color.white.opacity(0.22)
    static let background = LinearGradient(
        colors: [
            Color(red: 0.10, green: 0.10, blue: 0.11),
            Color(red: 0.14, green: 0.12, blue: 0.10),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

#if DEBUG
#Preview(as: .systemSmall) {
    KinemaPlaybillWidget()
} timeline: {
    PlaybillWidgetEntry.placeholder
}

#Preview(as: .systemMedium) {
    KinemaPlaybillWidget()
} timeline: {
    PlaybillWidgetEntry.placeholder
}
#endif
