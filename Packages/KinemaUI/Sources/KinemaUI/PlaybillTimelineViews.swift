import SwiftUI
import KinemaCore
import KinemaMedia
import KinemaPlaybill
#if os(iOS)
import UIKit
#endif

// MARK: - The programme

/// Renders Kinema-ordered Up Next sections. No client-side re-sort.
struct PlaybillProgrammeTimeline: View {
    let sections: [PlaybillProgrammeSection]
    @Bindable var viewModel: PlayerViewModel
    var onMarked: () -> Void

    private var isAllEmpty: Bool { sections.allSatisfy(\.items.isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if isAllEmpty {
                emptyState
            } else {
                ForEach(sections) { section in
                    bucket(section)
                }
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.84), value: sections.map(\.id))
        .animation(.spring(response: 0.42, dampingFraction: 0.84), value: sections.flatMap(\.items).map(\.cardIdentity))
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinemaSectionTitle("Up next", systemImage: "play.square.stack")
            Label(
                "You’re caught up on aired episodes.",
                systemImage: "checkmark.circle"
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

    private func bucket(_ section: PlaybillProgrammeSection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    KinemaSectionTitle(section.title, systemImage: icon(for: section.id))
                    Spacer(minLength: 8)
                    let newerCount = section.items.filter {
                        PlaybillShowProgress.isNewlyAired($0.nextEpisode.episodeAirDate)
                    }.count
                    if newerCount > 0 {
                        Text("\(newerCount) new")
                            .font(KinemaType.microBold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(KinemaTheme.accent, in: Capsule())
                    }
                    Text("\(section.items.count)")
                        .font(KinemaType.metadataStrong)
                        .foregroundStyle(KinemaTheme.brass)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
                        .contentTransition(.numericText())
                }
                if let subtitle = section.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                }
            }

            VStack(spacing: 8) {
                ForEach(section.items, id: \.cardIdentity) { item in
                    PlaybillUpNextShowCard(
                        feed: item.asShowFeed,
                        episode: item.nextEpisode,
                        viewModel: viewModel,
                        daysSinceLastWatch: item.daysSinceLastWatch,
                        staleNudge: item.staleNudge,
                        onMarked: onMarked
                    )
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .move(edge: .bottom)).combined(with: .scale(scale: 0.98)),
                            removal: .opacity.combined(with: .move(edge: .trailing)).combined(with: .scale(scale: 0.96))
                        )
                    )
                }
            }
        }
    }

    private func icon(for sectionID: String) -> String {
        switch sectionID {
        case "upNext": return "play.square.stack"
        case "catchUp": return "arrow.uturn.backward"
        case "readyToStart": return "sparkles"
        default: return "play.square.stack"
        }
    }
}

private extension PlaybillProgrammeItem {
    /// Identity changes when the show advances to its next episode, so the row
    /// animates as a replacement and fresh card state is created.
    var cardIdentity: String { "\(id)|\(nextEpisode.id)" }
}

struct PlaybillUpNextShowCard: View {
    let feed: PlaybillShowFeed
    let episode: CatalogEntry
    @Bindable var viewModel: PlayerViewModel
    var daysSinceLastWatch: Int? = nil
    var staleNudge: Bool? = nil
    var onMarked: () -> Void

    @State private var isStamping = false

    private var staleDays: Int? {
        guard let days = daysSinceLastWatch, days > 0 else { return nil }
        if staleNudge == true || days >= 14 { return days }
        return nil
    }

