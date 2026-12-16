import SwiftUI
import KinemaPlaybill
import KinemaCore

/// My Reel — overview (always-on) + period chapter from separate Backlot APIs.
/// Chrome matches Up next / Air: KinemaSectionTitle, radius-14 cards, 28pt pad.
struct PlaybillReelView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var range: PlaybillReelRange = .thirtyDays
    @State private var overview = PlaybillReelOverview.empty
    @State private var period = PlaybillReelPeriod.empty()
    @State private var showDataTools = false
    @State private var playbillToken: UUID?
    @State private var isLoadingOverview = false
    @State private var isLoadingPeriod = false
    @State private var overviewSource: BacklotReelClient.Source?
    @State private var periodSource: BacklotReelClient.Source?
    @State private var loadError: String?
    @State private var selectedHeatmapDay: PlaybillReelHeatmapDay?
    @State private var heatmapMeasuredWidth: CGFloat = 0

    private var isCompact: Bool { horizontalSizeClass == .compact }
    private var hasLibrary: Bool {
        overview.lifetimeWatches > 0 || overview.trackedCounts.activeSeries > 0
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                statusRow

                if let loadError, !hasLibrary, !isLoadingOverview {
                    Label(loadError, systemImage: "exclamationmark.triangle.fill")
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.accent)
                }

                if !hasLibrary && isLoadingOverview {
                    ProgressView("Loading reel…")
                        .font(KinemaType.metadata)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 24)
                } else if !hasLibrary {
                    emptyState
                } else {
                    todayPulse
                    lifetimeShelf
                    heatmapSection
                    if !overview.catchUp.isEmpty { catchUpSection }
                    if !overview.almostFinished.isEmpty { almostFinishedSection }
                    habitsSection
                    periodSection
                    if !plateItems.isEmpty { watchingNowSection }
                }

                dataToolsSection
            }
            .padding(.horizontal, 28)
            .padding(.top, 18)
            .padding(.bottom, 44)
        }
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $selectedHeatmapDay) { day in
            heatmapDaySheet(day)
                #if os(iOS)
                .presentationDetents([.height(220), .medium])
                .presentationDragIndicator(.visible)
                #endif
        }
        .onAppear {
            if let cached = BacklotReelClient.cachedOverview() {
                overview = cached
                overviewSource = .cache
            }
            if let cached = BacklotReelClient.cachedPeriod(range: range) {
                period = cached
                periodSource = .cache
            }
            playbillToken = EventBus.shared.subscribe { event in
                if case .playbillUpdated = event {
                    Task {
                        await reloadOverview(forceNetwork: true)
                        await reloadPeriod(forceNetwork: true)
                    }
                }
            }
            Task {
                await reloadOverview()
                await reloadPeriod()
            }
        }
        .onDisappear {
            if let playbillToken { EventBus.shared.unsubscribe(playbillToken) }
        }
        .onChange(of: range) { _, newRange in
            if let cached = BacklotReelClient.cachedPeriod(range: newRange) {
                period = cached
                periodSource = .cache
            } else {
                period = .empty(range: newRange)
            }
            Task { await reloadPeriod() }
        }
    }

    // MARK: - Status

    private var statusRow: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            statusChip
        }
    }

    private var statusChip: some View {
        let loading = isLoadingOverview || isLoadingPeriod
        let source = periodSource ?? overviewSource
        return HStack(spacing: 6) {
            if loading {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: source == .cache ? "externaldrive.fill" : "icloud.fill")
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(loading ? "Updating" : (source == .cache ? "Cached" : "Backlot"))
                .font(KinemaType.micro)
                .lineLimit(1)
        }
        .foregroundStyle(KinemaTheme.secondaryText)
        .frame(minWidth: 88, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Streak

    private var todayPulse: some View {
        let streak = overview.streak
        let active = streak.currentDays > 0
        let safeToday = streak.watchedToday

        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                "Streak",
                systemImage: "flame.fill",
                subtitle: streakDetail
            )

            reelStatCard {
                HStack(alignment: .lastTextBaseline, spacing: 10) {
                    Text(active ? "\(streak.currentDays)" : "0")
                        .font(KinemaType.title)
                        .foregroundStyle(active ? KinemaTheme.accent : KinemaTheme.secondaryText)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(active ? (streak.currentDays == 1 ? "day" : "days") : "no streak")
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                    Spacer(minLength: 8)
                    if streak.longestDays > 0 {
                        Text("Best \(streak.longestDays)d")
                            .font(KinemaType.microStrong)
                            .foregroundStyle(KinemaTheme.brass)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: safeToday ? "checkmark.circle.fill" : (active ? "flame" : "moon.zzz"))
                        .font(.system(size: 12, weight: .semibold))
                    Text(streakStatusChip)
                        .font(KinemaType.microStrong)
                }
                .foregroundStyle(safeToday ? KinemaTheme.accent : (active ? KinemaTheme.brass : KinemaTheme.secondaryText))
            }
        }
    }

    private var streakDetail: String {
        let streak = overview.streak
        if streak.currentDays <= 0 {
            return "Finish anything today to start a run."
        }
        if streak.watchedToday {
            return "Logged today — you’re clear until tomorrow."
        }
        return "Still open today — one watch keeps it alive."
    }

    private var streakStatusChip: String {
        let streak = overview.streak
        if streak.currentDays <= 0 { return "Idle" }
        if streak.watchedToday { return "Safe today" }
        return "Due today"
    }

    // MARK: - Lifetime shelf

    private var lifetimeShelf: some View {
        let counts = overview.trackedCounts
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                "Library",
                systemImage: "rectangle.stack.fill",
                subtitle: lifetimeBreakdownLine
            )

            reelStatCard {
                HStack(alignment: .lastTextBaseline, spacing: 10) {
                    Text(PlaybillDurationFormatter.compact(hours: overview.lifetimeHours))
                        .font(KinemaType.title)
                        .foregroundStyle(KinemaTheme.accent)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("lifetime")
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                    Spacer(minLength: 0)
                }

                Text("On the board".uppercased())
                    .font(KinemaType.microBold)
                    .tracking(1.0)
                    .foregroundStyle(KinemaTheme.brass)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        libraryBoardStat("\(counts.watching)", "watching")
                        libraryBoardDivider
                        libraryBoardStat("\(counts.waiting)", "waiting")
                        libraryBoardDivider
                        libraryBoardStat("\(counts.planToWatch)", "later")
                        libraryBoardDivider
                        libraryBoardStat("\(counts.completed)", "done")
                        if counts.dropped > 0 {
                            libraryBoardDivider
                            libraryBoardStat("\(counts.dropped)", "dropped")
                        }
                    }

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12),
                        ],
                        alignment: .leading,
                        spacing: 10
                    ) {
                        libraryBoardStat("\(counts.watching)", "watching")
                        libraryBoardStat("\(counts.waiting)", "waiting")
                        libraryBoardStat("\(counts.planToWatch)", "later")
                        libraryBoardStat("\(counts.completed)", "done")
                        if counts.dropped > 0 {
                            libraryBoardStat("\(counts.dropped)", "dropped")
                        }
                    }
                }
            }
        }
    }

    private var lifetimeBreakdownLine: String {
        let watches = overview.lifetimeWatches
        let episodes = overview.lifetimeEpisodeWatches
        let films = overview.lifetimeMovieWatches
        let watchWord = watches == 1 ? "watch" : "watches"
        let filmWord = films == 1 ? "film" : "films"
        return "\(watches.formatted()) \(watchWord) · \(episodes.formatted()) episodes · \(films.formatted()) \(filmWord)"
    }

    private var libraryBoardDivider: some View {
        Rectangle()
            .fill(KinemaTheme.hairline.opacity(0.55))
            .frame(width: 0.6, height: 28)
            .padding(.horizontal, isCompact ? 10 : 14)
    }

    private func libraryBoardStat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(KinemaType.metadataStrong)
                .foregroundStyle(KinemaTheme.paper)
                .monospacedDigit()
            Text(label)
                .font(KinemaType.micro)
                .foregroundStyle(KinemaTheme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Heatmap

    private var heatmapSection: some View {
        let weeks = heatmapWeeks
        let weekCount = max(weeks.count, 1)
        let width = heatmapMeasuredWidth > 0 ? heatmapMeasuredWidth : (isCompact ? 360 : 720)
        let layout = heatmapLayout(width: width, weekCount: weekCount)
        let calendarHeight = layout.cell * 7 + layout.spacing * 6

        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                "Year in watching",
                systemImage: "calendar",
                subtitle: layout.needsScroll ? "Swipe the year · tap a day for detail." : "Tap a day for detail.",
                trailing: {
                    Text("52w")
                        .font(KinemaType.metadataStrong)
                        .foregroundStyle(KinemaTheme.brass)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
                }
            )

            reelStatCard(spacing: 12) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: layout.needsScroll) {
                        HStack(alignment: .top, spacing: layout.spacing) {
                            weekdayGutter(cell: layout.cell, spacing: layout.spacing)
                            ForEach(Array(weeks.enumerated()), id: \.offset) { index, week in
                                heatmapWeekColumn(week, id: index, cell: layout.cell, spacing: layout.spacing)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: calendarHeight + 2, alignment: .topLeading)
                    .clipped()
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: HeatmapWidthKey.self, value: geo.size.width)
                        }
                    )
                    .onPreferenceChange(HeatmapWidthKey.self) { measured in
                        guard measured > 0, abs(measured - heatmapMeasuredWidth) > 0.5 else { return }
                        heatmapMeasuredWidth = measured
                    }
                    .onChange(of: heatmapMeasuredWidth) { _, newWidth in
                        let next = heatmapLayout(width: newWidth, weekCount: weekCount)
                        guard next.needsScroll, !weeks.isEmpty else { return }
                        DispatchQueue.main.async {
                            proxy.scrollTo(weeks.count - 1, anchor: .trailing)
                        }
                    }
                    .onAppear {
                        let next = heatmapLayout(width: width, weekCount: weekCount)
                        guard next.needsScroll, !weeks.isEmpty else { return }
                        proxy.scrollTo(weeks.count - 1, anchor: .trailing)
                    }
                }

                HStack(spacing: 6) {
                    Text("Less")
                        .font(KinemaType.micro)
                        .foregroundStyle(KinemaTheme.secondaryText)
                    ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { value in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(heatmapColor(for: value))
                            .frame(width: 10, height: 10)
                    }
                    Text("More")
                        .font(KinemaType.micro)
                        .foregroundStyle(KinemaTheme.secondaryText)
                    Spacer()
                }
            }
        }
    }

    private struct HeatmapLayout {
        var cell: CGFloat
        var spacing: CGFloat
        var needsScroll: Bool
    }

    private func heatmapLayout(width: CGFloat, weekCount: Int) -> HeatmapLayout {
        let gutter: CGFloat = 14
        let spacing: CGFloat = 2
        let minCell: CGFloat = 9
        let gaps = CGFloat(max(weekCount - 1, 0))
        let usable = max(0, width - gutter - 1)
        let fill = weekCount > 0 ? (usable - gaps * spacing) / CGFloat(weekCount) : minCell
        if fill >= minCell {
            return HeatmapLayout(cell: floor(fill * 2) / 2, spacing: spacing, needsScroll: false)
        }
        return HeatmapLayout(cell: minCell, spacing: spacing, needsScroll: true)
    }

    private func weekdayGutter(cell: CGFloat, spacing: CGFloat) -> some View {
        let labels = ["M", "", "W", "", "F", "", ""]
        return VStack(spacing: spacing) {
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                Text(label.isEmpty ? " " : label)
                    .font(.system(size: max(7, min(10, cell * 0.7)), weight: .medium))
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .frame(width: 12, height: cell, alignment: .trailing)
            }
        }
        .padding(.trailing, 2)
    }

    private func heatmapWeekColumn(
        _ days: [PlaybillReelHeatmapDay],
        id: Int,
        cell: CGFloat,
        spacing: CGFloat
    ) -> some View {
        VStack(spacing: spacing) {
            ForEach(days) { day in
                Button {
                    selectedHeatmapDay = day
                } label: {
                    RoundedRectangle(cornerRadius: max(2, cell * 0.18), style: .continuous)
                        .fill(heatmapColor(for: day.intensity))
                        .frame(width: cell, height: cell)
                }
                .buttonStyle(.plain)
                .help(heatmapTooltip(day))
                .accessibilityLabel(heatmapTooltip(day))
            }
        }
        .id(id)
    }

    private var heatmapWeeks: [[PlaybillReelHeatmapDay]] {
        let days = overview.heatmap
        guard !days.isEmpty else { return [] }
        return stride(from: 0, to: days.count, by: 7).map { start in
            Array(days[start..<min(start + 7, days.count)])
        }
    }

    private func heatmapColor(for intensity: Double) -> Color {
        if intensity <= 0 { return KinemaTheme.secondaryText.opacity(0.12) }
        return KinemaTheme.accent.opacity(0.18 + intensity * 0.72)
    }

    private func heatmapTooltip(_ day: PlaybillReelHeatmapDay) -> String {
        let date = day.date.formatted(date: .abbreviated, time: .omitted)
        if day.watches == 0 { return "\(date): no watches" }
        return "\(date): \(day.watches) watches, \(PlaybillDurationFormatter.compact(hours: day.hours))"
    }

    private func heatmapDaySheet(_ day: PlaybillReelHeatmapDay) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(day.date.formatted(.dateTime.weekday(.wide).month().day().year()))
                .font(KinemaType.labelStrong)
                .foregroundStyle(KinemaTheme.paper)
            if day.watches == 0 {
                Text("No completed watches this day.")
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
            } else {
                HStack(spacing: 12) {
                    metricTile("\(day.watches)", day.watches == 1 ? "watch" : "watches")
                    metricTile(PlaybillDurationFormatter.compact(hours: day.hours), "watched", accent: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(KinemaTheme.auditorium)
    }

    // MARK: - Period chapter

    private var periodSection: some View {
        let stats = period.stats
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                "This chapter",
                systemImage: "clock.fill",
                subtitle: "A date-ranged slice of your watching.",
                trailing: {
                    if isLoadingPeriod {
                        ProgressView().controlSize(.mini)
                    }
                }
            )

            Picker("Reel range", selection: $range) {
                ForEach(PlaybillReelRange.allCases) { value in
                    Text(value.title).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: isCompact ? .infinity : 340)

            if stats.watches == 0 {
                reelStatCard {
                    Text("Quiet in \(range.contextLabel.lowercased()).")
                        .font(KinemaType.labelStrong)
                        .foregroundStyle(KinemaTheme.paper)
                    Text("Lifetime, catch-up, and finish-line above still count — this range just hasn’t logged anything yet.")
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                reelStatCard {
                    HStack(alignment: .lastTextBaseline, spacing: 10) {
                        Text(PlaybillDurationFormatter.compact(hours: stats.hours))
                            .font(KinemaType.title)
                            .foregroundStyle(KinemaTheme.accent)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text("watched")
                            .font(KinemaType.metadata)
                            .foregroundStyle(KinemaTheme.secondaryText)
                        Spacer(minLength: 0)
                        if let delta = periodDeltaLabel {
                            Text(delta)
                                .font(KinemaType.microStrong)
                                .foregroundStyle(KinemaTheme.brass)
                        }
                    }

                    Text(periodSummaryLine)
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    if let takeaway = periodTakeaway, takeaway != periodSummaryLine {
                        Text(takeaway)
                            .font(KinemaType.labelStrong)
                            .foregroundStyle(KinemaTheme.paper)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let latest = stats.latestTitle {
                        HStack(spacing: 6) {
                            Text("Last up")
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText)
                            Text(latest)
                                .font(KinemaType.microStrong)
                                .foregroundStyle(KinemaTheme.paper)
                                .lineLimit(1)
                            if let when = stats.latestWatchedAt {
                                Text("· \(when.formatted(.relative(presentation: .named)))")
                                    .font(KinemaType.micro)
                                    .foregroundStyle(KinemaTheme.secondaryText)
                            }
                        }
                    }

                    chapterMixBar

                    if !stats.trendPoints.isEmpty {
                        chapterRhythm
                    }
                }

                if !stats.topTitles.isEmpty {
                    topTitlesSection
                }
            }
        }
    }

    private var periodSummaryLine: String {
        let stats = period.stats
        var parts: [String] = []
        parts.append("\(stats.watches.formatted()) \(stats.watches == 1 ? "watch" : "watches")")
        if stats.episodeWatches > 0 {
            parts.append("\(stats.episodeWatches.formatted()) episodes")
        }
        if stats.movieWatches > 0 {
            parts.append("\(stats.movieWatches.formatted()) \(stats.movieWatches == 1 ? "film" : "films")")
        }
        parts.append("\(stats.activeDays) active \(stats.activeDays == 1 ? "day" : "days")")
        if stats.replays > 0 {
            parts.append("\(stats.replays) \(stats.replays == 1 ? "rewatch" : "rewatches")")
        }
        return parts.joined(separator: " · ")
    }

    private var periodDeltaLabel: String? {
        guard range == .thirtyDays, period.previous30DaysHours > 0, period.stats.watches > 0 else { return nil }
        let delta = period.stats.hours - period.previous30DaysHours
        let threshold = max(0.5, period.previous30DaysHours * 0.12)
        guard abs(delta) >= threshold else { return nil }
        let amount = PlaybillDurationFormatter.compact(hours: abs(delta))
        return delta > 0 ? "↑ \(amount) vs prior 30d" : "↓ \(amount) vs prior 30d"
    }

    private var periodTakeaway: String? {
        let stats = period.stats
        guard stats.watches > 0 else { return nil }
        let total = stats.filmHours + stats.seriesHours
        if total > 0 {
            let seriesShare = stats.seriesHours / total
            if seriesShare >= 0.7 { return "Series carried this chapter." }
            if seriesShare <= 0.3 { return "Films took the lead." }
        }
        if !stats.topGenres.isEmpty {
            let genres = stats.topGenres.prefix(3).map(\.label).joined(separator: " · ")
            return "Mostly \(genres)."
        }
        return nil
    }

    private var chapterMixBar: some View {
        let total = max(0.01, period.stats.filmHours + period.stats.seriesHours)
        let seriesShare = period.stats.seriesHours / total
        let filmShare = period.stats.filmHours / total
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                HStack(spacing: 3) {
                    if seriesShare > 0 {
                        Capsule().fill(KinemaTheme.accent)
                            .frame(width: max(3, geometry.size.width * CGFloat(seriesShare) - 1.5))
                    }
                    if filmShare > 0 {
                        Capsule().fill(KinemaTheme.brass.opacity(0.85))
                            .frame(width: max(3, geometry.size.width * CGFloat(filmShare) - 1.5))
                    }
                }
            }
            .frame(height: 8)

            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    Circle().fill(KinemaTheme.accent).frame(width: 6, height: 6)
                    Text("Series \(Int((seriesShare * 100).rounded()))% · \(PlaybillDurationFormatter.compact(hours: period.stats.seriesHours))")
                }
                HStack(spacing: 5) {
                    Circle().fill(KinemaTheme.brass).frame(width: 6, height: 6)
                    Text("Films \(Int((filmShare * 100).rounded()))% · \(PlaybillDurationFormatter.compact(hours: period.stats.filmHours))")
                }
            }
            .font(KinemaType.micro)
            .foregroundStyle(KinemaTheme.secondaryText)
        }
    }

    private var chapterRhythm: some View {
        let points = period.stats.trendPoints
        let peak = points.map(\.hours).max() ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            Text(rhythmTakeaway)
                .font(KinemaType.microStrong)
                .foregroundStyle(KinemaTheme.paper)
                .fixedSize(horizontal: false, vertical: true)

            GeometryReader { geometry in
                let spacing: CGFloat = points.count > 10 ? 3 : (points.count > 6 ? 5 : 8)
                let available = max(1, geometry.size.width - spacing * CGFloat(max(0, points.count - 1)))
                let barWidth = max(4, available / CGFloat(max(1, points.count)))
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(points) { point in
                        let isPeak = point.hours == peak && peak > 0
                        RoundedRectangle(cornerRadius: min(4, barWidth / 2), style: .continuous)
                            .fill(isPeak ? KinemaTheme.accent : KinemaTheme.secondaryText.opacity(0.22))
                            .frame(width: barWidth, height: max(3, 56 * CGFloat(point.hours / max(0.01, peak))))
                            .accessibilityLabel("\(point.label): \(PlaybillDurationFormatter.compact(hours: point.hours))")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            .frame(height: 64)
        }
    }

    private var rhythmTakeaway: String {
        guard let peak = period.stats.trendPoints.max(by: { $0.hours < $1.hours }), peak.hours > 0 else {
            return "Watching was spread lightly across this period."
        }
        return "Heaviest stretch · \(peak.label) · \(PlaybillDurationFormatter.compact(hours: peak.hours))"
    }

    // MARK: - Catch up

    private var catchUpSection: some View {
        let items = overview.catchUp.sorted { $0.missedAiredCount > $1.missedAiredCount }
        let shown = Array(items.prefix(6))
        let totalBehind = overview.catchUpEpisodeCount
        let showCount = max(overview.catchUpShowCount, items.count)
        let hiddenShows = max(0, showCount - shown.count)

        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                "Catch up",
                systemImage: "arrow.uturn.backward",
                subtitle: totalBehind == 1
                    ? "One aired episode is waiting to be marked."
                    : "Aired episodes you haven’t logged — deepest backlog first.",
                trailing: {
                    Text("\(totalBehind)")
                        .font(KinemaType.metadataStrong)
                        .foregroundStyle(KinemaTheme.brass)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
                }
            )

            VStack(spacing: 8) {
                ForEach(shown) { item in
                    NavigationLink(value: PlaybillRoute.show(item.show)) {
                        catchUpCard(item)
                    }
                    .buttonStyle(PlaybillCardPressStyle())
                }
            }

            if hiddenShows > 0 {
                Text("+\(hiddenShows) more show\(hiddenShows == 1 ? "" : "s") behind")
                    .font(KinemaType.micro)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }
        }
    }

    private func catchUpCard(_ item: PlaybillReelCatchUpItem) -> some View {
        let still = item.nextEpisode?.posterPath
            ?? item.nextEpisode?.backdropPath
            ?? item.show.backdropPath
            ?? item.show.posterPath
        let usesStill = item.nextEpisode?.posterPath != nil
            || item.nextEpisode?.backdropPath != nil
            || item.show.backdropPath != nil

        return HStack(spacing: 12) {
            PlaybillPosterThumb(
                path: still,
                kind: usesStill ? .episode : .tvShow,
                aspectOverride: usesStill ? 16 / 9 : PlaybillPosterLayout.posterAspect
            )
            .frame(width: usesStill ? 84 : 40, height: usesStill ? 47 : 60)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.show.title)
                    .font(KinemaType.microStrong)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .lineLimit(1)

                Text(catchUpPrimary(item))
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text("\(item.missedAiredCount) behind")
                        .font(KinemaType.micro)
                        .foregroundStyle(KinemaTheme.accent)
                    Text("·")
                        .font(KinemaType.micro)
                        .foregroundStyle(KinemaTheme.secondaryText.opacity(0.5))
                    Text(item.status.label)
                        .font(KinemaType.micro)
                        .foregroundStyle(KinemaTheme.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.45))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
        }
        .contentShape(Rectangle())
    }

    private func catchUpPrimary(_ item: PlaybillReelCatchUpItem) -> String {
        guard let next = item.nextEpisode,
              let season = next.seasonNumber,
              let episode = next.episodeNumber else {
            return "\(item.missedAiredCount) episodes behind"
        }
        return String(format: "S%02dE%02d", season, episode)
    }

    // MARK: - Finish line

    private var almostFinishedSection: some View {
        let items = overview.almostFinished.sorted { lhs, rhs in
            remainingEpisodes(lhs) < remainingEpisodes(rhs)
        }

        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                "Finish line",
                systemImage: "flag.checkered",
                subtitle: "Five or fewer episodes left — wrap one tonight.",
                trailing: {
                    Text("\(items.count)")
                        .font(KinemaType.metadataStrong)
                        .foregroundStyle(KinemaTheme.brass)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
                }
            )

            VStack(spacing: 8) {
                ForEach(items) { item in
                    NavigationLink(value: PlaybillRoute.show(item.show)) {
                        finishLineCard(item)
                    }
                    .buttonStyle(PlaybillCardPressStyle())
                }
            }
        }
    }

    private func finishLineCard(_ item: PlaybillReelWatchingItem) -> some View {
        let left = remainingEpisodes(item)
        return HStack(spacing: 12) {
            PlaybillPosterThumb(
                path: item.show.posterPath,
                kind: .tvShow,
                aspectOverride: PlaybillPosterLayout.posterAspect
            )
            .frame(width: 40, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.show.title)
                    .font(KinemaType.microStrong)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .lineLimit(1)

                Text(left == 1 ? "1 left" : "\(left) left")
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)

                HStack(spacing: 6) {
                    if let next = item.nextEpisodeLabel {
                        Text("Next \(next)")
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText)
                            .lineLimit(1)
                    }
                    if let total = item.totalEpisodeCount, total > 0 {
                        Text("·")
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText.opacity(0.5))
                        Text("\(item.watchedEpisodeCount)/\(total)")
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText)
                            .monospacedDigit()
                    }
                }

                if let total = item.totalEpisodeCount, total > 0 {
                    ProgressView(value: item.progressFraction)
                        .tint(KinemaTheme.brass)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.45))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
        }
        .contentShape(Rectangle())
    }

    private func remainingEpisodes(_ item: PlaybillReelWatchingItem) -> Int {
        guard let total = item.totalEpisodeCount else { return 5 }
        return max(0, total - item.watchedEpisodeCount)
    }

    // MARK: - Habits

    private var habitsSection: some View {
        let weekdayPeak = overview.weekdayStats.max(by: { $0.hours < $1.hours })
        let daypartPeak = overview.daypartStats.max(by: { $0.hours < $1.hours })
        let weekdayMax = max(0.01, weekdayPeak?.hours ?? 0)
        let daypartTotal = overview.daypartStats.reduce(0.0) { $0 + $1.hours }
        let hasSignal = (weekdayPeak?.hours ?? 0) > 0 && (daypartPeak?.hours ?? 0) > 0

        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                "When you watch",
                systemImage: "moon.stars.fill",
                subtitle: hasSignal
                    ? "Your densest habit across history."
                    : "Not enough history yet to name a habit."
            )

            if hasSignal, let weekdayPeak, let daypartPeak {
                reelStatCard {
                    Text("\(weekdayName(weekdayPeak.weekday)) · \(daypartPeak.label)")
                        .font(KinemaType.labelStrong)
                        .foregroundStyle(KinemaTheme.paper)
                        .lineLimit(2)
                    Text("\(daypartPeak.detail)")
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)

                    HStack(spacing: 6) {
                        ForEach(overview.weekdayStats) { day in
                            let intensity = day.hours / weekdayMax
                            let isPeak = day.hours == weekdayMax && day.hours > 0
                            Text(day.shortLabel)
                                .font(KinemaType.microBold)
                                .foregroundStyle(isPeak ? KinemaTheme.auditorium : KinemaTheme.paper.opacity(0.55 + intensity * 0.45))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isPeak
                                              ? KinemaTheme.accent
                                              : KinemaTheme.secondaryText.opacity(0.08 + intensity * 0.22))
                                )
                                .accessibilityLabel("\(weekdayName(day.weekday)): \(PlaybillDurationFormatter.compact(hours: day.hours))")
                        }
                    }

                    if daypartTotal > 0.05 {
                        VStack(spacing: 8) {
                            ForEach(overview.daypartStats.sorted { $0.hours > $1.hours }) { part in
                                let share = part.hours / daypartTotal
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(part.label)
                                        .font(KinemaType.microStrong)
                                        .foregroundStyle(part.id == daypartPeak.id ? KinemaTheme.paper : KinemaTheme.secondaryText)
                                        .frame(width: isCompact ? 72 : 88, alignment: .leading)
                                    Text(part.detail)
                                        .font(KinemaType.micro)
                                        .foregroundStyle(KinemaTheme.secondaryText)
                                    Spacer(minLength: 8)
                                    Text(PlaybillDurationFormatter.compact(hours: part.hours))
                                        .font(KinemaType.microStrong)
                                        .foregroundStyle(part.id == daypartPeak.id ? KinemaTheme.accent : KinemaTheme.paper)
                                        .monospacedDigit()
                                    Text("\(Int((share * 100).rounded()))%")
                                        .font(KinemaType.micro)
                                        .foregroundStyle(KinemaTheme.secondaryText)
                                        .monospacedDigit()
                                        .frame(width: 36, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Top titles

    @ViewBuilder
    private var topTitlesSection: some View {
        let values = Array(period.stats.topTitles.prefix(5))
        if !values.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Heavy hitters".uppercased())
                    .font(KinemaType.microBold)
                    .tracking(1.0)
                    .foregroundStyle(KinemaTheme.brass)

                VStack(spacing: 8) {
                    ForEach(Array(values.enumerated()), id: \.element.id) { index, item in
                        topTitleDestination(for: item) {
                            topTitleCard(item, rank: index + 1)
                        }
                    }
                }
            }
        }
    }

    private func topTitleCard(_ item: PlaybillReelRankedItem, rank: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(KinemaType.microBold)
                .foregroundStyle(rank == 1 ? KinemaTheme.accent : KinemaTheme.secondaryText)
                .monospacedDigit()
                .frame(width: 18, alignment: .leading)

            PlaybillPosterThumb(
                path: item.posterPath,
                kind: item.kind ?? .movie,
                aspectOverride: PlaybillPosterLayout.posterAspect
            )
            .frame(width: 40, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.label)
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)
                    .lineLimit(1)
                Text(topTitleMeta(item))
                    .font(KinemaType.micro)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .lineLimit(1)
                if rank == 1, period.stats.hours > 0 {
                    let share = item.hours / max(0.01, period.stats.hours)
                    Text("\(Int((share * 100).rounded()))% of this chapter")
                        .font(KinemaType.microStrong)
                        .foregroundStyle(KinemaTheme.brass)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(PlaybillDurationFormatter.compact(hours: item.hours))
                .font(KinemaType.micro)
                .foregroundStyle(KinemaTheme.secondaryText)
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
        }
        .contentShape(Rectangle())
    }

    private func topTitleMeta(_ item: PlaybillReelRankedItem) -> String {
        var parts: [String] = []
        if item.watches > 0 {
            parts.append("\(item.watches) \(item.watches == 1 ? "watch" : "watches")")
        }
        if let kind = item.kind {
            parts.append(kind == .movie ? "Film" : "Series")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func topTitleDestination<Content: View>(
        for item: PlaybillReelRankedItem,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if let targetID = item.targetID, let entry = PlaybillStore.entry(for: targetID) {
            NavigationLink(value: route(for: entry)) {
                content()
            }
            .buttonStyle(PlaybillCardPressStyle())
        } else {
            content()
        }
    }

    private func route(for entry: CatalogEntry) -> PlaybillRoute {
        if entry.kind == .tvShow || entry.kind == .episode {
            let show = entry.kind == .tvShow ? entry : entry.parentShowID.flatMap(PlaybillStore.entry(for:))
            if let show { return .show(show) }
        }
        return .title(entry, nil)
    }

    // MARK: - On your plate

    private var plateItems: [PlaybillReelWatchingItem] {
        let finishIDs = Set(overview.almostFinished.map(\.id))
        return overview.watchingNow
            .filter { !finishIDs.contains($0.id) }
            .sorted { continuePriority($0) > continuePriority($1) }
    }

    private func continuePriority(_ item: PlaybillReelWatchingItem) -> Int {
        var score = 0
        if item.nextEpisodeLabel != nil { score += 100 }
        if item.status == .watching { score += 40 }
        if item.status == .waiting { score += 10 }
        if item.missedAiredCount == 0 {
            score += 50
        } else {
            score -= min(35, item.missedAiredCount * 3)
        }
        if let total = item.totalEpisodeCount, total > 0 {
            score += Int(item.progressFraction * 20)
        }
        return score
    }

    private var watchingNowSection: some View {
        let items = Array(plateItems.prefix(6))
        let readyCount = plateItems.filter { $0.nextEpisodeLabel != nil && $0.missedAiredCount == 0 }.count

        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                "On your plate",
                systemImage: "play.square.stack",
                subtitle: "Continue where you left off. Deep backlogs stay under Catch up.",
                trailing: {
                    if readyCount > 0 {
                        Text("\(readyCount)")
                            .font(KinemaType.metadataStrong)
                            .foregroundStyle(KinemaTheme.brass)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
                    }
                }
            )

            VStack(spacing: 8) {
                ForEach(items) { item in
                    NavigationLink(value: PlaybillRoute.show(item.show)) {
                        plateCard(item)
                    }
                    .buttonStyle(PlaybillCardPressStyle())
                }
            }
        }
    }

    private func plateCard(_ item: PlaybillReelWatchingItem) -> some View {
        HStack(spacing: 12) {
            PlaybillPosterThumb(
                path: item.show.posterPath,
                kind: .tvShow,
                aspectOverride: PlaybillPosterLayout.posterAspect
            )
            .frame(width: 40, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.show.title)
                    .font(KinemaType.microStrong)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .lineLimit(1)

                Text(platePrimary(item))
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let total = item.totalEpisodeCount, total > 0 {
                        Text("\(Int((item.progressFraction * 100).rounded()))%")
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.brass)
                            .monospacedDigit()
                        Text("\(item.watchedEpisodeCount)/\(total)")
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText)
                            .monospacedDigit()
                    }
                    if item.missedAiredCount > 0 {
                        Text("·")
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText.opacity(0.5))
                        Text("\(item.missedAiredCount) behind")
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.45))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
        }
        .contentShape(Rectangle())
    }

    private func platePrimary(_ item: PlaybillReelWatchingItem) -> String {
        if let next = item.nextEpisodeLabel {
            return item.missedAiredCount == 0 ? "Resume \(next)" : "Next \(next)"
        }
        if item.status == .waiting { return "Waiting for more episodes" }
        return item.status.label
    }

    // MARK: - Empty / shared chrome

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinemaSectionTitle("My Reel", systemImage: "film.stack")
            Label(
                "Finish a title, mark episodes, or import history. My Reel is computed on Backlot.",
                systemImage: "film.stack"
            )
            .font(KinemaType.label)
            .foregroundStyle(KinemaTheme.secondaryText)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
            }
        }
    }

    private var dataToolsSection: some View {
        DisclosureGroup(isExpanded: $showDataTools) {
            PlaybillDataSection()
                .padding(.top, 12)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive.fill.badge.plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(KinemaTheme.brass.opacity(0.75))
                Text("Data & imports")
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }
        }
        .tint(KinemaTheme.brass)
    }

    private func sectionHeader<Trailing: View>(
        _ title: String,
        systemImage: String,
        subtitle: String,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                KinemaSectionTitle(title, systemImage: systemImage)
                Spacer(minLength: 8)
                trailing()
            }
            Text(subtitle)
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)
        }
    }

    private func reelStatCard<Content: View>(
        spacing: CGFloat = 10,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            content()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
        }
    }

    private func metricTile(_ value: String, _ label: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(KinemaType.title)
                .foregroundStyle(accent ? KinemaTheme.accent : KinemaTheme.paper)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(KinemaType.micro)
                .foregroundStyle(KinemaTheme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
        }
    }

    private func weekdayName(_ weekday: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        let symbols = formatter.weekdaySymbols ?? []
        let index = weekday - 1
        guard symbols.indices.contains(index) else { return "certain days" }
        return symbols[index]
    }

    private func reloadOverview(forceNetwork: Bool = false) async {
        isLoadingOverview = true
        defer { isLoadingOverview = false }
        do {
            let (value, source) = try await BacklotReelClient.loadOverview(forceNetwork: forceNetwork)
            overview = value
            overviewSource = source
            loadError = nil
        } catch {
            if !hasLibrary { loadError = error.localizedDescription }
        }
    }

    private func reloadPeriod(forceNetwork: Bool = false) async {
        isLoadingPeriod = true
        defer { isLoadingPeriod = false }
        do {
            let (value, source) = try await BacklotReelClient.loadPeriod(range: range, forceNetwork: forceNetwork)
            period = value
            periodSource = source
        } catch {
            // Keep showing cached period; overview errors are the primary empty-state signal.
        }
    }
}

private struct HeatmapWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct PlaybillStatsSection: View {
    var body: some View {
        PlaybillReelView()
    }
}
