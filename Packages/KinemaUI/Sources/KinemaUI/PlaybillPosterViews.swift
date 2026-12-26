import SwiftUI
import KinemaCore
import KinemaMedia
import KinemaPlaybill
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

struct PlaybillPosterCard: View {
    let entry: CatalogEntry
    let accent: Color
    var badge: String?
    var repeatCount: Int = 0
    var progress: TitlePlaybackProgress?

    private let posterCornerRadius: CGFloat = 9
    private var mediaLabel: String {
        switch entry.kind {
        case .movie: return "Film"
        case .tvShow: return "Series"
        case .episode: return "Episode"
        }
    }

    private var effectiveRepeatCount: Int {
        if repeatCount > 1 {
            return repeatCount
        }
        if entry.kind == .episode,
           let showTargetID = entry.parentShowID,
           let season = entry.seasonNumber,
           let episode = entry.episodeNumber {
            return PlaybillStore.episodeRepeatWatchCount(
                showTargetID: showTargetID,
                season: season,
                episode: episode
            )
        }
        return PlaybillStore.repeatWatchCount(for: entry.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            PlaybillPosterThumb(
                path: entry.posterPath ?? entry.backdropPath,
                kind: entry.kind,
                aspectOverride: PlaybillPosterLayout.posterAspect
            )
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: posterCornerRadius, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Text(badge.uppercased())
                            .font(KinemaType.microBold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(accent.opacity(0.92), in: Capsule())
                            .padding(8)
                    }
                }
                .overlay {
                    if let progress, progress.hasPartialResume {
                        progressStrip(progress.fraction)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if effectiveRepeatCount > 1 {
                        PlaybillRepeatBadge(count: effectiveRepeatCount, scale: .poster)
                            .padding(8)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: posterCornerRadius, style: .continuous)
                        .strokeBorder(KinemaTheme.hairline.opacity(0.84), lineWidth: 0.6)
                }
                .shadow(color: .black.opacity(0.30), radius: 12, y: 7)

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.displayTitle)
                    .font(KinemaType.posterTitle)
                    .foregroundStyle(KinemaTheme.paper)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                if let progress, progress.hasPartialResume {
                    Text("Resume \(formatTime(progress.position))")
                        .font(KinemaType.metadataMedium)
                        .foregroundStyle(accent)
                        .lineLimit(1)
                } else if let year = entry.year {
                    Text(metaText(year: year))
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .lineLimit(1)
                } else if !entry.genres.isEmpty {
                    Text(entry.genres.prefix(2).joined(separator: " · "))
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .lineLimit(1)
                } else {
                    Text(mediaLabel)
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metaText(year: Int) -> String {
        var parts = ["\(mediaLabel) · \(year)"]
        if let rating = entry.voteAverage, rating > 0 {
            parts.append(String(format: "★ %.1f", rating))
        }
        return parts.joined(separator: " · ")
    }

    private func progressStrip(_ fraction: Double) -> some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                ZStack(alignment: .leading) {
                    Rectangle().fill(.black.opacity(0.35))
                    Rectangle()
                        .fill(accent.opacity(0.92))
                        .frame(width: max(geo.size.width * fraction, fraction > 0 ? 4 : 0))
                }
                .frame(height: 4)
            }
        }
        .allowsHitTesting(false)
    }
}

struct PlaybillRepeatBadge: View {
    enum Scale {
        case poster
        case row
        case chip
    }

    let count: Int
    var scale: Scale = .chip

    private var font: Font {
        switch scale {
        case .poster: .system(size: 13, weight: .black, design: .rounded)
        case .row: .system(size: 11, weight: .heavy, design: .rounded)
        case .chip: .system(size: 10, weight: .heavy, design: .rounded)
        }
    }

    private var padding: (horizontal: CGFloat, vertical: CGFloat) {
        switch scale {
        case .poster: (9, 5)
        case .row: (7, 4)
        case .chip: (7, 3)
        }
    }