    /// Prefer the episode still only — never flip between poster/backdrop aspect.
    private var stillPath: String? {
        episode.posterPath ?? episode.backdropPath ?? feed.show.backdropPath ?? feed.show.posterPath
    }

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink(value: PlaybillRoute.show(feed.show)) {
                HStack(spacing: 12) {
                    PlaybillPosterThumb(
                        path: stillPath,
                        kind: .episode,
                        aspectOverride: 16 / 9
                    )
                    .frame(width: 84, height: 47)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .id(episode.id + "|" + (stillPath ?? ""))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(feed.show.title)
                            .font(KinemaType.microStrong)
                            .foregroundStyle(KinemaTheme.secondaryText)
                            .lineLimit(1)

                        Text(episodeCode)
                            .font(KinemaType.labelStrong)
                            .foregroundStyle(KinemaTheme.paper)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            if PlaybillShowProgress.isNewlyAired(episode.episodeAirDate) {
                                Text("NEW")
                                    .font(KinemaType.microBold)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(KinemaTheme.accent, in: Capsule())
                            }
                            if let name = episode.subtitle, !name.isEmpty, name != episodeCode {
                                Text(name)
                                    .font(KinemaType.micro)
                                    .foregroundStyle(KinemaTheme.secondaryText)
                                    .lineLimit(1)
                            }
                            if feed.missedCount > 1 {
                                Text("+\(feed.missedCount - 1)")
                                    .font(KinemaType.microStrong)
                                    .foregroundStyle(KinemaTheme.brass)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(KinemaTheme.brass.opacity(0.14), in: Capsule())
                            }
                            if let days = staleDays {
                                Text(staleLabel(for: days))
                                    .font(KinemaType.micro)
                                    .foregroundStyle(KinemaTheme.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if PlaybillLibraryResolver.hasLinkedMedia(for: episode.id) {
                PlaybillTimelineIconButton(
                    systemName: "play.fill",
                    tint: KinemaTheme.accent,
                    accessibilityLabel: KinemaCopy.playbillPlayInKinema
                ) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                        playShowEntry(episode, viewModel: viewModel)
                    }
                }
            }

            PlaybillTimelineIconButton(
                systemName: isStamping ? "checkmark.circle.fill" : "checkmark",
                tint: KinemaTheme.brass,
                accessibilityLabel: KinemaCopy.playbillStampWatched,
                isDisabled: isStamping
            ) {
                stamp()
            }
            .scaleEffect(isStamping ? 1.12 : 1)
            .animation(.spring(response: 0.32, dampingFraction: 0.7), value: isStamping)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
        }
        .opacity(isStamping ? 0.55 : 1)
        .offset(x: isStamping ? 12 : 0)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: isStamping)
        .onChange(of: episode.id) { _, _ in
            isStamping = false
        }
    }

    private var episodeCode: String {
        if let season = episode.seasonNumber, let number = episode.episodeNumber {
            return String(format: "S%02dE%02d", season, number)
        }
        return "Episode"
    }

    private func staleLabel(for days: Int) -> String {
        if days >= 365 { return "Haven’t watched in \(days / 365)y" }
        if days >= 60 { return "Haven’t watched in \(days / 30)mo" }
        return "Haven’t watched in \(days)d"
    }

    private func stamp() {
        guard let season = episode.seasonNumber, let number = episode.episodeNumber else { return }
        guard PlaybillShowProgress.episodeAvailability(for: episode, in: feed.show.id).canMarkWatched else { return }
        guard !isStamping else { return }
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
        withAnimation(.spring(response: 0.36, dampingFraction: 0.8)) {
            isStamping = true
        }
        _ = PlaybillStore.upsertCatalog(episode)
        let marked = PlaybillShowProgress.markEpisodeWatched(
            showTargetID: feed.show.id,
            season: season,
            episode: number,
            includePriorUnwatched: false
        )
        guard marked else {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                isStamping = false
            }
            return
        }
        // Local Playbill facts already changed synchronously — let the timeline
        // replace this card with the next episode immediately.
        onMarked()
        Task { @MainActor in
            // Safety net for cards that stay in place (e.g. no next episode yet).
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled, isStamping else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                isStamping = false
            }
        }
        // Tracking reconciliation can hit TMDB; never block the visual update.
        Task {
            _ = await PlaybillShowProgress.reconcileTrackingState(for: feed.show.id, allowNetwork: true)
        }
    }
}


// MARK: - Per-show cinema reel


struct PlaybillShowFeedCard: View {
    @Bindable var viewModel: PlayerViewModel
    let sourceFeed: PlaybillShowFeed
    @State private var feed: PlaybillShowFeed
    @State private var catchUpRequest: PlaybillCatchUpRequest?
    let onOpenShow: () -> Void

    private var accent: Color { KinemaTheme.accent }

    init(sourceFeed: PlaybillShowFeed, viewModel: PlayerViewModel, onOpenShow: @escaping () -> Void) {
        self.sourceFeed = sourceFeed
        self._feed = State(initialValue: sourceFeed)
        self.viewModel = viewModel
        self.onOpenShow = onOpenShow
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            showHeader
            reelDivider
            episodeReel
            if feed.nextEpisode != nil {
                reelDivider
                activeSlot
            } else if !feed.hasEpisodeMetadata || feed.recentWatched.isEmpty {
                emptyReelHint
            }
        }
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.72), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        .onChange(of: sourceFeed) { _, newFeed in
            feed = newFeed
        }
        .confirmationDialog(
            KinemaCopy.playbillCatchUpTitle,
            isPresented: Binding(
                get: { catchUpRequest != nil },
                set: { if !$0 { catchUpRequest = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(KinemaCopy.playbillCatchUpMarkAll) {
                if let request = catchUpRequest {
                    commitStamp(request.episode, includePrior: true, priorCount: request.priorCount)
                }
                catchUpRequest = nil
            }
            Button(KinemaCopy.playbillCatchUpJustOne) {
                if let request = catchUpRequest {
                    commitStamp(request.episode, includePrior: false, priorCount: request.priorCount)
                }
                catchUpRequest = nil
            }
            Button(KinemaCopy.cancel, role: .cancel) {
                catchUpRequest = nil
            }
        } message: {
            if let request = catchUpRequest {
                Text(KinemaCopy.playbillCatchUpMessage(count: request.priorCount))
            }
        }
    }

    private var showHeader: some View {
        Button(action: onOpenShow) {
            HStack(spacing: 14) {
                PlaybillPosterThumb(path: feed.show.posterPath, kind: .tvShow)
                    .frame(width: 40, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(feed.show.title)
                        .font(KinemaType.cardTitle)
                        .foregroundStyle(KinemaTheme.paper)
                        .lineLimit(1)
                    if feed.missedCount > 0 {
                        Text("\(feed.missedCount) episodes since last visit")
                            .font(KinemaType.metadata)
                            .foregroundStyle(KinemaTheme.brass)
                    } else {
                        Text("On your programme")
                            .font(KinemaType.metadata)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var reelDivider: some View {
        Rectangle()
            .fill(KinemaTheme.hairline.opacity(0.55))
            .frame(height: 0.6)
            .padding(.horizontal, 16)
    }

    private var episodeReel: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(displayedHistory) { episode in
                    watchedEpisodeRow(episode)
                }
            }
        }
        .frame(maxHeight: feed.recentWatched.isEmpty ? 0 : min(CGFloat(feed.recentWatched.count) * 36 + 6, 160))
        .clipped()
        .animation(.easeOut(duration: 0.22), value: feed.recentWatched.map(\.id))
    }

    private var displayedHistory: [PlaybillFeedEpisode] {
        Array(feed.recentWatched.reversed())
    }

    private func watchedEpisodeRow(_ episode: PlaybillFeedEpisode) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "ticket.fill")
                .font(.system(size: 11))
                .foregroundStyle(KinemaTheme.brass.opacity(0.55))
                .rotationEffect(.degrees(-18))

            Text(episodeCode(episode.entry))
                .font(KinemaType.metadataStrong)
                .foregroundStyle(KinemaTheme.secondaryText)

            if let name = episode.entry.subtitle, !name.isEmpty {
                Text(name)
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText.opacity(0.75))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Text(episode.watchedAt, style: .date)
                .font(KinemaType.micro)
                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.6))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .opacity(0.48)
    }

    @ViewBuilder
    private var activeSlot: some View {
        if let next = feed.nextEpisode {
            activeEpisodeRow(next)
                .id(next.id)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private func activeEpisodeRow(_ episode: CatalogEntry) -> some View {
        let hasLocal = PlaybillLibraryResolver.hasLinkedMedia(for: episode.id)
        let availability = PlaybillShowProgress.episodeAvailability(for: episode, in: feed.show.id)
        let canMark = availability.canMarkWatched

        return HStack(alignment: .center, spacing: 12) {
            PlaybillPosterThumb(path: episode.posterPath, kind: .episode)
                .frame(width: 64, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(KinemaTheme.brass.opacity(0.35), lineWidth: 0.8)
                }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("UP NEXT")
                        .font(KinemaType.eyebrow)
                        .tracking(1.4)
                        .foregroundStyle(KinemaTheme.brass)
                    if PlaybillShowProgress.isNewlyAired(episode.episodeAirDate) {
                        Text("NEW")
                            .font(KinemaType.microBold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(KinemaTheme.accent, in: Capsule())
                    }
                }
                Text(episodeCode(episode))
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)
                if let name = episode.subtitle, !name.isEmpty {
                    Text(name)
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .lineLimit(1)
                }
                if case .upcoming(let date) = availability {
                    Text("Airs \(date.formatted(date: .abbreviated, time: .omitted))")
                        .font(KinemaType.microStrong)
                        .foregroundStyle(KinemaTheme.brass)
                } else if availability == .unscheduled {
                    Text("Announced · air date TBA")
                        .font(KinemaType.microStrong)
                        .foregroundStyle(KinemaTheme.secondaryText)
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                if hasLocal {
                    PlaybillTimelineIconButton(
                        systemName: "play.fill",
                        tint: accent,
                        accessibilityLabel: KinemaCopy.playbillPlayInKinema
                    ) {
                        playShowEntry(episode, viewModel: viewModel)
                    }
                }

                PlaybillTimelineIconButton(
                    systemName: canMark ? "checkmark" : "calendar.badge.clock",
                    tint: KinemaTheme.brass,
                    accessibilityLabel: canMark ? KinemaCopy.playbillStampWatched : "Episode has not aired yet",
                    isDisabled: !canMark
                ) {
                    requestStamp(episode)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        #if os(iOS)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button { requestStamp(episode) } label: {
                Label(KinemaCopy.playbillStampWatched, systemImage: "checkmark")
            }
            .tint(KinemaTheme.brass)
            .disabled(!canMark)
        }
        #endif
    }

    private var emptyReelHint: some View {
        Label(
            feed.hasEpisodeMetadata ? "Start the series to fill your reel." : "Episode data is not saved yet. Connect once to prepare this series for offline use.",
            systemImage: feed.hasEpisodeMetadata ? "play.circle" : "wifi.slash"
        )
        .font(KinemaType.metadata)
        .foregroundStyle(KinemaTheme.secondaryText)
        .padding(14)
    }

    private func requestStamp(_ episode: CatalogEntry) {
        guard let season = episode.seasonNumber,
              let episodeNumber = episode.episodeNumber else { return }
        guard PlaybillShowProgress.episodeAvailability(for: episode, in: feed.show.id).canMarkWatched else { return }

        let prior = PlaybillShowProgress.priorUnwatchedEpisodes(
            for: feed.show.id,
            upToSeason: season,
            upToEpisode: episodeNumber
        )
        if prior.isEmpty {
            commitStamp(episode, includePrior: false, priorCount: 0)
        } else {
            catchUpRequest = PlaybillCatchUpRequest(episode: episode, priorCount: prior.count)
        }
    }

    private func commitStamp(_ episode: CatalogEntry, includePrior: Bool, priorCount: Int) {
        guard let season = episode.seasonNumber,
              let episodeNumber = episode.episodeNumber else { return }
        guard PlaybillShowProgress.episodeAvailability(for: episode, in: feed.show.id).canMarkWatched else { return }

        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif

        _ = PlaybillStore.upsertCatalog(episode)

        let priorRefs = includePrior
            ? PlaybillShowProgress.priorUnwatchedEpisodes(
                for: feed.show.id,
                upToSeason: season,
                upToEpisode: episodeNumber
            )
            : []

        var watched = PlaybillShowProgress.watchedEpisodeIDs(for: feed.show.id)
        for ref in priorRefs { watched.insert(ref.episodeID) }
        watched.insert(episode.id)

        let stampedCount = max(1, includePrior ? priorCount + 1 : 1)
        let instantNext = PlaybillShowProgress.peekNextEpisode(for: feed.show.id, watched: watched)
        if let instantNext {
            _ = PlaybillStore.upsertCatalog(instantNext)
        }

        let stamped = PlaybillFeedEpisode(entry: episode, watchedAt: Date())
        withAnimation(.easeOut(duration: 0.22)) {
            feed = PlaybillShowFeed(
                show: feed.show,
                recentWatched: [stamped] + feed.recentWatched,
                nextEpisode: instantNext,
                missedCount: max(0, feed.missedCount - stampedCount),
                hasEpisodeMetadata: feed.hasEpisodeMetadata
            )
        }

        Task(priority: .utility) {
            _ = PlaybillShowProgress.markEpisodeWatched(
                showTargetID: feed.show.id,
                season: season,
                episode: episodeNumber,
                includePriorUnwatched: includePrior
            )
        }
    }

    private func episodeCode(_ entry: CatalogEntry) -> String {
        if let s = entry.seasonNumber, let e = entry.episodeNumber {
            return String(format: "S%02dE%02d", s, e)
        }
        return entry.displayTitle
    }
}

private struct PlaybillCatchUpRequest: Identifiable {
    let id = UUID()
    let episode: CatalogEntry
    let priorCount: Int
}

struct PlaybillTimelineIconButton: View {
    let systemName: String
    let tint: Color
    let accessibilityLabel: String
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.14), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1)
        .accessibilityLabel(accessibilityLabel)
        #if os(macOS)
        .help(accessibilityLabel)
        #endif
    }
}