    var body: some View {
        Text("\(count)x")
            .font(font)
            .monospacedDigit()
            .foregroundStyle(KinemaTheme.auditorium)
            .padding(.horizontal, padding.horizontal)
            .padding(.vertical, padding.vertical)
            .background {
                Capsule()
                    .fill(LinearGradient(
                        colors: [KinemaTheme.brass, KinemaTheme.accent],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
            }
            .overlay {
                Capsule()
                    .strokeBorder(.white.opacity(0.32), lineWidth: 0.7)
            }
            .shadow(color: KinemaTheme.brass.opacity(0.28), radius: 8, y: 3)
            .accessibilityLabel("Watched \(count) times")
    }
}

struct PlaybillPosterThumb: View {
    let path: String?
    let kind: PlaybillMediaKind
    var aspectOverride: CGFloat? = nil

    @State private var image: PlatformImage?

    private var aspect: CGFloat {
        aspectOverride ?? (kind == .episode ? 16 / 9 : PlaybillPosterLayout.posterAspect)
    }

    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                ZStack {
                    placeholder
                    if let image {
                        #if canImport(AppKit)
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                        #else
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                        #endif
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .task(id: path) {
                await loadImage()
            }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [KinemaTheme.velvet.opacity(0.5), KinemaTheme.auditorium.opacity(0.9)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: kind == .movie ? "film" : "tv")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(KinemaTheme.brass.opacity(0.8))
        }
    }

    private func loadImage() async {
        guard let url = TMDBClient.posterURL(path: path) else {
            image = nil
            return
        }
        do {
            let data = try await PlaybillArtworkCache.shared.data(for: url)
            guard !Task.isCancelled else { return }
            #if canImport(AppKit)
            image = NSImage(data: data)
            #else
            image = UIImage(data: data)
            #endif
        } catch {
            image = nil
        }
    }
}

enum PlaybillPosterLayout {
    static let posterAspect: CGFloat = 2 / 3

    static func posterColumns(horizontalSizeClass: UserInterfaceSizeClass?) -> [GridItem] {
        let minimum: CGFloat
        let maximum: CGFloat
        let spacing: CGFloat

        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad {
            minimum = 150
            maximum = 190
            spacing = 18
        } else if horizontalSizeClass == .regular {
            minimum = 140
            maximum = 176
            spacing = 16
        } else {
            minimum = 112
            maximum = 148
            spacing = 14
        }
        #elseif os(macOS)
        minimum = 138
        maximum = 178
        spacing = 18
        #else
        minimum = 138
        maximum = 178
        spacing = 18
        #endif

        return [GridItem(.adaptive(minimum: minimum, maximum: maximum), spacing: spacing, alignment: .top)]
    }

    static func gridSpacing(horizontalSizeClass: UserInterfaceSizeClass?) -> CGFloat {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad { return 20 }
        #endif
        return horizontalSizeClass == .regular ? 18 : 16
    }
}

struct PlaybillMoreLikeSubject: Identifiable, Sendable {
    let targetID: String
    let tmdbID: Int
    let kind: PlaybillMediaKind
    let title: String

    var id: String { targetID }
}

struct PlaybillTitleFeedbackBlock: View {
    let targetID: String
    let tmdbID: Int
    let kind: PlaybillMediaKind
    let title: String
    @Bindable var viewModel: PlayerViewModel

    @State private var rating: Int?
    @State private var moreLikeThis = false
    @State private var errorMessage: String?
    @State private var showMoreLikeSheet = false
    @State private var moreLikeSubject: PlaybillMoreLikeSubject?

    private var filledStars: Int {
        guard let rating else { return 0 }
        return Int(ceil(Double(rating) / 2.0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinemaSectionTitle("Tune Discover", systemImage: "wand.and.stars")
            Text("Your rating is personal and separate from TMDB’s score. More like this shapes your recommendations.")
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)

            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Your rating")
                            .font(KinemaType.labelStrong)
                            .foregroundStyle(KinemaTheme.paper)
                        Text(rating.map { "\($0)/10 · personal" } ?? "Not rated yet")
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        ForEach(1...5, id: \.self) { star in
                            Button {
                                setRating(star)
                            } label: {
                                Image(systemName: star <= filledStars ? "star.fill" : "star")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(star <= filledStars ? KinemaTheme.brass : KinemaTheme.secondaryText.opacity(0.6))
                                    .frame(width: 30, height: 34)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Rate \(star) of 5")
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                }

                Button(action: requestMoreLikeThis) {
                    HStack(spacing: 12) {
                        Image(systemName: moreLikeThis ? "checkmark.seal.fill" : "sparkles")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(KinemaTheme.brass)
                            .frame(width: 36, height: 36)
                            .background(KinemaTheme.brass.opacity(0.14), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text("More like this")
                                .font(KinemaType.labelStrong)
                                .foregroundStyle(KinemaTheme.paper)
                            Text(moreLikeThis ? "Included in your Discover tuning" : "Ask Discover for similar titles")
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText)
                        }
                        Spacer(minLength: 0)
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

            if let errorMessage {
                Text(errorMessage)
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.accent)
            }
        }
        .task(id: targetID) {
            await loadFeedback()
        }
        .sheet(item: $moreLikeSubject) { subject in
            PlaybillMoreLikeThisSheet(subject: subject, viewModel: viewModel)
        }
    }

    private func loadFeedback() async {
        guard PlaybillPreferencesStore.isConfigured else { return }
        if let items = try? await TMDBClient.discoverFeedback(),
           let item = items.first(where: { $0.targetID == targetID }) {
            rating = item.rating
            moreLikeThis = item.moreLikeThis
        }
    }

    private func setRating(_ star: Int) {
        let candidate = star * 2
        let nextValue = candidate == rating ? nil : candidate
        let previous = rating
        rating = nextValue
        Task { @MainActor in
            do {
                _ = try await TMDBClient.updateDiscoverFeedback(
                    targetID: targetID,
                    tmdbID: tmdbID,
                    kind: kind,
                    title: title,
                    update: .rating(nextValue)
                )
                errorMessage = nil
                EventBus.shared.emit(.discoverFeedbackChanged)
            } catch {
                rating = previous
                errorMessage = error.localizedDescription
            }
        }
    }

    private func requestMoreLikeThis() {
        let previous = moreLikeThis
        moreLikeThis = true
        Task { @MainActor in
            do {
                _ = try await TMDBClient.updateDiscoverFeedback(
                    targetID: targetID,
                    tmdbID: tmdbID,
                    kind: kind,
                    title: title,
                    update: .moreLikeThis(true)
                )
                errorMessage = nil
                EventBus.shared.emit(.discoverFeedbackChanged)
                moreLikeSubject = PlaybillMoreLikeSubject(
                    targetID: targetID,
                    tmdbID: tmdbID,
                    kind: kind,
                    title: title
                )
            } catch {
                moreLikeThis = previous
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct PlaybillMoreLikeThisSheet: View {
    let subject: PlaybillMoreLikeSubject
    @Bindable var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var results: [PlaybillSearchResult] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                KinemaBackdrop()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if isLoading {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text("Finding similar titles…")
                                    .font(KinemaType.metadata)
                                    .foregroundStyle(KinemaTheme.secondaryText)
                            }
                            .padding(16)
                        } else if let errorMessage {
                            Text(errorMessage)
                                .font(KinemaType.metadata)
                                .foregroundStyle(KinemaTheme.accent)
                                .padding(16)
                        } else if results.isEmpty {
                            Text("No similar titles found right now.")
                                .font(KinemaType.metadata)
                                .foregroundStyle(KinemaTheme.secondaryText)
                                .padding(16)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(results) { result in
                                    resultRow(result)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 14)
                    .padding(.bottom, 34)
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("More like \(subject.title)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(for: PlaybillRoute.self) { route in
                destination(for: route)
            }
            .task { await load() }
        }
    }

    @ViewBuilder
    private func resultRow(_ result: PlaybillSearchResult) -> some View {
        let state = PlaybillStore.titleState(for: result)
        NavigationLink(value: route(for: result)) {
            PlaybillSearchRow(result: result, state: state)
        }
        .buttonStyle(.plain)
    }

    private func route(for result: PlaybillSearchResult) -> PlaybillRoute {
        let entry = PlaybillStore.entry(for: result.id) ?? CatalogEntry(
            id: result.id,
            kind: result.kind,
            tmdbID: result.tmdbID,
            title: result.title,
            subtitle: result.subtitle,
            year: result.year,
            overview: result.overview,
            posterPath: result.posterPath,
            voteAverage: result.voteAverage,
            voteCount: result.voteCount
        )
        return entry.kind == .tvShow ? .show(entry) : .title(entry, nil)
    }

    @ViewBuilder
    private func destination(for route: PlaybillRoute) -> some View {
        switch route {
        case let .show(show):
            PlaybillShowDetailView(show: show, viewModel: viewModel)
        case let .title(entry, activityID):
            PlaybillTitleDetailView(
                item: PlaybillDiaryItem(
                    activity: activityID.flatMap(PlaybillStore.activity(id:))
                        ?? WatchActivity(targetID: entry.id, source: .manual),
                    entry: entry
                ),
                viewModel: viewModel
            )
        case .list:
            EmptyView()
        }
    }

    private func load() async {
        do {
            results = try await TMDBClient.recommendations(
                kind: subject.kind,
                tmdbID: subject.tmdbID,
                limit: 12
            )
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

struct PlaybillTitleDetailView: View {
    let item: PlaybillDiaryItem
    @Bindable var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var history: [WatchActivity] = []
    @State private var editingActivity: WatchActivity?
    @State private var editedWatchedAt = Date()
    @State private var playbillToken: UUID?
    @State private var titleProgress: TitlePlaybackProgress?
    @State private var localMedia: [PlaybillLocalMedia] = []
    @State private var undoToast: PlaybillUndoToast?
    @State private var pendingActivityRemoval: WatchActivity?
    @State private var confirmsTitleRecordsRemoval = false
    @State private var isAddingWatchDate = false
    @State private var newWatchedAt = Date()
    @State private var addWatchedAt = Date()
    @State private var refreshedEntry: CatalogEntry?
    @State private var similarMovies: [PlaybillSearchResult] = []
    @State private var storeRevision = 0
    @State private var connectivity = PlaybillConnectivity.shared

    private var entry: CatalogEntry { refreshedEntry ?? item.entry }
    private var titleState: PlaybillTitleState {
        _ = storeRevision
        return PlaybillStore.titleState(
            targetID: entry.id,
            tmdbID: entry.tmdbID,
            kind: entry.kind
        )
    }

    private var hasLocalMedia: Bool { !localMedia.isEmpty }
    private var hasPartialProgress: Bool { titleProgress?.hasPartialResume == true }
    private var earliestWatchDate: Date { entry.episodeAirDate ?? .distantPast }
    private var usesEpisodeStill: Bool { entry.kind == .episode }
    private var headerPosterSize: CGSize {
        usesEpisodeStill
            ? CGSize(width: 84, height: 47)
            : CGSize(width: 40, height: 60)
    }
    private var repeatCount: Int {
        if entry.kind == .episode,
           let showTargetID = entry.parentShowID,
           let season = entry.seasonNumber,
           let episode = entry.episodeNumber {
            return PlaybillStore.episodeRepeatWatchCount(
                showTargetID: showTargetID,
                season: season,
                episode: episode
            )
        }
        return PlaybillStore.repeatWatchCount(for: entry.id)
    }

    var body: some View {
        ZStack {
            KinemaBackdrop()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    titleHeader

                    if entry.kind == .movie {
                        moviePrimaryActions
                    }

                    if hasPartialProgress, let titleProgress {
                        VStack(alignment: .leading, spacing: 12) {
                            KinemaSectionTitle(KinemaCopy.playbillInProgress, systemImage: "play.circle")
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Resume \(formatTime(titleProgress.position))")
                                        .font(KinemaType.labelStrong)
                                        .foregroundStyle(KinemaTheme.paper)
                                    if titleProgress.duration > 0 {
                                        Text("\(formatTime(max(0, titleProgress.duration - titleProgress.position))) left")
                                            .font(KinemaType.micro)
                                            .foregroundStyle(KinemaTheme.secondaryText)
                                    }
                                    ProgressView(value: titleProgress.fraction)
                                        .tint(KinemaTheme.accent)
                                }
                                Spacer(minLength: 0)
                                if hasLocalMedia {
                                    PlaybillTimelineIconButton(
                                        systemName: "play.fill",
                                        tint: KinemaTheme.accent,
                                        accessibilityLabel: KinemaCopy.playbillResumeInKinema,
                                        action: playInKinema
                                    )
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                            }
                        }
                    } else if hasLocalMedia {
                        Button(action: playInKinema) {
                            HStack(spacing: 12) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(KinemaTheme.accent)
                                    .frame(width: 36, height: 36)
                                    .background(KinemaTheme.accent.opacity(0.14), in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(KinemaCopy.playbillPlayInKinema)
                                        .font(KinemaType.labelStrong)
                                        .foregroundStyle(KinemaTheme.paper)
                                    if localMedia.count > 1 {
                                        Text("\(localMedia.count) matching files")
                                            .font(KinemaType.micro)
                                            .foregroundStyle(KinemaTheme.secondaryText)
                                    }
                                }
                                Spacer(minLength: 0)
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

                    if entry.kind == .movie, !similarMovies.isEmpty {
                        similarMoviesSection
                    }

                    if entry.kind == .movie {
                        PlaybillTitleFeedbackBlock(
                            targetID: entry.id,
                            tmdbID: entry.tmdbID,
                            kind: .movie,
                            title: entry.title,
                            viewModel: viewModel
                        )
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            KinemaSectionTitle("Watch history", systemImage: "clock")
                            Spacer(minLength: 8)
                            Menu {
                                Button {
                                    newWatchedAt = Date()
                                    isAddingWatchDate = true
                                } label: {
                                    Label("Add watch date", systemImage: "calendar.badge.plus")
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(KinemaTheme.brass.opacity(0.85))
                            }
                            .accessibilityLabel("Watch history options")
                        }

                        if history.isEmpty {
                            Text("No entries yet.")
                                .font(KinemaType.metadata)
                                .foregroundStyle(KinemaTheme.secondaryText)
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                                }
                        } else {
                            VStack(spacing: 8) {
                                ForEach(history) { activity in
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(activity.watchedAt.formatted(date: .abbreviated, time: .shortened))
                                                .font(KinemaType.labelStrong)
                                                .foregroundStyle(KinemaTheme.paper)
                                            Text(activity.source.rawValue.capitalized)
                                                .font(KinemaType.micro)
                                                .foregroundStyle(KinemaTheme.secondaryText)
                                        }
                                        Spacer(minLength: 0)
                                        PlaybillTimelineIconButton(
                                            systemName: "calendar",
                                            tint: KinemaTheme.brass,
                                            accessibilityLabel: KinemaCopy.playbillEditWatchedDate
                                        ) {
                                            editingActivity = activity
                                            editedWatchedAt = activity.watchedAt
                                        }
                                        PlaybillTimelineIconButton(
                                            systemName: "trash",
                                            tint: KinemaTheme.accent,
                                            accessibilityLabel: "Remove watch entry"
                                        ) {
                                            pendingActivityRemoval = activity
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(KinemaTheme.cardBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(KinemaTheme.hairline.opacity(0.4), lineWidth: 0.6)
                                    }
                                }
                            }
                        }
                    }

                    if !history.isEmpty || hasPartialProgress {
                        Button(role: .destructive) {
                            confirmsTitleRecordsRemoval = true
                        } label: {
                            Text("Remove watch records for this title")
                                .font(KinemaType.microStrong)
                                .foregroundStyle(KinemaTheme.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                                }
                        }
                        .buttonStyle(PlaybillCardPressStyle())
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 18)
                .padding(.bottom, 44)
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(KinemaCopy.playbillDetailTitle)
        .overlay(alignment: .bottom) {
            if let undoToast {
                PlaybillUndoToastView(toast: undoToast) {
                    PlaybillStore.restoreWatchRecords(undoToast.snapshot)
                    reloadDetail()
                    self.undoToast = nil
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .confirmationDialog(
            "Remove watch entry?",
            isPresented: Binding(
                get: { pendingActivityRemoval != nil },
                set: { if !$0 { pendingActivityRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove watch entry", role: .destructive) {
                commitRemoveActivity()
            }
            Button(KinemaCopy.cancel, role: .cancel) {
                pendingActivityRemoval = nil
            }
        } message: {
            Text("This removes this single history entry from Playbill and stats.")
        }
        .confirmationDialog(
            "Remove watch records?",
            isPresented: $confirmsTitleRecordsRemoval,
            titleVisibility: .visible
        ) {
            Button("Remove watch records", role: .destructive) {
                commitRemoveTitleRecords()
            }
            Button(KinemaCopy.cancel, role: .cancel) {}
        } message: {
            Text("This removes this title's watch history and resume progress from Playbill and stats.")
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            reloadDetail()
            playbillToken = EventBus.shared.subscribe { event in
                switch event {
                case .playbillUpdated, .watchProgressUpdated:
                    reloadDetail()
                default:
                    break
                }
            }
        }
        .task(id: item.entry.id) {
            await refreshEntryIfNeeded()
        }
        .onDisappear {
            if let playbillToken {
                EventBus.shared.unsubscribe(playbillToken)
            }
        }
        .sheet(item: $editingActivity) { activity in
            NavigationStack {
                Form {
                    DatePicker(
                        KinemaCopy.playbillWatchedDate,
                        selection: $editedWatchedAt,
                        in: earliestWatchDate...Date(),
                        displayedComponents: [.date, .hourAndMinute]
                    )
                }
                .navigationTitle(KinemaCopy.playbillEditWatchedDate)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(KinemaCopy.cancel) { editingActivity = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(KinemaCopy.playbillSaveDate) {
                            PlaybillStore.updateActivity(id: activity.id, watchedAt: editedWatchedAt)
                            editingActivity = nil
                            reloadHistory()
                        }
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 320)
            #endif
        }
        .sheet(isPresented: $isAddingWatchDate) {
            NavigationStack {
                Form {
                    DatePicker(
                        KinemaCopy.playbillWatchedDate,
                        selection: $newWatchedAt,
                        in: earliestWatchDate...Date(),
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    Section {
                        Text("Power user option · adds another entry without playing the title.")
                            .font(KinemaType.metadata)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                }
                .navigationTitle("Add watch date")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(KinemaCopy.cancel) { isAddingWatchDate = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") {
                            _ = PlaybillStore.logWatch(
                                targetID: entry.id,
                                watchedAt: newWatchedAt,
                                source: .manual
                            )
                            isAddingWatchDate = false
                            reloadHistory()
                        }
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 360)
            #endif
        }
    }

    private var titleHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            PlaybillPosterThumb(
                path: entry.posterPath ?? entry.backdropPath,
                kind: usesEpisodeStill ? .episode : entry.kind,
                aspectOverride: usesEpisodeStill ? 16 / 9 : PlaybillPosterLayout.posterAspect
            )
            .frame(width: headerPosterSize.width, height: headerPosterSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(entry.kind == .episode ? (entry.subtitle ?? entry.title) : entry.title)
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)
                    .fixedSize(horizontal: false, vertical: true)
                if entry.kind == .episode,
                   let season = entry.seasonNumber,
                   let episode = entry.episodeNumber {
                    Text(String(format: "S%02dE%02d", season, episode))
                        .font(KinemaType.microStrong)
                        .foregroundStyle(KinemaTheme.secondaryText)
                }
                HStack(spacing: 6) {
                    brassChip("\(PlaybillStore.watchCount(for: entry.id)) watches")
                    if repeatCount > 1 {
                        PlaybillRepeatBadge(count: repeatCount)
                    }
                    if let runtime = entry.runtimeMinutes {
                        brassChip("\(runtime) min")
                    }
                    if let rating = entry.voteAverage, rating > 0 {
                        brassChip(String(format: "★ %.1f", rating))
                    }
                }
                let detailBits: [String] = {
                    var bits: [String] = []
                    if let year = entry.year { bits.append(String(year)) }
                    if !entry.genres.isEmpty {
                        bits.append(entry.genres.prefix(3).joined(separator: " · "))
                    }
                    return bits
                }()
                if !detailBits.isEmpty {
                    Text(detailBits.joined(separator: " · "))
                        .font(KinemaType.micro)
                        .foregroundStyle(KinemaTheme.brass.opacity(0.85))
                        .lineLimit(2)
                }
                if let overview = entry.overview, !overview.isEmpty {
                    Text(overview)
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .lineLimit(5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func brassChip(_ text: String) -> some View {
        Text(text)
            .font(KinemaType.microStrong)
            .foregroundStyle(KinemaTheme.brass)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
    }

    @ViewBuilder
    private var moviePrimaryActions: some View {
        switch titleState {
        case .new, .watchLater:
            VStack(alignment: .leading, spacing: 12) {
                KinemaSectionTitle(
                    titleState == .watchLater ? "In your Watchlist" : "Add to Playbill",
                    systemImage: titleState == .watchLater ? "bookmark.fill" : "plus.circle"
                )
                HStack(spacing: 10) {
                    Text("Watch date")
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                    Spacer(minLength: 0)
                    DatePicker(
                        KinemaCopy.playbillWatchedDate,
                        selection: $addWatchedAt,
                        in: earliestWatchDate...Date(),
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .labelsHidden()
                }
                HStack(spacing: 10) {
                    Button {
                        markMovieWatched()
                    } label: {
                        Label("Mark watched", systemImage: "checkmark")
                            .font(KinemaType.controlLabel)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(KinemaTheme.accent)

                    if titleState == .new {
                        Button {
                            addMovieToWatchlist()
                        } label: {
                            Label("Watchlist", systemImage: "bookmark")
                                .font(KinemaType.controlLabel)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(12)
            .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
            }
        default:
            EmptyView()
        }
    }

    private var similarMoviesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinemaSectionTitle("More like this", systemImage: "sparkles")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(similarMovies) { item in
                        NavigationLink(value: route(for: item)) {
                            VStack(alignment: .leading, spacing: 6) {
                                PlaybillPosterThumb(
                                    path: item.posterPath,
                                    kind: item.kind,
                                    aspectOverride: PlaybillPosterLayout.posterAspect
                                )
                                .frame(width: 96, height: 144)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Text(item.title)
                                    .font(KinemaType.metadataStrong)
                                    .foregroundStyle(KinemaTheme.paper)
                                    .lineLimit(2)
                                    .frame(width: 96, alignment: .leading)
                                if item.year != nil || (item.voteAverage ?? 0) > 0 {
                                    HStack(spacing: 4) {
                                        if let year = item.year {
                                            Text(String(year))
                                                .foregroundStyle(KinemaTheme.secondaryText)
                                        }
                                        if let rating = item.voteAverage, rating > 0 {
                                            Text(String(format: "★ %.1f", rating))
                                                .foregroundStyle(KinemaTheme.brass)
                                        }
                                    }
                                    .font(KinemaType.micro)
                                }
                            }
                            .frame(width: 96, alignment: .topLeading)
                        }
                        .buttonStyle(PlaybillCardPressStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func route(for result: PlaybillSearchResult) -> PlaybillRoute {
        let resolved = PlaybillStore.entry(for: result.id) ?? CatalogEntry(
            id: result.id,
            kind: result.kind,
            tmdbID: result.tmdbID,
            title: result.title,
            subtitle: result.subtitle,
            year: result.year,
            overview: result.overview,
            posterPath: result.posterPath,
            voteAverage: result.voteAverage,
            voteCount: result.voteCount
        )
        return resolved.kind == .tvShow ? .show(resolved) : .title(resolved, nil)
    }

    private func markMovieWatched() {
        let local = PlaybillStore.upsertCatalog(entry)
        _ = PlaybillStore.logWatch(
            targetID: local.id,
            watchedAt: addWatchedAt,
            source: .manual
        )
        viewModel.showOSD(KinemaCopy.playbillLogged)
        storeRevision &+= 1
        reloadDetail()
        enrichCatalogAfterAction(local)
    }

    private func addMovieToWatchlist() {
        let local = PlaybillStore.upsertCatalog(entry)
        _ = PlaybillStore.addToWatchlist(targetID: local.id)
        viewModel.showOSD(KinemaCopy.playbillAddedToWatchlist)
        storeRevision &+= 1
        reloadDetail()
        enrichCatalogAfterAction(local)
    }

    private func enrichCatalogAfterAction(_ local: CatalogEntry) {
        guard connectivity.isOnline, local.kind == .movie, local.tmdbID > 0 else { return }
        Task(priority: .utility) {
            guard let enriched = try? await TMDBClient.fetchMovie(id: local.tmdbID) else { return }
            _ = PlaybillStore.upsertCatalog(enriched)
        }
    }

    private func refreshEntryIfNeeded() async {
        let current = entry
        guard current.tmdbID > 0, PlaybillPreferencesStore.isConfigured else { return }
        switch current.kind {
        case .movie:
            if let cached = PlaybillMoviePreviewCache.entry(for: current.tmdbID),
               let details = cached.details {
                refreshedEntry = details
                similarMovies = cached.similar
                return
            }
            guard connectivity.isOnline else { return }
            let loadedDetails: CatalogEntry?
            let loadedSimilar: [PlaybillSearchResult]
            do {
                async let detailsTask = TMDBClient.fetchMovie(id: current.tmdbID)
                async let similarTask = TMDBClient.recommendations(
                    kind: .movie,
                    tmdbID: current.tmdbID,
                    limit: 10
                )
                let resolved = try await (detailsTask, similarTask)
                loadedDetails = resolved.0
                loadedSimilar = resolved.1
            } catch {
                loadedDetails = try? await TMDBClient.fetchMovie(id: current.tmdbID)
                loadedSimilar = (try? await TMDBClient.recommendations(
                    kind: .movie,
                    tmdbID: current.tmdbID,
                    limit: 10
                )) ?? []
            }
            if let loadedDetails {
                if PlaybillStore.entry(for: current.id) != nil {
                    _ = PlaybillStore.upsertCatalog(loadedDetails)
                    refreshedEntry = PlaybillStore.entry(for: current.id) ?? loadedDetails
                } else {
                    refreshedEntry = loadedDetails
                }
            }
            similarMovies = loadedSimilar.filter { $0.kind == .movie }
            PlaybillMoviePreviewCache.store(
                tmdbID: current.tmdbID,
                details: refreshedEntry ?? loadedDetails,
                similar: similarMovies
            )
        case .tvShow:
            guard (refreshedEntry ?? item.entry).voteAverage == nil else { return }
            if let fetched = try? await TMDBClient.fetchTVShow(id: current.tmdbID) {
                if PlaybillStore.entry(for: current.id) != nil {
                    _ = PlaybillStore.upsertCatalog(fetched)
                    refreshedEntry = PlaybillStore.entry(for: current.id) ?? fetched
                } else {
                    refreshedEntry = fetched
                }
            }
        case .episode:
            guard (refreshedEntry ?? item.entry).voteAverage == nil else { return }
            guard let season = current.seasonNumber,
                  let episode = current.episodeNumber,
                  let fetched = try? await TMDBClient.fetchEpisode(
                      showID: current.tmdbID,
                      season: season,
                      episode: episode
                  ) else { return }
            _ = PlaybillStore.upsertCatalog(fetched)
            refreshedEntry = PlaybillStore.entry(for: current.id) ?? fetched
        }
    }

    private func reloadDetail() {
        storeRevision &+= 1
        history = PlaybillStore.activities(for: entry.id)
        titleProgress = PlaybillStore.playbackProgress(for: entry.id)
        localMedia = PlaybillLibraryResolver.localMedia(for: entry.id)
    }

    private func playInKinema() {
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
        dismiss()
    }

    private func reloadHistory() {
        history = PlaybillStore.activities(for: entry.id)
    }

    private func commitRemoveActivity() {
        guard let activity = pendingActivityRemoval else { return }
        pendingActivityRemoval = nil
        if let snapshot = PlaybillStore.removeActivity(id: activity.id) {
            showUndoToast("Removed watch entry", snapshot: snapshot)
        }
        reloadHistory()
    }

    private func commitRemoveTitleRecords() {
        confirmsTitleRecordsRemoval = false
        if let snapshot = PlaybillStore.removeWatchRecords(for: entry.id) {
            showUndoToast("Removed watch records", snapshot: snapshot)
        }
        reloadDetail()
    }

    private func showUndoToast(_ message: String, snapshot: PlaybillWatchRemovalSnapshot) {
        let toast = PlaybillUndoToast(message: message, snapshot: snapshot)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            undoToast = toast
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard undoToast?.id == toast.id else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                undoToast = nil
            }
        }
    }
}

struct PlaybillShowDetailView: View {
    let show: CatalogEntry
    @Bindable var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var summary: PlaybillShowProgressSummary?
    @State private var seasonRows: [(season: TMDBSeasonSummary, episodes: [TMDBEpisodeSummary])] = []
    @State private var isLoading = true
    @State private var watchedEpisodeIDs: Set<String> = []
    @State private var episodeWatchStats: [String: PlaybillEpisodeWatchStats] = [:]
    @State private var selectedSeasonNumber: Int?
    @State private var loadingSeasonEpisodes: Set<Int> = []
    @State private var attemptedSeasonLoads: Set<Int> = []
    @State private var didFinishInitialLoad = false
    @State private var storeRevision = 0
    /// Watch-date edits can change latest/repeat UI without changing the set of
    /// watched episode IDs. Keep an explicit revision so those rows still redraw.
    @State private var watchHistoryRevision = 0
    @State private var catchUpRequest: PlaybillEpisodeCatchUpRequest?
    @State private var playbillToken: UUID?
    @State private var connectivity = PlaybillConnectivity.shared
    @State private var undoToast: PlaybillUndoToast?
    @State private var confirmsSeriesRecordsRemoval = false
    @State private var confirmsStopTracking = false
    @State private var episodeHistoryRequest: PlaybillEpisodeHistoryRequest?
    @State private var refreshedShow: CatalogEntry?
    @State private var showAlertsEnabled = true

    private var displayShow: CatalogEntry { refreshedShow ?? show }
    private var isTracked: Bool {
        _ = storeRevision
        return PlaybillStore.isTracked(targetID: show.id)
    }
    private var hasWatchedRecords: Bool { !watchedEpisodeIDs.isEmpty }

    var body: some View {
        ZStack {
            KinemaBackdrop()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    header
                    if !isTracked {
                        untrackedTrackCallout
                    }
                    PlaybillTitleFeedbackBlock(
                        targetID: displayShow.id,
                        tmdbID: displayShow.tmdbID,
                        kind: .tvShow,
                        title: displayShow.title,
                        viewModel: viewModel
                    )
                    progressCard
                    trackingBlock
                    seasonsBlock
                    actionsBlock
                }
                .padding(.horizontal, 28)
                .padding(.top, 18)
                .padding(.bottom, 44)
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(show.title)
        .overlay(alignment: .bottom) {
            if let undoToast {
                PlaybillUndoToastView(toast: undoToast) {
                    PlaybillStore.restoreWatchRecords(undoToast.snapshot)
                    refreshWatchedState()
                    self.undoToast = nil
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: show.id) {
            showAlertsEnabled = PlaybillRemoteAlerts.isShowAlertEnabled(show.id)
            didFinishInitialLoad = false
            hydrateCachedStateIfNeeded()
            hydrateCachedPreviewIfNeeded()
            await loadInitial()
            didFinishInitialLoad = true
        }
        .task(id: selectedSeasonNumber) {
            if let selectedSeasonNumber {
                await loadSeasonEpisodesIfNeeded(selectedSeasonNumber)
            }
        }
        .onAppear {
            showAlertsEnabled = PlaybillRemoteAlerts.isShowAlertEnabled(show.id)
            playbillToken = EventBus.shared.subscribe { event in
                if case .playbillUpdated = event {
                    // Initial load already captures the final state for this open.
                    guard didFinishInitialLoad else { return }
                    refreshWatchedState()
                    Task { await refreshProgressState() }
                }
            }
        }
        .onDisappear {
            if let playbillToken { EventBus.shared.unsubscribe(playbillToken) }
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
                    commitMark(request, includePrior: true)
                }
                catchUpRequest = nil
            }
            Button(KinemaCopy.playbillCatchUpJustOne) {
                if let request = catchUpRequest {
                    commitMark(request, includePrior: false)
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
        .confirmationDialog(
            "Remove series watch records?",
            isPresented: $confirmsSeriesRecordsRemoval,
            titleVisibility: .visible
        ) {
            Button("Remove series records", role: .destructive) {
                commitRemoveSeriesRecords()
            }
            Button(KinemaCopy.cancel, role: .cancel) {}
        } message: {
            Text("This removes this series' watched episode records and resume progress from Playbill and stats.")
        }
        .confirmationDialog(
            "Stop tracking series?",
            isPresented: $confirmsStopTracking,
            titleVisibility: .visible
        ) {
            Button(KinemaCopy.playbillUntrackSeries, role: .destructive) {
                PlaybillStore.untrackShow(targetID: show.id)
                dismiss()
            }
            Button(KinemaCopy.cancel, role: .cancel) {}
        } message: {
            Text("This removes the series from your tracked list. It is only available because there are no watch records for it.")
        }
        .sheet(item: $episodeHistoryRequest) { request in
            PlaybillEpisodeWatchHistorySheet(
                entry: request.entry,
                showTargetID: show.id,
                startAdding: request.startAdding
            ) {
                refreshWatchedState()
                Task { await refreshProgressState() }
            }
        }
    }

    @ViewBuilder
    private var trackingBlock: some View {
        if isTracked, let summary {
            let status = derivedDisplayStatus(summary)
            VStack(alignment: .leading, spacing: 12) {
                KinemaSectionTitle("Status", systemImage: "antenna.radiowaves.left.and.right")
                HStack(spacing: 12) {
                    Image(systemName: status.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(status.tint)
                        .frame(width: 36, height: 36)
                        .background(status.tint.opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(status.label)
                            .font(KinemaType.labelStrong)
                            .foregroundStyle(KinemaTheme.paper)
                        Text("Updated automatically from your watches")
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Text("Auto")
                        .font(KinemaType.microStrong)
                        .foregroundStyle(KinemaTheme.brass)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                }
                showAlertsToggle
            }
        } else if let tracked = PlaybillStore.trackedShow(for: show.id) {
            VStack(alignment: .leading, spacing: 12) {
                KinemaSectionTitle("Status", systemImage: "antenna.radiowaves.left.and.right")
                HStack(spacing: 12) {
                    Image(systemName: tracked.status.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tracked.status.tint)
                        .frame(width: 36, height: 36)
                        .background(tracked.status.tint.opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tracked.status.label)
                            .font(KinemaType.labelStrong)
                            .foregroundStyle(KinemaTheme.paper)
                        Text("Last confirmed")
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                }
                showAlertsToggle
            }
        }
    }

    private var showAlertsToggle: some View {
        Toggle(isOn: Binding(
            get: { showAlertsEnabled },
            set: { enabled in
                showAlertsEnabled = enabled
                PlaybillRemoteAlerts.setShowAlertEnabled(show.id, enabled: enabled)
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(KinemaCopy.playbillShowAlerts)
                    .font(KinemaType.label)
                    .foregroundStyle(KinemaTheme.paper)
                Text(KinemaCopy.playbillShowAlertsSubtitle)
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(KinemaTheme.accent)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
        }
    }

    private func derivedDisplayStatus(_ summary: PlaybillShowProgressSummary) -> TrackedShowStatus {
        PlaybillShowProgress.derivedTrackingStatus(for: show.id, summary: summary)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            PlaybillPosterThumb(
                path: displayShow.posterPath,
                kind: .tvShow,
                aspectOverride: PlaybillPosterLayout.posterAspect
            )
            .frame(width: 40, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(displayShow.title)
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if let year = displayShow.year {
                        Text(String(year))
                            .font(KinemaType.microStrong)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                    if let rating = displayShow.voteAverage, rating > 0 {
                        Text(String(format: "★ %.1f", rating))
                            .font(KinemaType.microStrong)
                            .foregroundStyle(KinemaTheme.brass)
                    }
                }
                let factLine = seriesFactLine
                if !factLine.isEmpty {
                    Text(factLine)
                        .font(KinemaType.micro)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let overview = displayShow.overview, !overview.isEmpty {
                    Text(overview)
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .lineLimit(4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var progressCard: some View {
        if isLoading {
            ProgressView()
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if let summary {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    KinemaSectionTitle(KinemaCopy.playbillNextEpisode, systemImage: "play.square.stack")
                    Spacer(minLength: 8)
                    Text("\(summary.watchedEpisodeCount)")
                        .font(KinemaType.metadataStrong)
                        .foregroundStyle(KinemaTheme.brass)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
                }

                if let next = summary.nextEpisode,
                   let season = next.seasonNumber,
                   let episode = next.episodeNumber {
                    let still = next.posterPath ?? next.backdropPath ?? show.backdropPath ?? show.posterPath
                    let usesStill = next.posterPath != nil || next.backdropPath != nil || show.backdropPath != nil
                    HStack(spacing: 12) {
                        PlaybillPosterThumb(
                            path: still,
                            kind: usesStill ? .episode : .tvShow,
                            aspectOverride: usesStill ? 16 / 9 : PlaybillPosterLayout.posterAspect
                        )
                        .frame(width: usesStill ? 84 : 40, height: usesStill ? 47 : 60)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(show.title)
                                .font(KinemaType.microStrong)
                                .foregroundStyle(KinemaTheme.secondaryText)
                                .lineLimit(1)
                            Text(String(format: "S%02dE%02d", season, episode))
                                .font(KinemaType.labelStrong)
                                .foregroundStyle(KinemaTheme.paper)
                            HStack(spacing: 6) {
                                if PlaybillShowProgress.isNewlyAired(next.episodeAirDate) {
                                    Text("NEW")
                                        .font(KinemaType.microBold)
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(KinemaTheme.accent, in: Capsule())
                                }
                                if let name = next.subtitle, !name.isEmpty {
                                    Text(name)
                                        .font(KinemaType.micro)
                                        .foregroundStyle(KinemaTheme.secondaryText)
                                        .lineLimit(1)
                                }
                                if summary.missedAiredCount > 1 {
                                    Text("+\(summary.missedAiredCount - 1)")
                                        .font(KinemaType.microStrong)
                                        .foregroundStyle(KinemaTheme.brass)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
                                }
                            }
                            nextEpisodeAvailabilityLabel(next)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if PlaybillLibraryResolver.hasLinkedMedia(for: next.id) {
                            PlaybillTimelineIconButton(
                                systemName: "play.fill",
                                tint: KinemaTheme.accent,
                                accessibilityLabel: KinemaCopy.playbillPlayInKinema
                            ) {
                                playShowEntry(next, viewModel: viewModel)
                                dismiss()
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                    }
                } else {
                    Text(summary.watchedEpisodeCount > 0 ? "You’re caught up on aired episodes." : "No next episode yet.")
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                        }
                }
            }
        } else if isTracked {
            VStack(alignment: .leading, spacing: 12) {
                KinemaSectionTitle("Episode data", systemImage: "wifi.slash")
                Text(connectivity.isOnline
                    ? "Kinema could not refresh this series. Its last confirmed status has been preserved."
                    : "This series was not fully prepared for offline use. Its last confirmed status has been preserved.")
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                    }
            }
        }
    }

    private var seriesFactLine: String {
        var parts: [String] = []
        if !displayShow.genres.isEmpty {
            parts.append(displayShow.genres.prefix(2).joined(separator: ", "))
        }
        if let status = displayShow.seriesStatus, !status.isEmpty {
            parts.append(status)
        }
        let seasonCount = seasonRows.filter { $0.season.seasonNumber > 0 }.count
        if seasonCount > 0 {
            parts.append("\(seasonCount) season\(seasonCount == 1 ? "" : "s")")
        }
        if let total = displayShow.totalEpisodeCount, total > 0 {
            parts.append("\(total) episodes")
        }
        if let runtime = displayShow.runtimeMinutes, runtime > 0 {
            parts.append("\(runtime) min")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var seasonsBlock: some View {
        if !seasonRows.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    KinemaSectionTitle("Episodes", systemImage: "list.number")
                    Spacer(minLength: 8)
                    Text("\(watchedEpisodeIDs.count) watched")
                        .font(KinemaType.microStrong)
                        .foregroundStyle(KinemaTheme.brass)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
                }

                if seasonRows.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(seasonRows, id: \.season.seasonNumber) { row in
                                seasonPill(row)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                if let row = selectedSeasonRow {
                    selectedSeasonSection(row)
                }
            }
        } else if !isLoading {
            Label(
                connectivity.isOnline ? "Episode information could not be loaded." : "Connect once to save this series' episode list for offline use.",
                systemImage: "wifi.slash"
            )
            .font(KinemaType.metadata)
            .foregroundStyle(KinemaTheme.secondaryText)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
            }
        }
    }

    private var selectedSeasonRow: (season: TMDBSeasonSummary, episodes: [TMDBEpisodeSummary])? {
        if let selectedSeasonNumber,
           let row = seasonRows.first(where: { $0.season.seasonNumber == selectedSeasonNumber }) {
            return row
        }
        return seasonRows.first
    }

    private func seasonWatchedCount(
        _ row: (season: TMDBSeasonSummary, episodes: [TMDBEpisodeSummary])
    ) -> Int {
        row.episodes.filter { episode in
            watchedEpisodeIDs.contains(
                CatalogEntry.episodeID(
                    showTmdbID: show.tmdbID,
                    season: row.season.seasonNumber,
                    episode: episode.episodeNumber
                )
            )
        }.count
    }

    private func seasonPillTitle(_ season: TMDBSeasonSummary) -> String {
        season.seasonNumber == 0 ? "Specials" : "Season \(season.seasonNumber)"
    }

    private func seasonHeaderTitle(_ season: TMDBSeasonSummary) -> String {
        if season.seasonNumber == 0 { return "Specials" }
        if let name = season.name, !name.isEmpty, name != "Season \(season.seasonNumber)" {
            return name
        }
        return "Season \(season.seasonNumber)"
    }

    private func seasonYearRange(
        _ row: (season: TMDBSeasonSummary, episodes: [TMDBEpisodeSummary])
    ) -> String? {
        let years = row.episodes.compactMap { $0.airDate }.map {
            Calendar.current.component(.year, from: $0)
        }
        guard let minYear = years.min(), let maxYear = years.max() else { return nil }
        return minYear == maxYear ? "\(minYear)" : "\(minYear)–\(maxYear)"
    }

    private func seasonPill(
        _ row: (season: TMDBSeasonSummary, episodes: [TMDBEpisodeSummary])
    ) -> some View {
        let seasonNumber = row.season.seasonNumber
        let isSelected = (selectedSeasonNumber ?? seasonRows.first?.season.seasonNumber) == seasonNumber
        let watchedCount = seasonWatchedCount(row)
        let totalCount = max(row.episodes.count, row.season.episodeCount)
        let fraction = totalCount > 0 ? min(max(Double(watchedCount) / Double(totalCount), 0), 1) : 0
        let isNextSeason = summary?.nextEpisode?.seasonNumber == seasonNumber

        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedSeasonNumber = seasonNumber
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text(seasonPillTitle(row.season))
                        .font(KinemaType.metadataStrong)
                        .lineLimit(1)
                    if isNextSeason {
                        Circle()
                            .fill(KinemaTheme.accent)
                            .frame(width: 5, height: 5)
                    }
                }
                HStack(spacing: 4) {
                    Text("\(watchedCount)/\(totalCount)")
                        .font(KinemaType.micro)
                    Spacer(minLength: 0)
                    if let range = seasonYearRange(row) {
                        Text(range)
                            .font(KinemaType.micro)
                            .lineLimit(1)
                    }
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(KinemaTheme.hairline.opacity(0.35))
                        Capsule()
                            .fill(isSelected ? KinemaTheme.accent : KinemaTheme.brass)
                            .frame(width: geometry.size.width * fraction)
                    }
                }
                .frame(height: 3)
            }
            .foregroundStyle(isSelected ? KinemaTheme.paper : KinemaTheme.secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(minWidth: 128, alignment: .leading)
            .background(
                isSelected ? KinemaTheme.accent.opacity(0.18) : KinemaTheme.cardBackground,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? KinemaTheme.accent.opacity(0.65) : KinemaTheme.hairline.opacity(0.55),
                        lineWidth: isSelected ? 1.0 : 0.6
                    )
            }
        }
        .buttonStyle(PlaybillCardPressStyle())
        .accessibilityLabel("\(seasonPillTitle(row.season)), \(watchedCount) of \(totalCount) watched")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func selectedSeasonSection(
        _ row: (season: TMDBSeasonSummary, episodes: [TMDBEpisodeSummary])
    ) -> some View {
        let seasonNumber = row.season.seasonNumber
        let watchedCount = seasonWatchedCount(row)
        let totalCount = max(row.episodes.count, row.season.episodeCount)
        let isNextSeason = summary?.nextEpisode?.seasonNumber == seasonNumber
        var subtitleParts = ["\(watchedCount) of \(totalCount) watched"]
        if let range = seasonYearRange(row) {
            subtitleParts.append(range)
        }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(seasonHeaderTitle(row.season))
                        .font(KinemaType.cardTitle)
                        .foregroundStyle(KinemaTheme.paper)
                    Text(subtitleParts.joined(separator: " · "))
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                }
                Spacer(minLength: 8)
                if isNextSeason {
                    Text("UP NEXT")
                        .font(KinemaType.microBold)
                        .foregroundStyle(KinemaTheme.brass)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(KinemaTheme.brass.opacity(0.14), in: Capsule())
                }
            }

            if row.episodes.isEmpty {
                if loadingSeasonEpisodes.contains(seasonNumber)
                    || (row.season.episodeCount > 0 && !attemptedSeasonLoads.contains(seasonNumber)) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading episodes…")
                            .font(KinemaType.metadata)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                    .padding(.vertical, 10)
                } else if row.season.episodeCount > 0 && !connectivity.isOnline {
                    Label(
                        "Connect once to load episodes for this season.",
                        systemImage: "wifi.slash"
                    )
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .padding(.vertical, 8)
                } else {
                    Text("No episodes listed for this season.")
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .padding(.vertical, 8)
                }
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(row.episodes, id: \.episodeNumber) { episode in
                        episodeRow(season: seasonNumber, episode: episode)
                    }
                }
            }
        }
        .transition(.opacity)
    }

    private func episodeRow(season: Int, episode: TMDBEpisodeSummary) -> some View {
        let episodeID = CatalogEntry.episodeID(showTmdbID: show.tmdbID, season: season, episode: episode.episodeNumber)
        let watched = watchedEpisodeIDs.contains(episodeID)
        let availability = PlaybillShowProgress.episodeAvailability(
            for: show.id,
            season: season,
            episode: episode.episodeNumber,
            airDate: episode.airDate
        )
        let canMark = availability.canMarkWatched
        let isNewEpisode = !watched && canMark && PlaybillShowProgress.isNewlyAired(episode.airDate)
        let entry = episodeCatalogEntry(season: season, episode: episode)
        let hasLocalMedia = PlaybillLibraryResolver.hasLinkedMedia(for: entry)
        let watchStat = episodeWatchStats[episodeID]
        let latestWatchAt = watchStat?.latestWatchedAt
        let repeatCount = (watchStat?.watchCount ?? 0) > 1 ? (watchStat?.watchCount ?? 0) : 0
        let still = episode.stillPath ?? show.backdropPath ?? show.posterPath
        let usesStill = episode.stillPath != nil || show.backdropPath != nil
        let hasPrimaryMeta: Bool = {
            if case .upcoming = availability { return true }
            if availability == .unscheduled { return true }
            if watched { return latestWatchAt != nil }
            return episode.airDate != nil
        }()

        return HStack(spacing: 12) {
                PlaybillPosterThumb(
                    path: still,
                    kind: usesStill ? .episode : .tvShow,
                    aspectOverride: usesStill ? 16 / 9 : PlaybillPosterLayout.posterAspect
                )
                .frame(width: usesStill ? 84 : 40, height: usesStill ? 47 : 60)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(watched ? 0.72 : 1)
                .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(String(format: "S%02dE%02d", season, episode.episodeNumber))
                            .font(KinemaType.microStrong)
                            .foregroundStyle(KinemaTheme.secondaryText)
                        if isNewEpisode {
                            Text("NEW")
                                .font(KinemaType.microBold)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(KinemaTheme.accent, in: Capsule())
                        }
                        if let rating = episode.voteAverage, rating > 0 {
                            Text(String(format: "★ %.1f", rating))
                                .font(KinemaType.microStrong)
                                .foregroundStyle(KinemaTheme.brass)
                        }
                    }

                    Text(episode.name)
                        .font(KinemaType.labelStrong)
                        .foregroundStyle(KinemaTheme.paper.opacity(watched ? 0.72 : 1))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        if case .upcoming(let airDate) = availability {
                            Text("Airs \(airDate.formatted(date: .abbreviated, time: .omitted))")
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.brass)
                        } else if availability == .unscheduled {
                            Text("Air date TBA")
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText)
                        } else if watched, let latestWatchAt {
                            Text("Watched \(latestWatchAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText)
                        } else if let airDate = episode.airDate {
                            Text(airDate, style: .date)
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText)
                        }
                        if let runtime = episode.runtimeMinutes, runtime > 0 {
                            if hasPrimaryMeta {
                                Text("·")
                                    .font(KinemaType.micro)
                                    .foregroundStyle(KinemaTheme.secondaryText.opacity(0.5))
                            }
                            Text("\(runtime) min")
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if hasLocalMedia {
                    PlaybillTimelineIconButton(
                        systemName: "play.fill",
                        tint: KinemaTheme.accent,
                        accessibilityLabel: KinemaCopy.playbillPlayInKinema
                    ) {
                        _ = PlaybillStore.upsertCatalog(entry)
                        playShowEntry(entry, viewModel: viewModel)
                        dismiss()
                    }
                }

                if repeatCount > 1 {
                    PlaybillRepeatBadge(count: repeatCount, scale: .row)
                }

                Button {
                    if watched {
                        episodeHistoryRequest = PlaybillEpisodeHistoryRequest(
                            entry: entry,
                            startAdding: false
                        )
                    } else if canMark {
                        requestMark(
                            season: season,
                            episode: episode.episodeNumber,
                            episodeID: episodeID
                        )
                    }
                } label: {
                    Image(systemName: watched ? "checkmark.circle.fill" : (canMark ? "circle" : "calendar.badge.clock"))
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(
                            watched ? KinemaTheme.accent
                            : (canMark ? KinemaTheme.paper : KinemaTheme.brass.opacity(0.8))
                        )
                        .frame(width: 40, height: 40)
                        .background(
                            (watched ? KinemaTheme.accent : KinemaTheme.raisedBackground).opacity(watched ? 0.18 : 1),
                            in: Circle()
                        )
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    watched ? KinemaTheme.accent.opacity(0.45) : KinemaTheme.hairline.opacity(0.65),
                                    lineWidth: 0.7
                                )
                        }
                }
                .buttonStyle(.plain)
                .disabled(!watched && !canMark)
                .opacity(!watched && !canMark ? 0.55 : 1)
                .accessibilityLabel(
                    watched
                        ? "View watch history for \(String(format: "S%02dE%02d", season, episode.episodeNumber))"
                        : (canMark
                           ? "Mark \(String(format: "S%02dE%02d", season, episode.episodeNumber)) watched"
                           : "Episode has not aired yet")
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                (watched ? KinemaTheme.cardBackground.opacity(0.55) : KinemaTheme.cardBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(KinemaTheme.hairline.opacity(watched ? 0.4 : 0.65), lineWidth: 0.6)
            }
        .id("\(episodeID):history:\(watchHistoryRevision)")
        .contextMenu {
            if hasLocalMedia {
                Button {
                    _ = PlaybillStore.upsertCatalog(entry)
                    playShowEntry(entry, viewModel: viewModel)
                    dismiss()
                } label: {
                    Label(KinemaCopy.playbillPlayInKinema, systemImage: "play.fill")
                }
            }
            if watched {
                Button {
                    episodeHistoryRequest = PlaybillEpisodeHistoryRequest(entry: entry, startAdding: false)
                } label: {
                    Label("View watch history", systemImage: "clock.arrow.circlepath")
                }
            }
            if canMark {
                Button {
                    episodeHistoryRequest = PlaybillEpisodeHistoryRequest(entry: entry, startAdding: true)
                } label: {
                    Label(watched ? "Add another watch date" : "Mark watched with date", systemImage: "calendar.badge.plus")
                }
            }
        }
    }

    @ViewBuilder
    private var actionsBlock: some View {
        if isTracked || hasWatchedRecords {
            VStack(spacing: 8) {
                if let next = summary?.nextEpisode,
                   PlaybillLibraryResolver.hasLinkedMedia(for: next.id) {
                    Button {
                        playShowEntry(next, viewModel: viewModel)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(KinemaTheme.accent)
                                .frame(width: 36, height: 36)
                                .background(KinemaTheme.accent.opacity(0.14), in: Circle())
                            Text(KinemaCopy.playbillPlayInKinema)
                                .font(KinemaType.labelStrong)
                                .foregroundStyle(KinemaTheme.paper)
                            Spacer(minLength: 0)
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

                if isTracked, !hasWatchedRecords {
                    Button(role: .destructive) {
                        confirmsStopTracking = true
                    } label: {
                        Text(KinemaCopy.playbillUntrackSeries)
                            .font(KinemaType.microStrong)
                            .foregroundStyle(KinemaTheme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(PlaybillCardPressStyle())
                } else if hasWatchedRecords {
                    Button(role: .destructive) {
                        confirmsSeriesRecordsRemoval = true
                    } label: {
                        Text("Remove watch records for this series")
                            .font(KinemaType.microStrong)
                            .foregroundStyle(KinemaTheme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(PlaybillCardPressStyle())
                }
            }
        }
    }

    private var untrackedTrackCallout: some View {
        Button(action: trackCurrentSeries) {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KinemaTheme.brass)
                    .frame(width: 36, height: 36)
                    .background(KinemaTheme.brass.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(KinemaCopy.playbillTrackSeries)
                        .font(KinemaType.labelStrong)
                        .foregroundStyle(KinemaTheme.paper)
                    Text("Track this series in your Playbill to follow episodes and progress.")
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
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

    private func trackCurrentSeries() {
        let local = PlaybillStore.upsertCatalog(displayShow)
        _ = PlaybillStore.trackShow(targetID: local.id)
        viewModel.showOSD(KinemaCopy.playbillTracked)
        storeRevision &+= 1
        didFinishInitialLoad = true
        Task(priority: .utility) {
            await PlaybillShowProgress.warmCache(for: local.id)
            _ = await PlaybillShowProgress.reconcileTrackingState(
                for: local.id,
                allowNetwork: true
            )
        }
        Task { await refreshProgressState() }
    }

    private func hydrateCachedStateIfNeeded() {
        guard seasonRows.isEmpty else { return }
        let cachedRows = PlaybillShowProgress.cachedSeasonRows(for: show.id)
        guard !cachedRows.isEmpty else { return }
        seasonRows = cachedRows
        let watched = PlaybillShowProgress.watchedEpisodeIDs(for: show.id)
        watchedEpisodeIDs = watched
        episodeWatchStats = PlaybillStore.episodeWatchStats(for: displayShow)
        let next = PlaybillShowProgress.peekNextEpisode(for: show.id, watched: watched)
        let missed = PlaybillShowProgress.peekMissedAiredCount(for: show.id, watched: watched)
        summary = PlaybillShowProgressSummary(
            show: displayShow,
            watchedEpisodeCount: watched.count,
            nextEpisode: next,
            nextEpisodeAirDate: next?.episodeAirDate,
            missedAiredCount: missed
        )
        if selectedSeasonNumber == nil {
            let preferred = next?.seasonNumber
                ?? cachedRows.first(where: { $0.season.seasonNumber > 0 })?.season.seasonNumber
                ?? cachedRows.first?.season.seasonNumber
            selectedSeasonNumber = preferred
        }
        isLoading = false
    }

    private func hydrateCachedPreviewIfNeeded() {
        guard seasonRows.isEmpty,
              let cached = PlaybillSeriesPreviewCache.entry(for: show.tmdbID)
        else { return }
        if let details = cached.details {
            refreshedShow = details
        }
        guard !cached.seasons.isEmpty else { return }
        seasonRows = cached.seasons.map { summary in
            (
                season: summary,
                episodes: cached.episodes[summary.seasonNumber] ?? []
            )
        }
        if selectedSeasonNumber == nil {
            selectedSeasonNumber = cached.seasons.first(where: { $0.seasonNumber > 0 })?.seasonNumber
                ?? cached.seasons.first?.seasonNumber
        }
        isLoading = false
    }

    private func loadInitial() async {
        if summary == nil && seasonRows.isEmpty { isLoading = true }
        if PlaybillStore.entry(for: show.id) == nil {
            await loadPreviewSeries()
            return
        }
        if show.voteAverage == nil, show.tmdbID > 0, PlaybillPreferencesStore.isConfigured,
           let fetched = try? await TMDBClient.fetchTVShow(id: show.tmdbID) {
            _ = PlaybillStore.upsertCatalog(fetched)
            refreshedShow = PlaybillStore.entry(for: show.id) ?? fetched
        }
        _ = await PlaybillShowProgress.reconcileTrackingState(for: show.id, allowNetwork: true)
        let fetchedSummary = await PlaybillShowProgress.progressSummary(for: show.id, allowNetwork: true)
        let fetchedSeasons = await PlaybillShowProgress.seasonRows(for: show.id)
        summary = fetchedSummary
        if !fetchedSeasons.isEmpty {
            seasonRows = fetchedSeasons
        }
        watchedEpisodeIDs = PlaybillShowProgress.watchedEpisodeIDs(for: show.id)
        episodeWatchStats = PlaybillStore.episodeWatchStats(for: displayShow)
        if selectedSeasonNumber == nil
            || !seasonRows.contains(where: { $0.season.seasonNumber == selectedSeasonNumber }) {
            let preferred = fetchedSummary?.nextEpisode?.seasonNumber
                ?? seasonRows.first(where: { $0.season.seasonNumber > 0 })?.season.seasonNumber
                ?? seasonRows.first?.season.seasonNumber
            selectedSeasonNumber = preferred
        }
        isLoading = false
    }

    private func loadPreviewSeries() async {
        let cached = PlaybillSeriesPreviewCache.entry(for: show.tmdbID)
        var details = cached?.details ?? refreshedShow ?? show
        var summaries = cached?.seasons ?? seasonRows.map(\.season)
        let needsDetails = details.overview == nil
            || (details.overview?.isEmpty ?? true)
            || details.genres.isEmpty
            || details.seriesStatus == nil
            || details.voteAverage == nil
        let needsSeasons = summaries.isEmpty
        if (needsDetails || needsSeasons), connectivity.isOnline, PlaybillPreferencesStore.isConfigured {
            do {
                async let detailsTask = TMDBClient.fetchTVShow(id: show.tmdbID)
                async let seasonsTask = TMDBClient.fetchSeasonSummaries(showID: show.tmdbID)
                let resolved = try await (detailsTask, seasonsTask)
                details = resolved.0
                summaries = resolved.1
            } catch {
                if needsDetails, let fetched = try? await TMDBClient.fetchTVShow(id: show.tmdbID) {
                    details = fetched
                }
                if needsSeasons, let fetched = try? await TMDBClient.fetchSeasonSummaries(showID: show.tmdbID) {
                    summaries = fetched
                }
            }
        }
        if needsDetails || details.seriesStatus != nil || details.voteAverage != nil {
            refreshedShow = details
        }
        if !summaries.isEmpty {
            let priorRows = seasonRows
            let cachedEpisodes = cached?.episodes ?? [:]
            seasonRows = summaries.map { summary in
                let existing = priorRows.first(where: { $0.season.seasonNumber == summary.seasonNumber })
                let mergedSummary = existing.map { row in
                    TMDBSeasonSummary(
                        seasonNumber: summary.seasonNumber,
                        episodeCount: max(summary.episodeCount, row.episodes.count),
                        name: summary.name ?? row.season.name
                    )
                } ?? summary
                let episodes = (existing?.episodes.isEmpty == false)
                    ? (existing?.episodes ?? [])
                    : (cachedEpisodes[summary.seasonNumber] ?? [])
                return (season: mergedSummary, episodes: episodes)
            }
            if selectedSeasonNumber == nil
                || !seasonRows.contains(where: { $0.season.seasonNumber == selectedSeasonNumber }) {
                selectedSeasonNumber = seasonRows.first(where: { $0.season.seasonNumber > 0 })?.season.seasonNumber
                    ?? seasonRows.first?.season.seasonNumber
            }
            PlaybillSeriesPreviewCache.store(
                tmdbID: show.tmdbID,
                details: details,
                seasons: seasonRows.map(\.season),
                episodes: Dictionary(
                    uniqueKeysWithValues: seasonRows.map { ($0.season.seasonNumber, $0.episodes) }
                )
            )
        }
        isLoading = false
    }

    private func loadSeasonEpisodesIfNeeded(_ seasonNumber: Int) async {
        guard let index = seasonRows.firstIndex(where: { $0.season.seasonNumber == seasonNumber }) else {
            return
        }
        guard seasonRows[index].episodes.isEmpty,
              !loadingSeasonEpisodes.contains(seasonNumber) else { return }
        attemptedSeasonLoads.insert(seasonNumber)
        guard connectivity.isOnline, PlaybillPreferencesStore.isConfigured else { return }
        loadingSeasonEpisodes.insert(seasonNumber)
        defer { loadingSeasonEpisodes.remove(seasonNumber) }
        let episodes = (try? await TMDBClient.fetchSeasonEpisodes(
            showID: show.tmdbID,
            season: seasonNumber
        )) ?? []
        guard let currentIndex = seasonRows.firstIndex(where: { $0.season.seasonNumber == seasonNumber }) else {
            return
        }
        var rows = seasonRows
        rows[currentIndex].episodes = episodes
        seasonRows = rows
        PlaybillSeriesPreviewCache.store(
            tmdbID: show.tmdbID,
            details: refreshedShow ?? show,
            seasons: rows.map(\.season),
            episodes: Dictionary(
                uniqueKeysWithValues: rows.map { ($0.season.seasonNumber, $0.episodes) }
            )
        )
    }

    private func refreshWatchedState() {
        watchHistoryRevision &+= 1
        storeRevision &+= 1
        watchedEpisodeIDs = PlaybillShowProgress.watchedEpisodeIDs(for: show.id)
        episodeWatchStats = PlaybillStore.episodeWatchStats(for: displayShow)
        guard let current = summary else { return }
        summary = PlaybillShowProgressSummary(
            show: current.show,
            watchedEpisodeCount: watchedEpisodeIDs.count,
            nextEpisode: PlaybillShowProgress.peekNextEpisode(for: show.id),
            nextEpisodeAirDate: current.nextEpisodeAirDate,
            missedAiredCount: current.missedAiredCount
        )
    }

    private func refreshProgressState() async {
        _ = await PlaybillShowProgress.reconcileTrackingState(for: show.id, allowNetwork: true)
        storeRevision &+= 1
        watchedEpisodeIDs = PlaybillShowProgress.watchedEpisodeIDs(for: show.id)
        if let refreshed = await PlaybillShowProgress.progressSummary(for: show.id, allowNetwork: true) {
            summary = refreshed
        }
    }

    private func commitRemoveSeriesRecords() {
        confirmsSeriesRecordsRemoval = false
        if let snapshot = PlaybillStore.removeWatchRecordsForShow(targetID: show.id) {
            showUndoToast("Removed series watch records", snapshot: snapshot)
        }
        refreshWatchedState()
    }

    private func showUndoToast(_ message: String, snapshot: PlaybillWatchRemovalSnapshot) {
        let toast = PlaybillUndoToast(message: message, snapshot: snapshot)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            undoToast = toast
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard undoToast?.id == toast.id else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                undoToast = nil
            }
        }
    }

    private func requestMark(season: Int, episode: Int, episodeID: String) {
        guard PlaybillShowProgress.episodeAvailability(
            for: show.id,
            season: season,
            episode: episode
        ).canMarkWatched else { return }
        let prior = PlaybillShowProgress.priorUnwatchedEpisodes(
            for: show.id,
            upToSeason: season,
            upToEpisode: episode
        )
        if prior.isEmpty {
            commitMark(
                PlaybillEpisodeCatchUpRequest(
                    season: season,
                    episode: episode,
                    episodeID: episodeID,
                    priorCount: 0
                ),
                includePrior: false
            )
        } else {
            catchUpRequest = PlaybillEpisodeCatchUpRequest(
                season: season,
                episode: episode,
                episodeID: episodeID,
                priorCount: prior.count
            )
        }
    }

    private func episodeCatalogEntry(season: Int, episode: TMDBEpisodeSummary) -> CatalogEntry {
        let episodeID = CatalogEntry.episodeID(
            showTmdbID: show.tmdbID,
            season: season,
            episode: episode.episodeNumber
        )
        if let existing = PlaybillStore.entry(for: episodeID) {
            return existing
        }
        return CatalogEntry(
            id: episodeID,
            kind: .episode,
            tmdbID: show.tmdbID,
            parentShowID: show.id,
            title: show.title,
            subtitle: episode.name,
            posterPath: episode.stillPath,
            backdropPath: episode.stillPath,
            runtimeMinutes: episode.runtimeMinutes,
            seasonNumber: season,
            episodeNumber: episode.episodeNumber,
            episodeAirDate: episode.airDate,
            voteAverage: episode.voteAverage,
            voteCount: episode.voteCount
        )
    }

    private func commitMark(_ request: PlaybillEpisodeCatchUpRequest, includePrior: Bool) {
        guard PlaybillShowProgress.episodeAvailability(
            for: show.id,
            season: request.season,
            episode: request.episode
        ).canMarkWatched else { return }
        catchUpRequest = nil

        var idsToMark = Set<String>([request.episodeID])
        if includePrior {
            for ref in PlaybillShowProgress.priorUnwatchedEpisodes(
                for: show.id,
                upToSeason: request.season,
                upToEpisode: request.episode
            ) {
                idsToMark.insert(ref.episodeID)
            }
        }
        watchedEpisodeIDs.formUnion(idsToMark)
        if let current = summary {
            summary = PlaybillShowProgressSummary(
                show: current.show,
                watchedEpisodeCount: watchedEpisodeIDs.count,
                nextEpisode: PlaybillShowProgress.peekNextEpisode(for: show.id),
                nextEpisodeAirDate: current.nextEpisodeAirDate,
                missedAiredCount: current.missedAiredCount
            )
        }

        Task(priority: .utility) {
            _ = PlaybillShowProgress.markEpisodeWatched(
                showTargetID: show.id,
                season: request.season,
                episode: request.episode,
                includePriorUnwatched: includePrior
            )
            _ = await PlaybillShowProgress.reconcileTrackingState(for: show.id, allowNetwork: true)
        }
    }

    @ViewBuilder
    private func nextEpisodeAvailabilityLabel(_ episode: CatalogEntry) -> some View {
        switch PlaybillShowProgress.episodeAvailability(for: episode, in: show.id) {
        case .upcoming(let date):
            Label("Airs \(date.formatted(date: .abbreviated, time: .omitted))", systemImage: "calendar.badge.clock")
                .font(KinemaType.microStrong)
                .foregroundStyle(KinemaTheme.brass)
        case .unscheduled:
            Label("Announced · air date TBA", systemImage: "calendar.badge.clock")
                .font(KinemaType.microStrong)
                .foregroundStyle(KinemaTheme.secondaryText)
        case .released, .unknown:
            EmptyView()
        }
    }
}

private struct PlaybillEpisodeHistoryRequest: Identifiable {
    let id = UUID()
    let entry: CatalogEntry
    let startAdding: Bool
}

private struct PlaybillWatchDateEditorRequest: Identifiable {
    let id = UUID()
    let activity: WatchActivity?
    var watchedAt: Date
}

private struct PlaybillEpisodeWatchHistorySheet: View {
    let entry: CatalogEntry
    let showTargetID: String
    let startAdding: Bool
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var history: [WatchActivity] = []
    @State private var editor: PlaybillWatchDateEditorRequest?
    @State private var editorDate = Date()
    @State private var didPresentInitialEditor = false
    @State private var pendingRemoval: WatchActivity?

    private var earliestDate: Date { entry.episodeAirDate ?? .distantPast }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if history.isEmpty {
                        ContentUnavailableView(
                            "No watch dates",
                            systemImage: "calendar.badge.plus",
                            description: Text("Add a date when you watched this episode.")
                        )
                    } else {
                        ForEach(history) { activity in
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(KinemaTheme.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(activity.watchedAt.formatted(date: .long, time: .shortened))
                                        .font(KinemaType.labelStrong)
                                    Text(activity.source.rawValue.capitalized)
                                        .font(KinemaType.micro)
                                        .foregroundStyle(KinemaTheme.secondaryText)
                                }
                                Spacer()
                                Menu {
                                    Button {
                                        editorDate = activity.watchedAt
                                        editor = PlaybillWatchDateEditorRequest(
                                            activity: activity,
                                            watchedAt: activity.watchedAt
                                        )
                                    } label: {
                                        Label("Edit date", systemImage: "calendar")
                                    }
                                    Button(role: .destructive) {
                                        pendingRemoval = activity
                                    } label: {
                                        Label("Remove entry", systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundStyle(KinemaTheme.secondaryText)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                } header: {
                    Text(entry.displayTitle)
                } footer: {
                    Text("Watch dates affect Playbill history and statistics. Adding one does not alter your video file.")
                }
            }
            .navigationTitle("Watch history")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        presentAddEditor()
                    } label: {
                        Label("Add watch date", systemImage: "calendar.badge.plus")
                    }
                }
            }
            .onAppear {
                reload()
                guard startAdding, !didPresentInitialEditor else { return }
                didPresentInitialEditor = true
                presentAddEditor()
            }
            .confirmationDialog(
                "Remove watch entry?",
                isPresented: Binding(
                    get: { pendingRemoval != nil },
                    set: { if !$0 { pendingRemoval = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Remove watch entry", role: .destructive) {
                    if let activity = pendingRemoval {
                        _ = PlaybillStore.removeActivity(id: activity.id)
                    }
                    pendingRemoval = nil
                    reload()
                    onChanged()
                }
                Button(KinemaCopy.cancel, role: .cancel) { pendingRemoval = nil }
            }
            .sheet(item: $editor) { request in
                NavigationStack {
                    Form {
                        DatePicker(
                            KinemaCopy.playbillWatchedDate,
                            selection: $editorDate,
                            in: earliestDate...Date(),
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        Section {
                            Text("Power user option · record the actual date without playing the episode.")
                                .font(KinemaType.metadata)
                                .foregroundStyle(KinemaTheme.secondaryText)
                        }
                    }
                    .navigationTitle(request.activity == nil ? "Add watch date" : KinemaCopy.playbillEditWatchedDate)
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(KinemaCopy.cancel) { editor = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(request.activity == nil ? "Add" : KinemaCopy.playbillSaveDate) {
                                save(request)
                            }
                        }
                    }
                }
                #if os(macOS)
                .frame(minWidth: 360)
                #endif
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }

    private func presentAddEditor() {
        let proposed = max(earliestDate, Date())
        editorDate = min(proposed, Date())
        editor = PlaybillWatchDateEditorRequest(activity: nil, watchedAt: editorDate)
    }

    private func save(_ request: PlaybillWatchDateEditorRequest) {
        if let activity = request.activity {
            _ = PlaybillStore.updateActivity(id: activity.id, watchedAt: editorDate)
        } else {
            _ = PlaybillStore.upsertCatalog(entry)
            _ = PlaybillStore.logWatch(targetID: entry.id, watchedAt: editorDate, source: .manual)
        }
        editor = nil
        reload()
        onChanged()
    }

    private func reload() {
        history = PlaybillStore.activities(for: entry.id)
    }
}

private struct PlaybillEpisodeCatchUpRequest: Identifiable {
    let id = UUID()
    let season: Int
    let episode: Int
    let episodeID: String
    let priorCount: Int
}

private struct PlaybillUndoToast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let snapshot: PlaybillWatchRemovalSnapshot
}

private struct PlaybillUndoToastView: View {
    let toast: PlaybillUndoToast
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(toast.message)
                .font(KinemaType.labelStrong)
                .foregroundStyle(KinemaTheme.paper)
                .lineLimit(2)

            Spacer(minLength: 12)

            Button("Undo", action: undo)
                .font(KinemaType.controlLabel)
                .buttonStyle(.borderedProminent)
                .tint(KinemaTheme.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.7), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.25), radius: 18, y: 10)
    }
}