struct PlaybillTimelineSimpleRow: View {
    let row: PlaybillTimelineRow
    let accent: Color
    var isWatched: Bool = false
    let onTap: () -> Void
    let onPlay: (() -> Void)?

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                PlaybillPosterThumb(
                    path: row.entry.posterPath,
                    kind: row.entry.kind,
                    aspectOverride: row.entry.kind == .episode ? 16 / 9 : PlaybillPosterLayout.posterAspect
                )
                    .frame(width: row.entry.kind == .episode ? 64 : 42, height: row.entry.kind == .episode ? 38 : 63)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .opacity(isWatched ? 0.5 : 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(row.entry.displayTitle)
                        .font(KinemaType.posterTitle)
                        .foregroundStyle(KinemaTheme.paper.opacity(isWatched ? 0.55 : 1))
                        .lineLimit(2)
                    Text(row.subtitle)
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText.opacity(isWatched ? 0.5 : 0.85))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if let onPlay, PlaybillLibraryResolver.hasLinkedMedia(for: row.entry.id) {
                    PlaybillTimelineIconButton(
                        systemName: "play.fill",
                        tint: accent,
                        accessibilityLabel: KinemaCopy.playbillPlayInKinema,
                        action: onPlay
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        .buttonStyle(.plain)
        .opacity(isWatched ? 0.52 : 1)
    }
}

// MARK: - On the air (dedicated tab)

/// Upcoming air calendar only — already-aired episodes belong in Up next.
struct PlaybillOnTheAirTab: View {
    @State private var days: [PlaybillScheduleDay]
    @State private var isWarming = false
    @State private var manualRefreshError: String?
    @State private var connectivity = PlaybillConnectivity.shared
    @State private var playbillToken: UUID?
    @State private var syncTask: Task<Void, Never>?

    @MainActor
    init() {
        _days = State(
            initialValue: PlaybillScheduleBuilder.snapshot(horizonDays: 30, lookbackDays: 0)
        )
    }

    private var calendar: Calendar { .current }

    private var upcomingDays: [PlaybillScheduleDay] {
        let today = calendar.startOfDay(for: Date())
        return days.compactMap { day in
            let future = day.items.filter { calendar.startOfDay(for: $0.airDate) > today }
            guard !future.isEmpty else { return nil }
            return PlaybillScheduleDay(date: day.date, title: day.title, items: future)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                header

                if let manualRefreshError {
                    airNotice(manualRefreshError)
                }

                if isWarming && upcomingDays.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Refreshing air dates…")
                            .font(KinemaType.metadata)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .leading)
                } else if upcomingDays.isEmpty {
                    if !connectivity.isOnline {
                        emptyCard("Offline · Air dates will refresh when you’re back online.")
                    } else {
                        emptyCard("Nothing scheduled ahead. When a new episode drops, it’ll show up in Up next.")
                    }
                } else {
                    ForEach(upcomingDays) { day in
                        daySection(day)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 16)
            .padding(.bottom, 44)
        }
        .scrollContentBackground(.hidden)
        .scrollIndicators(.automatic)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .refreshable { await refresh(forceNetwork: true, userInitiated: true) }
        .task { await refresh(forceNetwork: false) }
        .onAppear {
            playbillToken = EventBus.shared.subscribe { event in
                switch event {
                case .playbillUpdated, .playbillSynced:
                    PlaybillScheduleBuilder.invalidate()
                    reloadDebounced()
                default:
                    break
                }
            }
        }
        .onDisappear {
            syncTask?.cancel()
            if let playbillToken { EventBus.shared.unsubscribe(playbillToken) }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                KinemaSectionTitle("On the air", systemImage: "calendar")
                Spacer()
                if isWarming {
                    ProgressView().controlSize(.mini)
                }
            }
            Text("Future air dates for series you follow. Aired episodes land in Up next.")
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)
        }
    }

    private func daySection(_ day: PlaybillScheduleDay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(day.title.uppercased())
                .font(KinemaType.microBold)
                .tracking(1.0)
                .foregroundStyle(KinemaTheme.brass)

            VStack(spacing: 8) {
                ForEach(day.items) { item in
                    PlaybillAirEpisodeCard(item: item)
                }
            }
        }
    }

    private func airNotice(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
            .font(KinemaType.metadata)
            .foregroundStyle(KinemaTheme.secondaryText)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(KinemaTheme.brass.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(KinemaTheme.brass.opacity(0.24), lineWidth: 0.6)
            }
    }

    private func emptyCard(_ message: String) -> some View {
        Text(message)
            .font(KinemaType.metadata)
            .foregroundStyle(KinemaTheme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
            }
    }

    private func refresh(forceNetwork: Bool, userInitiated: Bool = false) async {
        if days.isEmpty {
            // Synchronous cache/local paint on first frame — no spinner on tab switch.
            days = PlaybillScheduleBuilder.snapshot(horizonDays: 30, lookbackDays: 0)
        }
        let shouldRefresh = forceNetwork || PlaybillScheduleBuilder.needsRefresh(
            horizonDays: 30,
            lookbackDays: 0
        )
        guard shouldRefresh, forceNetwork || connectivity.isOnline else {
            isWarming = false
            return
        }
        isWarming = days.isEmpty
        let (loaded, source) = await PlaybillScheduleBuilder.load(
            horizonDays: 30,
            lookbackDays: 0,
            forceNetwork: forceNetwork
        )
        guard !Task.isCancelled else {
            isWarming = false
            return
        }
        if userInitiated {
            manualRefreshError = source == .network
                ? nil
                : "Couldn’t refresh air dates. Showing saved schedule."
        } else if source == .network {
            manualRefreshError = nil
        }
        days = loaded
        isWarming = false
        if source == .network {
            await PlaybillAirAlertScheduler.refresh()
            await PlaybillWidgetSnapshotPublisher.publish()
        }
    }

    private func reloadDebounced() {
        syncTask?.cancel()
        syncTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await refresh(forceNetwork: false)
        }
    }
}

/// Scroll-safe press feedback — never attach DragGesture to rows inside ScrollView.
struct PlaybillCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: configuration.isPressed)
    }
}

struct PlaybillAirEpisodeCard: View {
    let item: PlaybillScheduleItem

    private var calendar: Calendar { .current }

    private var stillPath: String? {
        item.episode.posterPath ?? item.episode.backdropPath ?? item.show.backdropPath ?? item.show.posterPath
    }

    private var usesEpisodeStill: Bool {
        item.episode.posterPath != nil || item.episode.backdropPath != nil || item.show.backdropPath != nil
    }

    var body: some View {
        NavigationLink(value: PlaybillRoute.show(item.show)) {
            HStack(spacing: 12) {
                PlaybillPosterThumb(
                    path: stillPath,
                    kind: usesEpisodeStill ? .episode : .tvShow,
                    aspectOverride: usesEpisodeStill ? 16 / 9 : PlaybillPosterLayout.posterAspect
                )
                .frame(
                    width: usesEpisodeStill ? 84 : 40,
                    height: usesEpisodeStill ? 47 : 60
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.show.title)
                        .font(KinemaType.microStrong)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .lineLimit(1)

                    if let code = item.episodeCode {
                        Text(code)
                            .font(KinemaType.labelStrong)
                            .foregroundStyle(KinemaTheme.paper)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        if let name = item.episode.subtitle, !name.isEmpty {
                            Text(name)
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText)
                                .lineLimit(1)
                        }
                        Text(airsLabel)
                            .font(KinemaType.microStrong)
                            .foregroundStyle(KinemaTheme.brass)
                            .lineLimit(1)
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
        .buttonStyle(PlaybillCardPressStyle())
    }

    private var airsLabel: String {
        if calendar.isDateInTomorrow(item.airDate) { return "Airs tomorrow" }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE"
        return "Airs \(formatter.string(from: item.airDate))"
    }
}


// MARK: - Recently watched

/// Past watches under Up next — day groups, separate episode cards (TVTime-style history).
struct PlaybillRecentlyWatchedSection: View {
    let days: [PlaybillTimelineSection]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                KinemaSectionTitle("Recently watched", systemImage: "clock.arrow.circlepath")
                Text("Your latest check-ins — newest first.")
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }

            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                VStack(alignment: .leading, spacing: 8) {
                    Text(day.title.uppercased())
                        .font(KinemaType.microBold)
                        .tracking(1.0)
                        .foregroundStyle(KinemaTheme.brass.opacity(0.72))

                    VStack(spacing: 8) {
                        ForEach(day.items) { row in
                            PlaybillHistoryEpisodeCard(row: row)
                        }
                    }
                }
                // Recede further down the list so past feels quieter than Up next.
                .opacity(index == 0 ? 0.72 : max(0.48, 0.72 - Double(index) * 0.08))
            }
        }
    }
}

struct PlaybillHistoryEpisodeCard: View {
    let row: PlaybillTimelineRow

    private var stillPath: String? {
        row.entry.posterPath ?? row.entry.backdropPath ?? row.showEntry?.backdropPath ?? row.showEntry?.posterPath
    }

    private var usesLandscape: Bool {
        row.entry.kind == .episode
    }

    var body: some View {
        NavigationLink(value: PlaybillRoute.title(row.entry, row.activityID)) {
            HStack(spacing: 12) {
                PlaybillPosterThumb(
                    path: stillPath,
                    kind: row.entry.kind,
                    aspectOverride: usesLandscape ? 16 / 9 : PlaybillPosterLayout.posterAspect
                )
                .frame(
                    width: usesLandscape ? 84 : 40,
                    height: usesLandscape ? 47 : 60
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(0.85)
                .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 3) {
                    Text(row.showEntry?.title ?? row.entry.title)
                        .font(KinemaType.microStrong)
                        .foregroundStyle(KinemaTheme.secondaryText.opacity(0.9))
                        .lineLimit(1)

                    Text(primaryLine)
                        .font(KinemaType.labelStrong)
                        .foregroundStyle(KinemaTheme.paper.opacity(0.82))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(row.subtitle)
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText.opacity(0.85))
                            .lineLimit(1)
                        if let date = row.date {
                            Text("·")
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.4))
                            Text(date, style: .relative)
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(KinemaTheme.secondaryText.opacity(0.32))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(KinemaTheme.cardBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(KinemaTheme.hairline.opacity(0.4), lineWidth: 0.6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PlaybillCardPressStyle())
    }

    private var primaryLine: String {
        if row.entry.kind == .episode,
           let season = row.entry.seasonNumber,
           let episode = row.entry.episodeNumber {
            return String(format: "S%02dE%02d", season, episode)
        }
        return row.entry.title
    }
}

@MainActor
func playShowEntry(_ entry: CatalogEntry, viewModel: PlayerViewModel) {
    guard let media = PlaybillLibraryResolver.preferredPlayMedia(for: entry.id) else {
        viewModel.showOSD(KinemaCopy.playbillNoLocalFile)
        return
    }
    guard !viewModel.isOpeningMedia else { return }
    MediaWatchCoordinator.applyPlaybillProgress(to: media.url, targetID: entry.id)
    let selected = MediaItem(url: media.url, title: media.title)
    Task {
        await viewModel.openItems([selected], startingAt: selected, audioOnly: false)
    }
}

extension PlaybillTimelineSection {
    func removingItem(id: String) -> PlaybillTimelineSection? {
        let filtered = items.filter { $0.id != id }
        guard filtered.count != items.count else { return self }
        guard !filtered.isEmpty else { return nil }
        return PlaybillTimelineSection(
            id: self.id,
            title: title,
            subtitle: subtitle,
            kind: kind,
            items: filtered
        )
    }
}
