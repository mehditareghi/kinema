import SwiftUI
import KinemaPlaybill
import KinemaCore
import KinemaMedia
#if os(iOS) || os(macOS)
import UniformTypeIdentifiers
#endif
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif

enum PlaybillSection: String, CaseIterable, Identifiable {
    case timeline
    case air
    case diary
    case stats
    case lists
    case discover

    var id: String { rawValue }

    var title: String {
        switch self {
        case .timeline: return KinemaCopy.playbillTimeline
        case .air: return "On the air"
        case .diary: return "My Playbill"
        case .lists: return KinemaCopy.playbillLists
        case .discover: return KinemaCopy.playbillDiscover
        case .stats: return "My Reel"
        }
    }

    /// Compact tab label for phone chrome.
    var shortTitle: String {
        switch self {
        case .timeline: return "Up next"
        case .air: return "Air"
        case .diary: return "Library"
        case .stats: return "Reel"
        case .lists: return "Lists"
        case .discover: return "Discover"
        }
    }

    var subtitle: String {
        switch self {
        case .timeline: return "Your next episodes, ordered by what you watched last."
        case .air: return "What just dropped, and what’s airing next."
        case .diary: return "Everything you follow, grouped by where it stands—not by individual episode."
        case .lists: return "Watchlists and collections, made for choosing what comes next."
        case .discover: return KinemaCopy.playbillDiscoverSubtitle
        case .stats: return "Audience pulse, year calendar, and a date-ranged chapter of your watching."
        }
    }

    var icon: String {
        switch self {
        case .timeline: return "play.fill"
        case .air: return "calendar"
        case .diary: return "rectangle.stack.fill"
        case .lists: return "list.bullet.rectangle"
        case .discover: return "sparkles"
        case .stats: return "chart.bar.fill"
        }
    }
}

enum PlaybillRoute: Hashable {
    case title(CatalogEntry, UUID?)
    case show(CatalogEntry)
    case list(UUID)
}

extension TrackedShowStatus {
    var label: String {
        switch self {
        case .watching: return "Watching"
        case .planToWatch: return "Watch later"
        case .waiting: return "Waiting for more"
        case .completed: return "Completed"
        case .dropped: return "Dropped"
        }
    }

    var icon: String {
        switch self {
        case .watching: return "play.circle.fill"
        case .planToWatch: return "bookmark.fill"
        case .waiting: return "clock.badge.checkmark.fill"
        case .completed: return "checkmark.circle.fill"
        case .dropped: return "minus.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .watching: return KinemaTheme.accent
        case .planToWatch: return KinemaTheme.brass
        case .waiting: return .blue
        case .completed: return .green
        case .dropped: return KinemaTheme.secondaryText
        }
    }
}

public struct PlaybillView: View {
    @Bindable var viewModel: PlayerViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var section: PlaybillSection = .timeline
    @State private var configured = PlaybillPreferencesStore.isConfigured
    @State private var connectivity = PlaybillConnectivity.shared
    @State private var pendingIdentificationCount = 0
    @State private var newEpisodeCount = 0
    @State private var badgeRefreshTask: Task<Void, Never>?
    @State private var syncErrorMessage: String?
    @State private var syncPendingCount = 0
    @State private var syncSignedIn = false
    @State private var statusToken: UUID?
    @State private var showFromAlert: CatalogEntry?

    private var accent: Color { KinemaTheme.accent }

    public init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZStack {
            KinemaBackdrop()
            content
            if let prompt = viewModel.playbillMatchPrompt {
                PlaybillMatchOverlay(
                    prompt: prompt,
                    accent: accent,
                    onConfirm: { viewModel.confirmPlaybillMatch($0) },
                    onSkip: { viewModel.skipPlaybillMatch() }
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .zIndex(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-KinemaUITestMyReel") {
                section = .stats
            }
            #endif
            refreshConfigured()
            refreshOfflineStatus()
            refreshNewEpisodeCount()
            statusToken = EventBus.shared.subscribe { event in
                switch event {
                case .playbillUpdated, .playbillSynced:
                    refreshOfflineStatus()
                    scheduleNewEpisodeBadgeRefresh()
                    PlaybillProgrammeBuilder.invalidate()
                    PlaybillScheduleBuilder.invalidate()
                    PlaybillTimelineHistoryCache.isValid = false
                case .openPlaybillAir:
                    withAnimation(.easeInOut(duration: 0.18)) { section = .air }
                default:
                    break
                }
            }
            handlePendingShowIfNeeded()
            if connectivity.isOnline {
                Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    await PendingWatchResolver.retryAll()
                }
            }
        }
        .onChange(of: viewModel.pendingPlaybillShowID) { _, _ in
            handlePendingShowIfNeeded()
        }
        .onDisappear {
            badgeRefreshTask?.cancel()
            if let statusToken { EventBus.shared.unsubscribe(statusToken) }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            masthead
            if !connectivity.isOnline || pendingIdentificationCount > 0 || !configured
                || syncErrorMessage != nil || (syncSignedIn && syncPendingCount > 0) {
                offlineStatusStrip
            }
            sectionPicker
            pageContent
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationDestination(for: PlaybillRoute.self) { route in
            destination(for: route)
        }
        .navigationDestination(item: $showFromAlert) { show in
            PlaybillShowDetailView(show: show, viewModel: viewModel)
        }
    }

    private func handlePendingShowIfNeeded() {
        guard let raw = viewModel.pendingPlaybillShowID else { return }
        viewModel.pendingPlaybillShowID = nil
        let showID = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !showID.isEmpty else { return }
        if let entry = PlaybillStore.entry(for: showID), entry.kind == .tvShow {
            withAnimation(.easeInOut(duration: 0.18)) { section = .timeline }
            showFromAlert = entry
        } else {
            withAnimation(.easeInOut(duration: 0.18)) { section = .air }
        }
    }

    private func refreshConfigured() {
        configured = PlaybillPreferencesStore.isConfigured
    }

    private func refreshOfflineStatus() {
        pendingIdentificationCount = PlaybillStore.pendingWatchResolutions().count
        syncSignedIn = KinemaAuthStore.isSignedIn
        syncErrorMessage = KinemaPlaybillSync.lastError
        syncPendingCount = KinemaPlaybillSync.pendingChangeCount
    }

    private func scheduleNewEpisodeBadgeRefresh() {
        badgeRefreshTask?.cancel()
        badgeRefreshTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            refreshNewEpisodeCount()
        }
    }

    private func refreshNewEpisodeCount() {
        newEpisodeCount = PlaybillProgrammeBuilder.newEpisodeShowIDs().count
    }

    private func sectionNewBadgeCount(_ item: PlaybillSection) -> Int {
        (item == .timeline || item == .diary) ? newEpisodeCount : 0
    }

    private var syncNeedsAttention: Bool {
        syncErrorMessage != nil || (syncSignedIn && syncPendingCount > 0)
    }

    private var offlineStatusStrip: some View {
        HStack(spacing: 9) {
            Image(systemName: !connectivity.isOnline ? "wifi.slash" : (pendingIdentificationCount > 0 || syncErrorMessage != nil ? "exclamationmark.arrow.triangle.2.circlepath" : (syncSignedIn && syncPendingCount > 0 ? "clock.arrow.circlepath" : "person.crop.circle")))
                .foregroundStyle(!connectivity.isOnline || syncErrorMessage != nil ? KinemaTheme.brass : KinemaTheme.secondaryText)
            Text(statusMessage)
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)
                .lineLimit(2)
            Spacer(minLength: 8)
            if connectivity.isOnline && pendingIdentificationCount > 0 {
                Button("Retry") { Task { await PendingWatchResolver.retryAll() } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else if connectivity.isOnline && syncNeedsAttention {
                Button(KinemaCopy.playbillRetrySync) {
                    Task {
                        try? await KinemaPlaybillSync.retrySync()
                        refreshOfflineStatus()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if !configured {
                Button("Sign in") { viewModel.openPlaybillSettings() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, pagePadding)
        .padding(.vertical, 9)
        .background(KinemaTheme.brass.opacity(0.07))
        .overlay(alignment: .bottom) {
            Rectangle().fill(KinemaTheme.hairline.opacity(0.55)).frame(height: 0.6)
        }
    }

    private var statusMessage: String {
        if !connectivity.isOnline {
            return pendingIdentificationCount > 0
                ? "Offline · saved data remains available and \(pendingIdentificationCount) watch\(pendingIdentificationCount == 1 ? "" : "es") will be identified later."
                : "Offline · showing saved Playbill data. Watching and progress still work."
        }
        if pendingIdentificationCount > 0 {
            return "\(pendingIdentificationCount) saved watch\(pendingIdentificationCount == 1 ? " needs" : "es need") title identification."
        }
        if let syncErrorMessage {
            return "\(KinemaCopy.playbillSyncFailed) · \(syncErrorMessage)"
        }
        if syncSignedIn && syncPendingCount > 0 {
            return "\(syncPendingCount) \(KinemaCopy.playbillSyncPending)."
        }
        return "Sign in to Kinema to discover and refresh titles. Saved watching data remains available."
    }

    private var isCompact: Bool { horizontalSizeClass == .compact }

    private var masthead: some View {
        Group {
            if isCompact {
                compactMasthead
            } else {
                regularMasthead
            }
        }
        .padding(.horizontal, pagePadding)
        .padding(.top, isCompact ? 10 : 22)
        .padding(.bottom, isCompact ? 8 : 18)
        .background(KinemaTheme.cardBackground.opacity(0.34))
        .overlay(alignment: .bottom) {
            Rectangle().fill(KinemaTheme.hairline.opacity(0.75)).frame(height: 0.6)
        }
    }

    /// Phone: brand strip only — section title already lives in the tab picker.
    private var compactMasthead: some View {
        HStack(spacing: 8) {
            Image(systemName: "ticket.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(KinemaTheme.brass)
                .rotationEffect(.degrees(-12))
            Text("PLAYBILL")
                .font(KinemaType.eyebrow)
                .tracking(2.0)
                .foregroundStyle(KinemaTheme.brass)
            Spacer(minLength: 8)
            Text(section.title)
                .font(KinemaType.metadataStrong)
                .foregroundStyle(KinemaTheme.paper)
                .contentTransition(.opacity)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Playbill, \(section.title)")
    }

    private var regularMasthead: some View {
        HStack(alignment: .bottom, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "ticket.fill")
                        .foregroundStyle(KinemaTheme.brass)
                        .rotationEffect(.degrees(-12))
                    Text("PLAYBILL")
                        .font(KinemaType.eyebrow)
                        .tracking(2.4)
                        .foregroundStyle(KinemaTheme.brass)
                }
                Text(section.title)
                    .font(KinemaType.pageTitle)
                    .foregroundStyle(KinemaTheme.paper)
                    .contentTransition(.numericText())
                Text(section.subtitle)
                    .font(KinemaType.label)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            Text("YOUR WATCHING LIFE")
                .font(KinemaType.eyebrow)
                .tracking(1.8)
                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.7))
                .padding(.bottom, 5)
        }
    }

    private var sectionPicker: some View {
        Group {
            if isCompact {
                compactSectionPicker
            } else {
                regularSectionPicker
            }
        }
        .background(KinemaTheme.cardBackground.opacity(0.18))
        .overlay(alignment: .bottom) {
            Rectangle().fill(KinemaTheme.hairline.opacity(0.55)).frame(height: 0.6)
        }
    }

    /// Phone: equal-width icon tabs — no horizontal scroll, no giant underlines.
    private var compactSectionPicker: some View {
        HStack(spacing: 0) {
            ForEach(PlaybillSection.allCases) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { section = item }
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.icon)
                                .font(.system(size: 15, weight: section == item ? .semibold : .regular))
                            let badgeCount = sectionNewBadgeCount(item)
                            if badgeCount > 0 {
                                Text("\(badgeCount)")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(KinemaTheme.accent, in: Capsule())
                                    .offset(x: 10, y: -6)
                            }
                        }
                        Text(item.shortTitle)
                            .font(.system(size: 10, weight: section == item ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(section == item ? KinemaTheme.paper : KinemaTheme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(section == item ? accent.opacity(0.14) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(section == item ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private var regularSectionPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(PlaybillSection.allCases) { item in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { section = item }
                    } label: {
                        VStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Label(item.title, systemImage: item.icon)
                                    .font(section == item ? KinemaType.labelStrong : KinemaType.label)
                                    .foregroundStyle(section == item ? KinemaTheme.paper : KinemaTheme.secondaryText)
                                let badgeCount = sectionNewBadgeCount(item)
                                if badgeCount > 0 {
                                    Text("\(badgeCount) new")
                                        .font(KinemaType.microBold)
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(KinemaTheme.accent, in: Capsule())
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            Rectangle()
                                .fill(section == item ? accent : Color.clear)
                                .frame(height: 2)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(section == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, pagePadding)
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        Group {
            switch section {
            case .timeline:
                PlaybillTimelineTab(viewModel: viewModel)
            case .air:
                PlaybillOnTheAirTab()
            case .stats:
                PlaybillStatsSection()
            case .discover:
                PlaybillDiscoverTab(viewModel: viewModel)
            default:
                ScrollView {
                    sectionContent
                        .padding(.horizontal, pagePadding)
                        .padding(.top, isCompact ? 12 : 24)
                        .padding(.bottom, 36)
                }
                .scrollContentBackground(.hidden)
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
            }
        }
        .id(section)
        .transition(.opacity.combined(with: .move(edge: .trailing)))
        .animation(.easeInOut(duration: 0.2), value: section)
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch section {
        case .timeline, .air: EmptyView()
        case .diary: PlaybillMyPlaybillProfileSection(viewModel: viewModel)
        case .lists: PlaybillListsSection(viewModel: viewModel, horizontalSizeClass: horizontalSizeClass)
        case .discover, .stats: EmptyView()
        }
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
        case let .list(id):
            if let list = PlaybillStore.list(id: id) {
                PlaybillListDetailView(list: list, viewModel: viewModel, horizontalSizeClass: horizontalSizeClass)
            } else {
                ContentUnavailableView("List unavailable", systemImage: "list.bullet.rectangle")
            }
        }
    }

    private var pagePadding: CGFloat {
        horizontalSizeClass == .compact ? 18 : 28
    }
}

@MainActor
private enum PlaybillTimelineHistoryCache {
    static var days: [PlaybillTimelineSection] = []
    static var isValid = false
}

struct PlaybillTimelineTab: View {
    @Bindable var viewModel: PlayerViewModel
    @State private var sections: [PlaybillProgrammeSection] = []
    @State private var historyDays: [PlaybillTimelineSection] = []
    @State private var isLoading = true
    @State private var manualRefreshError: String?
    @State private var connectivity = PlaybillConnectivity.shared
    @State private var continuingDays = PlaybillProgrammeBuilder.defaultContinuingDays
    @State private var playbillToken: UUID?
    @State private var feedSyncTask: Task<Void, Never>?

    @MainActor
    init(viewModel: PlayerViewModel) {
        self.viewModel = viewModel
        let snapshot = PlaybillProgrammeBuilder.cachedSnapshot()
        let history = PlaybillTimelineHistoryCache.isValid
            ? PlaybillTimelineHistoryCache.days
            : []
        _sections = State(initialValue: snapshot?.sections ?? [])
        _historyDays = State(initialValue: history)
        _continuingDays = State(
            initialValue: snapshot?.continuingDays ?? PlaybillProgrammeBuilder.defaultContinuingDays
        )
        _isLoading = State(
            initialValue: (snapshot?.sections.isEmpty ?? true) && history.isEmpty
        )
    }

    private var isEmpty: Bool {
        !isLoading && sections.allSatisfy(\.items.isEmpty) && historyDays.isEmpty
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if isLoading && sections.isEmpty && historyDays.isEmpty {
                    loadingProgramme
                } else if isEmpty {
                    if !connectivity.isOnline {
                        offlineEmptyTimeline
                    } else {
                        emptyTimeline
                    }
                } else {
                    if let manualRefreshError {
                        refreshNotice(manualRefreshError)
                    }
                    if !sections.allSatisfy(\.items.isEmpty) {
                        PlaybillProgrammeTimeline(
                            sections: sections,
                            viewModel: viewModel,
                            onMarked: { refreshProgrammeLocally() }
                        )
                    }

                    if !historyDays.isEmpty {
                        PlaybillRecentlyWatchedSection(days: historyDays)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 18)
            .padding(.bottom, 44)
            .animation(.spring(response: 0.45, dampingFraction: 0.88), value: sections.map(\.id))
            .animation(
                .spring(response: 0.45, dampingFraction: 0.88),
                value: sections.flatMap(\.items).map { "\($0.id)|\($0.nextEpisode.id)" }
            )
            .animation(.spring(response: 0.45, dampingFraction: 0.88), value: historyDays.map(\.id))
        }
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .refreshable { await loadProgramme(forceNetwork: true, userInitiated: true) }
        .task { await loadProgramme(forceNetwork: false) }
        .onAppear {
            playbillToken = EventBus.shared.subscribe { event in
                switch event {
                case .playbillUpdated:
                    refreshProgrammeLocally()
                    PlaybillProgrammeBuilder.invalidate()
                    reloadProgrammeDebounced()
                case .playbillSynced:
                    // Push landed — server-ranked sections can now catch up.
                    PlaybillProgrammeBuilder.invalidate()
                    reloadProgrammeDebounced()
                default:
                    break
                }
            }
        }
        .onDisappear {
            feedSyncTask?.cancel()
            if let playbillToken { EventBus.shared.unsubscribe(playbillToken) }
        }
    }

    private var loadingProgramme: some View {
        PlaybillTimelineSkeleton(padded: false)
    }

    private func refreshNotice(_ message: String) -> some View {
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

    private var offlineEmptyTimeline: some View {
        Label(
            "Connect to load Up next. Saved Playbill data remains available offline.",
            systemImage: "wifi.slash"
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

    private var emptyTimeline: some View {
        VStack(spacing: 14) {
            Text(KinemaCopy.playbillTimelineEmptyTitle)
                .font(KinemaType.cardTitle)
                .foregroundStyle(KinemaTheme.paper)
            Text(KinemaCopy.playbillTimelineEmptyMessage)
                .font(KinemaType.label)
                .foregroundStyle(KinemaTheme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }

    private func loadProgramme(forceNetwork: Bool, userInitiated: Bool = false) async {
        if sections.isEmpty && historyDays.isEmpty {
            // Let the skeleton paint one frame before building the cached snapshot.
            await Task.yield()
        }
        if sections.isEmpty {
            // Paint synchronously from memory/disk cache (or local Playbill) so
            // switching to the tab never flashes or forces a network round-trip.
            let snapshot = PlaybillProgrammeBuilder.snapshot(continuingDays: continuingDays)
            sections = snapshot.sections
            continuingDays = snapshot.continuingDays
            refreshHistory()
            if !snapshot.sections.isEmpty { isLoading = false }
        }
        if historyDays.isEmpty {
            refreshHistory()
        }

        let shouldRefresh = forceNetwork || PlaybillProgrammeBuilder.needsRefresh(
            continuingDays: continuingDays
        )
        guard shouldRefresh, forceNetwork || connectivity.isOnline else {
            isLoading = false
            return
        }
        if sections.isEmpty { isLoading = true }

        if KinemaAuthStore.isSignedIn {
            await PlaybillShowProgress.reconcileTrackedShowsIfNeeded()
        }
        let (payload, source) = await PlaybillProgrammeBuilder.load(
            continuingDays: continuingDays,
            forceNetwork: forceNetwork
        )
        guard !Task.isCancelled else { return }
        if userInitiated {
            manualRefreshError = source == .network
                ? nil
                : "Couldn’t refresh Up next. Showing saved rows."
        } else if source == .network {
            manualRefreshError = nil
        }
        continuingDays = payload.continuingDays
        let next = payload.sections
        let sameIDs = sections.map(\.id) == next.map(\.id)
            && sections.flatMap(\.items).map { "\($0.id)|\($0.nextEpisode.id)" }
                == next.flatMap(\.items).map { "\($0.id)|\($0.nextEpisode.id)" }
            && sections.flatMap(\.items).map(\.nextEpisode.posterPath) == next.flatMap(\.items).map(\.nextEpisode.posterPath)
        if sameIDs {
            sections = next
        } else {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                sections = next
            }
        }
        refreshHistory()
        isLoading = false
        if source == .network {
            await PlaybillWidgetSnapshotPublisher.publish()
        }
    }

    /// Apply local watch facts immediately so the stamped card is replaced by
    /// the next episode (or removed) without waiting for the Kinema round-trip.
    private func refreshProgrammeLocally() {
        let local = PlaybillProgrammeBuilder.buildLocal(continuingDays: continuingDays)
        let current = PlaybillProgrammePayload(continuingDays: continuingDays, sections: sections)
        let merged = PlaybillProgrammeBuilder.merge(server: current, local: local)
        if merged.sections != sections {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                sections = merged.sections
            }
        }
        refreshHistory()
    }

    private func refreshHistory() {
        let days = PlaybillTimelineBuilder.buildContinueAndHistory(limitHistory: 40)
            .filter { $0.kind == .history }
        historyDays = days
        PlaybillTimelineHistoryCache.days = days
        PlaybillTimelineHistoryCache.isValid = true
    }

    private func reloadProgrammeDebounced() {
        feedSyncTask?.cancel()
        feedSyncTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await loadProgramme(forceNetwork: false)
        }
    }
}


struct PlaybillListsSection: View {
    @Bindable var viewModel: PlayerViewModel
    var horizontalSizeClass: UserInterfaceSizeClass?
    @State private var lists: [PlaybillList] = []
    @State private var watchLaterEntries: [PlaybillListEntry] = []
    @State private var rankedWatchLaterIDs: [String] = []
    @State private var lastRankingSignature = ""
    @State private var isRankingLoading = false
    @State private var refreshID = UUID()
    @State private var hasLoadedLists = false
    @State private var playbillToken: UUID?
    @State private var showCreateList = false
    @State private var newListName = ""

    private var accent: Color { KinemaTheme.accent }

    var body: some View {
        Group {
            if !hasLoadedLists {
                PlaybillListsSkeleton()
            } else {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .center, spacing: 16) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Choose with intention")
                                .font(KinemaType.cardTitle)
                                .foregroundStyle(KinemaTheme.paper)
                            Text("Watch Later is your queue. Lists are smaller collections for a mood, person, or occasion.")
                                .font(KinemaType.metadata)
                                .foregroundStyle(KinemaTheme.secondaryText)
                        }
                        Spacer()
                        Button {
                            newListName = ""
                            showCreateList = true
                        } label: {
                            Label(KinemaCopy.playbillCreateList, systemImage: "plus")
                                .font(KinemaType.controlLabel)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                    }

                    if !watchLaterEntries.isEmpty {
                        watchLaterQueue
                    }

                    if lists.isEmpty && watchLaterEntries.isEmpty {
                        emptyLists
                    } else if !lists.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            KinemaSectionTitle("Your lists", systemImage: "square.stack.3d.up")
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: 12)], spacing: 12) {
                                ForEach(lists) { list in
                                    NavigationLink(value: PlaybillRoute.list(list.id)) {
                                        PlaybillCollectionCard(list: list, accent: accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
        .id(refreshID)
        .onAppear {
            if playbillToken == nil {
                playbillToken = EventBus.shared.subscribe { event in
                    switch event {
                    case .playbillUpdated:
                        reload()
                        Task { await loadTasteRanking() }
                    case .discoverFeedbackChanged:
                        reload()
                        Task { await loadTasteRanking(force: true) }
                    default:
                        break
                    }
                }
            }
            if !hasLoadedLists {
                Task { @MainActor in
                    await Task.yield()
                    reload()
                    hasLoadedLists = true
                    await loadTasteRanking()
                }
            } else {
                reload()
                Task { await loadTasteRanking() }
            }
        }
        .onDisappear {
            if let playbillToken { EventBus.shared.unsubscribe(playbillToken) }
        }
        .sheet(isPresented: $showCreateList) {
            NavigationStack {
                Form {
                    TextField(KinemaCopy.playbillListNamePlaceholder, text: $newListName)
                }
                .navigationTitle(KinemaCopy.playbillCreateList)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(KinemaCopy.cancel) { showCreateList = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(KinemaCopy.save) {
                            let trimmed = newListName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            _ = PlaybillStore.createList(name: trimmed)
                            showCreateList = false
                            reload()
                        }
                        .disabled(newListName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 300)
            #endif
        }
    }

    private var watchLaterQueue: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                KinemaSectionTitle("Watch later", systemImage: "bookmark.fill")
                Spacer()
                if let watchlist = PlaybillStore.lists().first(where: { $0.systemKind == .watchlist }) {
                    NavigationLink(value: PlaybillRoute.list(watchlist.id)) {
                        Text("See all \(watchLaterEntries.count)")
                            .font(KinemaType.controlLabel)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Your decision queue, ranked by your Playbill taste when available.")
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)

            VStack(spacing: 0) {
                ForEach(Array(orderedWatchLaterEntries.prefix(5))) { item in
                    NavigationLink(value: route(for: item.entry)) {
                        PlaybillQueueRow(entry: item.entry, addedAt: item.item.addedAt)
                    }
                    .buttonStyle(.plain)
                    if item.id != orderedWatchLaterEntries.prefix(5).last?.id {
                        Divider().padding(.leading, 84).overlay(KinemaTheme.hairline.opacity(0.4))
                    }
                }
            }
            .background(KinemaTheme.cardBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(KinemaTheme.hairline.opacity(0.62), lineWidth: 0.6)
            }
        }
    }

    private var orderedWatchLaterEntries: [PlaybillListEntry] {
        guard !rankedWatchLaterIDs.isEmpty else { return watchLaterEntries }
        let rank = Dictionary(
            rankedWatchLaterIDs.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        return watchLaterEntries.sorted { lhs, rhs in
            let lhsRank = rank[lhs.entry.id] ?? Int.max
            let rhsRank = rank[rhs.entry.id] ?? Int.max
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            return lhs.item.addedAt > rhs.item.addedAt
        }
    }

    private func loadTasteRanking(force: Bool = false) async {
        guard PlaybillPreferencesStore.isConfigured else { return }
        guard !watchLaterEntries.isEmpty else {
            rankedWatchLaterIDs = []
            lastRankingSignature = ""
            return
        }
        let signature = watchLaterEntries
            .map { "\($0.entry.id):\($0.item.addedAt.timeIntervalSince1970)" }
            .sorted()
            .joined(separator: "|")
        guard force || signature != lastRankingSignature else { return }
        guard !isRankingLoading else { return }
        isRankingLoading = true
        defer { isRankingLoading = false }
        guard let sections = try? await TMDBClient.personalizedDiscover(limit: 20),
              let section = sections.first(where: { $0.id == "watchlistForYou" })
        else { return }
        rankedWatchLaterIDs = section.items.map(\.id)
        lastRankingSignature = signature
    }

    private var emptyLists: some View {
        VStack(spacing: 14) {
            Text(KinemaCopy.playbillListsEmptyTitle)
                .font(KinemaType.cardTitle)
                .foregroundStyle(KinemaTheme.paper)
            Text(KinemaCopy.playbillListsEmptyMessage)
                .font(KinemaType.label)
                .foregroundStyle(KinemaTheme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }

    private func reload() {
        let allLists = PlaybillStore.lists()
        lists = allLists.filter { $0.systemKind == nil }
        if let watchlist = allLists.first(where: { $0.systemKind == .watchlist }) {
            watchLaterEntries = PlaybillStore.listEntries(for: watchlist.id)
        } else {
            watchLaterEntries = []
        }
        refreshID = UUID()
    }

    private func route(for entry: CatalogEntry) -> PlaybillRoute {
        entry.kind == .tvShow ? .show(entry) : .title(entry, nil)
    }
}

struct PlaybillQueueRow: View {
    let entry: CatalogEntry
    let addedAt: Date

    var body: some View {
        HStack(spacing: 12) {
            PlaybillPosterThumb(path: entry.posterPath ?? entry.backdropPath, kind: entry.kind, aspectOverride: PlaybillPosterLayout.posterAspect)
                .frame(width: 42, height: 63)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)
                    .lineLimit(1)
                Text("\(entry.kind == .movie ? "Film" : "Series") · added \(addedAt.formatted(.relative(presentation: .named)))")
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.55))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

struct PlaybillCollectionCard: View {
    let list: PlaybillList
    let accent: Color

    private var entries: [PlaybillListEntry] { PlaybillStore.listEntries(for: list.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom, spacing: -14) {
                ForEach(Array(entries.prefix(3).enumerated()), id: \.element.id) { index, item in
                    PlaybillPosterThumb(path: item.entry.posterPath ?? item.entry.backdropPath, kind: item.entry.kind, aspectOverride: PlaybillPosterLayout.posterAspect)
                        .frame(width: 46, height: 69)
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(KinemaTheme.cardBackground, lineWidth: 2)
                        }
                        .zIndex(Double(3 - index))
                }
                if entries.isEmpty {
                    Image(systemName: "plus")
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .frame(width: 46, height: 69)
                        .background(KinemaTheme.raisedBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(KinemaTheme.secondaryText)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(list.name)
                    .font(KinemaType.cardTitle)
                    .foregroundStyle(KinemaTheme.paper)
                Text("\(entries.count) title\(entries.count == 1 ? "" : "s") · updated \(list.updatedAt.formatted(.relative(presentation: .named)))")
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }
        }
        .padding(14)
        .background(KinemaTheme.cardBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.62), lineWidth: 0.6)
        }
    }
}

struct PlaybillListRow: View {
    let list: PlaybillList
    let accent: Color

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: list.systemKind == .watchlist ? "bookmark.fill" : list.systemKind == .tracking ? "tv.fill" : "list.bullet")
                .font(.system(size: 20))
                .foregroundStyle(accent)
                .frame(width: 36)

            VStack(alignment: .leading, spacing: 4) {
                Text(list.name)
                    .font(KinemaType.posterTitle)
                    .foregroundStyle(KinemaTheme.paper)
                Text("\(PlaybillStore.listEntries(for: list.id).count) titles")
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .foregroundStyle(KinemaTheme.secondaryText)
        }
        .padding(14)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.78), lineWidth: 0.6)
        }
    }
}

struct PlaybillListDetailView: View {
    let list: PlaybillList
    @Bindable var viewModel: PlayerViewModel
    var horizontalSizeClass: UserInterfaceSizeClass?
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [PlaybillListEntry] = []
    @State private var filter: PlaybillListFilter = .all
    @State private var sort: PlaybillListSort = .recentlyAdded
    @State private var tasteRanking: [String] = []
    @State private var showRename = false
    @State private var renamedListName = ""
    @State private var confirmsDeleteList = false
    @State private var pendingListItemRemoval: PlaybillListEntry?

    private var accent: Color { KinemaTheme.accent }

    var body: some View {
        ZStack {
            KinemaBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    listControls
                    if displayedEntries.isEmpty {
                    Text(KinemaCopy.playbillListsEmptyMessage)
                        .font(KinemaType.label)
                        .foregroundStyle(KinemaTheme.secondaryText)
                        .padding(.vertical, 40)
                        .frame(maxWidth: .infinity)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(displayedEntries) { entry in
                            NavigationLink(value: route(for: entry)) {
                                    PlaybillListTitleRow(entry: entry.entry, addedAt: entry.item.addedAt)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    pendingListItemRemoval = entry
                                } label: {
                                    Label(KinemaCopy.playbillRemoveFromList, systemImage: "trash")
                                }
                            }
                                if entry.id != displayedEntries.last?.id {
                                    Divider().padding(.leading, 90).overlay(KinemaTheme.hairline.opacity(0.4))
                                }
                            }
                        }
                        .background(KinemaTheme.cardBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(KinemaTheme.hairline.opacity(0.62), lineWidth: 0.6)
                        }
                    }
                }
                .padding(24)
            }
        }
        .navigationTitle(list.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if !list.isSystem {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            renamedListName = list.name
                            showRename = true
                        } label: {
                            Label("Rename list", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            confirmsDeleteList = true
                        } label: {
                            Label("Delete list", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .onAppear { reload() }
        .task { await loadTasteRanking() }
        .sheet(isPresented: $showRename) {
            NavigationStack {
                Form {
                    TextField("List name", text: $renamedListName)
                }
                .navigationTitle("Rename list")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(KinemaCopy.cancel) { showRename = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(KinemaCopy.save) {
                            let trimmed = renamedListName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            PlaybillStore.renameList(id: list.id, name: trimmed)
                            showRename = false
                        }
                        .disabled(renamedListName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 320)
            #endif
        }
        .confirmationDialog(
            "Remove from list?",
            isPresented: Binding(
                get: { pendingListItemRemoval != nil },
                set: { if !$0 { pendingListItemRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(KinemaCopy.playbillRemoveFromList, role: .destructive) {
                if let entry = pendingListItemRemoval {
                    PlaybillStore.removeFromList(listID: list.id, targetID: entry.entry.id)
                    reload()
                }
                pendingListItemRemoval = nil
            }
            Button(KinemaCopy.cancel, role: .cancel) {
                pendingListItemRemoval = nil
            }
        } message: {
            if let entry = pendingListItemRemoval {
                Text("\"\(entry.entry.title)\" will be removed from \(list.name). Your Playbill stays intact.")
            }
        }
        .confirmationDialog(
            "Delete list?",
            isPresented: $confirmsDeleteList,
            titleVisibility: .visible
        ) {
            Button("Delete list", role: .destructive) {
                PlaybillStore.deleteList(id: list.id)
                dismiss()
            }
            Button(KinemaCopy.cancel, role: .cancel) {}
        } message: {
            Text("\"\(list.name)\" and its items will be deleted. Titles in your Playbill are not affected.")
        }
    }

    private var displayedEntries: [PlaybillListEntry] {
        let filtered = entries.filter { item in
            switch filter {
            case .all: return true
            case .films: return item.entry.kind == .movie
            case .series: return item.entry.kind == .tvShow
            }
        }
        switch sort {
        case .forYou:
            let rank = Dictionary(
                tasteRanking.enumerated().map { ($0.element, $0.offset) },
                uniquingKeysWith: { first, _ in first }
            )
            return filtered.sorted { lhs, rhs in
                let lhsRank = rank[lhs.entry.id] ?? Int.max
                let rhsRank = rank[rhs.entry.id] ?? Int.max
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                return lhs.item.addedAt > rhs.item.addedAt
            }
        case .recentlyAdded: return filtered.sorted { $0.item.addedAt > $1.item.addedAt }
        case .title: return filtered.sorted { $0.entry.title.localizedStandardCompare($1.entry.title) == .orderedAscending }
        case .year: return filtered.sorted { ($0.entry.year ?? 0) > ($1.entry.year ?? 0) }
        }
    }

    private var availableSorts: [PlaybillListSort] {
        PlaybillListSort.allCases.filter { $0 != .forYou || list.systemKind == .watchlist }
    }

    private func loadTasteRanking() async {
        guard list.systemKind == .watchlist, PlaybillPreferencesStore.isConfigured else { return }
        guard let sections = try? await TMDBClient.personalizedDiscover(limit: 20),
              let section = sections.first(where: { $0.id == "watchlistForYou" })
        else { return }
        tasteRanking = section.items.map(\.id)
        if sort == .recentlyAdded {
            sort = .forYou
        }
    }

    private var listControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(entries.count) title\(entries.count == 1 ? "" : "s")")
                    .font(KinemaType.metadataStrong)
                    .foregroundStyle(KinemaTheme.secondaryText)
                Spacer()
                Menu {
                    ForEach(availableSorts) { option in
                        Button {
                            sort = option
                        } label: {
                            Label(option.title, systemImage: sort == option ? "checkmark" : option.icon)
                        }
                    }
                } label: {
                    Label(sort.title, systemImage: "arrow.up.arrow.down")
                        .font(KinemaType.controlLabel)
                }
                .buttonStyle(.bordered)
            }

            Picker("Filter", selection: $filter) {
                ForEach(PlaybillListFilter.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private func route(for entry: PlaybillListEntry) -> PlaybillRoute {
        if entry.entry.kind == .tvShow {
            return .show(entry.entry)
        }
        return .title(entry.entry, nil)
    }

    private func reload() {
        entries = PlaybillStore.listEntries(for: list.id)
    }
}

private enum PlaybillListFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case films = "Films"
    case series = "Series"
    var id: String { rawValue }
}

private enum PlaybillListSort: String, CaseIterable, Identifiable {
    case forYou
    case recentlyAdded
    case title
    case year
    var id: String { rawValue }
    var title: String {
        switch self {
        case .forYou: return "For you"
        case .recentlyAdded: return "Recently added"
        case .title: return "Title"
        case .year: return "Release year"
        }
    }
    var icon: String {
        switch self {
        case .forYou: return "sparkles"
        case .recentlyAdded: return "clock"
        case .title: return "textformat"
        case .year: return "calendar"
        }
    }
}

private struct PlaybillListTitleRow: View {
    let entry: CatalogEntry
    let addedAt: Date

    var body: some View {
        HStack(spacing: 12) {
            PlaybillPosterThumb(path: entry.posterPath ?? entry.backdropPath, kind: entry.kind, aspectOverride: PlaybillPosterLayout.posterAspect)
                .frame(width: 42, height: 63)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(entry.kind == .movie ? "Film" : "Series")
                    if let year = entry.year { Text("· \(year)") }
                    Text("· Added \(addedAt.formatted(date: .abbreviated, time: .omitted))")
                }
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.55))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

// MARK: - My Playbill

private func playbillWatchedEpisodesByShow(
    db: PlaybillDatabase,
    trackedShows: [TrackedShow],
    fullActivities: [WatchActivity]
) -> [String: [WatchActivity]] {
    let shows = trackedShows.compactMap { tracked -> CatalogEntry? in
        guard let show = db.catalog[tracked.targetID], show.kind == .tvShow else { return nil }
        return show
    }
    guard !shows.isEmpty else { return [:] }

    var showIDsByTMDBID: [Int: Set<String>] = [:]
    var showIDsByTitleKey: [String: Set<String>] = [:]
    for show in shows {
        showIDsByTMDBID[show.tmdbID, default: []].insert(show.id)
        let key = MediaSeriesOrganizer.showKey(forTitle: show.title)
        showIDsByTitleKey[key, default: []].insert(show.id)
    }

    var titleMatchCache: [String: Set<String>] = [:]
    func titleMatchedShowIDs(for episode: CatalogEntry) -> Set<String> {
        let episodeTitleKey = MediaSeriesOrganizer.showKey(forTitle: episode.title)
        if let cached = titleMatchCache[episodeTitleKey] { return cached }
        let matches = showIDsByTitleKey[episodeTitleKey] ?? []
        titleMatchCache[episodeTitleKey] = matches
        return matches
    }

    var grouped: [String: [WatchActivity]] = [:]
    for activity in fullActivities {
        guard let episode = db.catalog[activity.targetID], episode.kind == .episode else { continue }
        var showIDs = Set<String>()
        if let parentShowID = episode.parentShowID,
           db.catalog[parentShowID]?.kind == .tvShow {
            showIDs.insert(parentShowID)
        }
        for showID in showIDsByTMDBID[episode.tmdbID, default: []] {
            showIDs.insert(showID)
        }
        if showIDs.isEmpty, episode.parentShowID == nil, episode.tmdbID <= 0 {
            for showID in titleMatchedShowIDs(for: episode) {
                showIDs.insert(showID)
            }
        }
        for showID in showIDs {
            grouped[showID, default: []].append(activity)
        }
    }
    return grouped
}

struct PlaybillMyPlaybillProfileSection: View {
    @Bindable var viewModel: PlayerViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var shelves: [MyPlaybillShelf] = []
    @State private var mediaKind: MyPlaybillMediaKind = .series
    @State private var sort: MyPlaybillSort = .recent
    @State private var pendingIdentifications: [PendingWatchResolution] = []
    @State private var hasLoadedProfile = false
    @State private var playbillToken: UUID?

    private let columns = [GridItem(.adaptive(minimum: 320, maximum: 560), spacing: 12)]

    var body: some View {
        Group {
            if !hasLoadedProfile {
                PlaybillMyPlaybillSkeleton()
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    if !pendingIdentifications.isEmpty {
                        pendingSection
                        Divider().overlay(KinemaTheme.hairline.opacity(0.42))
                    }
                    header
                    if visibleShelves.isEmpty {
                        emptyState
                    } else {
                        ForEach(Array(visibleShelves.enumerated()), id: \.element.id) { index, shelf in
                            shelfSection(shelf)
                            if index < visibleShelves.count - 1 {
                                Divider().overlay(KinemaTheme.hairline.opacity(0.42))
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            if playbillToken == nil {
                playbillToken = EventBus.shared.subscribe { event in
                    switch event {
                    case .playbillUpdated, .watchProgressUpdated: reload()
                    default: break
                    }
                }
            }
            if !hasLoadedProfile {
                Task { @MainActor in
                    await Task.yield()
                    reload()
                    hasLoadedProfile = true
                }
            } else {
                reload()
            }
        }
        .onDisappear {
            if let playbillToken { EventBus.shared.unsubscribe(playbillToken) }
        }
        .task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await refreshDerivedStates()
        }
    }

    private var visibleShelves: [MyPlaybillShelf] {
        shelves
            .filter { $0.kind.mediaKind == mediaKind && !$0.items.isEmpty }
            .map { MyPlaybillShelf(kind: $0.kind, items: sorted($0.items)) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                KinemaSectionTitle("Your titles", systemImage: "rectangle.stack.fill")
                Spacer(minLength: 8)
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(MyPlaybillSort.allCases) { option in
                            Label(option.label, systemImage: option.icon).tag(option)
                        }
                    }
                } label: {
                    Label(sort.label, systemImage: "arrow.up.arrow.down")
                        .font(KinemaType.metadataStrong)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if horizontalSizeClass != .compact {
                Text("What is active, saved, caught up, and finished—at title level.")
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }

            Picker("Media", selection: $mediaKind) {
                ForEach(MyPlaybillMediaKind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 360)
        }
    }

    private var pendingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "questionmark.circle.fill")
                    .foregroundStyle(KinemaTheme.brass)
                Text("Needs Identification")
                    .font(KinemaType.cardTitle)
                    .foregroundStyle(KinemaTheme.paper)
                Spacer()
                Text("\(pendingIdentifications.count)")
                    .font(KinemaType.metadataBold)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }
            Text("These watches are safely stored. Choose a match when available; removing one discards only this unresolved Playbill record.")
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)

            VStack(spacing: 0) {
                ForEach(pendingIdentifications) { pending in
                    HStack(spacing: 12) {
                        Image(systemName: pending.parsedEpisode == nil ? "film" : "tv")
                            .foregroundStyle(KinemaTheme.brass)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pending.mediaTitle)
                                .font(KinemaType.labelStrong)
                                .foregroundStyle(KinemaTheme.paper)
                                .lineLimit(1)
                            Text(pending.lastError ?? "Watch saved locally")
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Identify") {
                            Task { _ = await PendingWatchResolver.retry(pending) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button(role: .destructive) {
                            PlaybillStore.removePendingWatch(id: pending.id)
                            reload()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    if pending.id != pendingIdentifications.last?.id {
                        Divider().padding(.leading, 52).overlay(KinemaTheme.hairline.opacity(0.4))
                    }
                }
            }
            .background(KinemaTheme.cardBackground.opacity(0.64), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(KinemaTheme.brass.opacity(0.28), lineWidth: 0.7)
            }
        }
    }

    private func shelfSection(_ shelf: MyPlaybillShelf) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(shelf.kind.tint)
                    .frame(width: 4, height: 19)
                Image(systemName: shelf.kind.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(shelf.kind.tint)
                Text(shelf.kind.title)
                    .font(KinemaType.cardTitle)
                    .foregroundStyle(KinemaTheme.paper)
                Spacer()
                Text("\(shelf.items.count)")
                    .font(KinemaType.metadataBold)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(KinemaTheme.raisedBackground, in: Capsule())
            }

            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(shelf.items) { item in
                    titleCard(item, tint: shelf.kind.tint)
                }
            }
        }
    }

    private func titleCard(_ item: MyPlaybillItem, tint: Color) -> some View {
        NavigationLink(value: route(for: item.entry, activityID: item.activityID)) {
            HStack(spacing: 12) {
                PlaybillPosterThumb(path: item.entry.posterPath, kind: item.entry.kind, aspectOverride: PlaybillPosterLayout.posterAspect)
                    .frame(width: 44, height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.entry.title)
                            .font(KinemaType.labelStrong)
                            .foregroundStyle(KinemaTheme.paper)
                            .lineLimit(1)
                        if item.isNewEpisode {
                            Text("NEW")
                                .font(KinemaType.microBold)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(KinemaTheme.accent, in: Capsule())
                        }
                        if item.repeatCount > 1 {
                            PlaybillRepeatBadge(count: item.repeatCount, scale: .chip)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(KinemaTheme.secondaryText.opacity(0.5))
                    }
                    ProgressView(value: item.progress)
                        .progressViewStyle(.linear)
                        .tint(tint)
                        .scaleEffect(x: 1, y: 0.72, anchor: .center)
                    HStack(spacing: 6) {
                        Text(item.progressLabel)
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(item.lastActivityAt, style: .relative)
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText.opacity(0.78))
                            .lineLimit(1)
                    }
                }
            }
            .padding(11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(KinemaTheme.cardBackground.opacity(0.64), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.52), lineWidth: 0.6)
        }
    }

    private func sorted(_ items: [MyPlaybillItem]) -> [MyPlaybillItem] {
        switch sort {
        case .recent:
            items.sorted { lhs, rhs in
                if lhs.lastActivityAt != rhs.lastActivityAt { return lhs.lastActivityAt > rhs.lastActivityAt }
                return lhs.entry.title.localizedCaseInsensitiveCompare(rhs.entry.title) == .orderedAscending
            }
        case .progress:
            items.sorted { lhs, rhs in
                if lhs.progress != rhs.progress { return lhs.progress > rhs.progress }
                return lhs.lastActivityAt > rhs.lastActivityAt
            }
        case .title:
            items.sorted { $0.entry.title.localizedCaseInsensitiveCompare($1.entry.title) == .orderedAscending }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            mediaKind == .series ? "No series yet" : "No films yet",
            systemImage: mediaKind == .series ? "tv" : "film",
            description: Text(mediaKind == .series
                ? "Track or save a series to see its automatic progress here."
                : "Save, start, or watch a film to build your film Playbill.")
        )
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    private func route(for entry: CatalogEntry, activityID: UUID?) -> PlaybillRoute {
        entry.kind == .tvShow ? .show(entry) : .title(entry, activityID)
    }

    private func reload() {
        let db = PlaybillStore.rawDatabase()
        pendingIdentifications = db.pendingWatchResolutions.sorted { $0.createdAt > $1.createdAt }
        let full = db.activities.filter { $0.completion == .full }
        let watchedTargetIDs = Set(full.map(\.targetID))
        let trackedShows = db.trackedShows
        let episodeWatchesByShow = playbillWatchedEpisodesByShow(
            db: db,
            trackedShows: trackedShows,
            fullActivities: full
        )
        let newEpisodeShowIDs = PlaybillProgrammeBuilder.newEpisodeShowIDs()
        var activeRewatchByShow: [String: (episode: CatalogEntry, progress: TitlePlaybackProgress)] = [:]
        for (targetID, playback) in db.playbackProgress where playback.hasPartialResume {
            guard watchedTargetIDs.contains(targetID),
                  let episode = db.catalog[targetID],
                  episode.kind == .episode else { continue }
            // Ghost ~98% resume after finish is not a rewatch.
            if let latest = full.filter({ $0.targetID == targetID }).max(by: { $0.watchedAt < $1.watchedAt }),
               latest.watchedAt.addingTimeInterval(120) >= playback.updatedAt || playback.fraction >= 0.90 {
                continue
            }
            let showTargetID = episode.parentShowID ?? CatalogEntry.showID(episode.tmdbID)
            guard db.catalog[showTargetID]?.kind == .tvShow else { continue }
            if let existing = activeRewatchByShow[showTargetID],
               existing.progress.updatedAt >= playback.updatedAt {
                continue
            }
            activeRewatchByShow[showTargetID] = (episode, playback)
        }
        var grouped: [MyPlaybillShelfKind: [MyPlaybillItem]] = [:]

        for tracked in trackedShows {
            guard let show = db.catalog[tracked.targetID], show.kind == .tvShow else { continue }
            let episodeWatches = episodeWatchesByShow[show.id, default: []]
            let distinctWatched = PlaybillShowProgress.watchedEpisodeIDs(for: show.id).count
            let latest = episodeWatches.max { $0.watchedAt < $1.watchedAt }
            let knownTotal = max(PlaybillStore.displayEpisodeTotal(for: show), distinctWatched)
            let kind = MyPlaybillShelfKind(status: tracked.status)
            let progress: Double
            var label: String

            switch tracked.status {
            case .watching:
                progress = knownTotal > 0 ? Double(distinctWatched) / Double(knownTotal) : 0
                label = knownTotal > 0 ? "\(distinctWatched) of \(knownTotal) episodes" : "\(distinctWatched) episodes watched"
            case .planToWatch:
                progress = 0
                label = "Not started"
            case .waiting:
                progress = 1
                label = "Caught up · \(distinctWatched) episodes"
            case .completed:
                progress = 1
                label = "All \(distinctWatched) episodes watched"
            case .dropped:
                progress = knownTotal > 0 ? Double(distinctWatched) / Double(knownTotal) : 0
                label = "Stopped after \(distinctWatched) episodes"
            }

            if let rewatch = activeRewatchByShow[show.id] {
                let season = rewatch.episode.seasonNumber ?? 0
                let episode = rewatch.episode.episodeNumber ?? 0
                let code = String(format: "S%02dE%02d", season, episode)
                let percent = Int((rewatch.progress.fraction * 100).rounded())
                label = "Rewatching \(code) · \(percent)%"
            }

            grouped[kind, default: []].append(MyPlaybillItem(
                entry: show,
                progress: min(max(progress, 0), 1),
                progressLabel: label,
                lastActivityAt: activeRewatchByShow[show.id]?.progress.updatedAt
                    ?? latest?.watchedAt
                    ?? tracked.trackedAt,
                activityID: latest?.id,
                repeatCount: PlaybillStore.seriesRepeatWatchCount(for: show.id),
                isNewEpisode: newEpisodeShowIDs.contains(show.id)
            ))
        }

        if let watchlistID = db.lists.first(where: { $0.systemKind == .watchlist })?.id {
            for listItem in db.listItems where listItem.listID == watchlistID {
                guard let entry = db.catalog[listItem.targetID], entry.kind == .movie else { continue }
                grouped[.filmWatchLater, default: []].append(MyPlaybillItem(
                    entry: entry,
                    progress: 0,
                    progressLabel: "Not started",
                    lastActivityAt: listItem.addedAt,
                    activityID: nil,
                    repeatCount: 0
                ))
            }
        }

        let inProgressMovies = db.playbackProgress.compactMap { targetID, playback -> MyPlaybillItem? in
            guard playback.hasPartialResume,
                  !watchedTargetIDs.contains(targetID),
                  let entry = db.catalog[targetID], entry.kind == .movie else { return nil }
            return MyPlaybillItem(
                entry: entry,
                progress: playback.fraction,
                progressLabel: "\(Int((playback.fraction * 100).rounded()))% watched",
                lastActivityAt: playback.updatedAt,
                activityID: nil,
                repeatCount: 0
            )
        }
        grouped[.filmInProgress] = inProgressMovies
        let inProgressIDs = Set(inProgressMovies.map(\.entry.id))

        let watchedMovies = Dictionary(grouping: full.compactMap { activity -> PlaybillDiaryItem? in
            guard let entry = db.catalog[activity.targetID], entry.kind == .movie else { return nil }
            return PlaybillDiaryItem(activity: activity, entry: entry)
        }, by: { $0.entry.id })
        for (targetID, watches) in watchedMovies {
            guard let latest = watches.max(by: { $0.activity.watchedAt < $1.activity.watchedAt }) else { continue }
            let rewatchProgress = db.playbackProgress[targetID].flatMap { $0.hasPartialResume ? $0 : nil }
            let progressLabel = rewatchProgress.map {
                "Rewatching · \(Int(($0.fraction * 100).rounded()))%"
            } ?? "Watched"
            grouped[.filmWatched, default: []].append(MyPlaybillItem(
                entry: latest.entry,
                progress: 1,
                progressLabel: progressLabel,
                lastActivityAt: rewatchProgress?.updatedAt ?? latest.activity.watchedAt,
                activityID: latest.activity.id,
                repeatCount: watches.count
            ))
        }

        let watchedMovieIDs = Set(watchedMovies.keys)
        grouped[.filmWatchLater] = grouped[.filmWatchLater, default: []].filter {
            !inProgressIDs.contains($0.entry.id) && !watchedMovieIDs.contains($0.entry.id)
        }

        shelves = MyPlaybillShelfKind.allCases.map { MyPlaybillShelf(kind: $0, items: grouped[$0, default: []]) }
    }

    private func refreshDerivedStates() async {
        await Task.yield()
        if PlaybillStore.demoteIncompleteCompletedShows() > 0 {
            reload()
        }
    }
}

private enum MyPlaybillMediaKind: String, CaseIterable, Identifiable {
    case series
    case films
    var id: String { rawValue }
    var label: String { self == .series ? "Series" : "Films" }
}

private enum MyPlaybillSort: String, CaseIterable, Identifiable {
    case recent
    case progress
    case title
    var id: String { rawValue }
    var label: String {
        switch self {
        case .recent: "Recent"
        case .progress: "Progress"
        case .title: "Title"
        }
    }
    var icon: String {
        switch self {
        case .recent: "clock"
        case .progress: "chart.bar.fill"
        case .title: "textformat"
        }
    }
}

private enum MyPlaybillShelfKind: String, CaseIterable, Hashable {
    case seriesWatching, seriesWaiting, seriesWatchLater, seriesCompleted, seriesDropped
    case filmInProgress, filmWatchLater, filmWatched

    init(status: TrackedShowStatus) {
        switch status {
        case .watching: self = .seriesWatching
        case .waiting: self = .seriesWaiting
        case .planToWatch: self = .seriesWatchLater
        case .completed: self = .seriesCompleted
        case .dropped: self = .seriesDropped
        }
    }
    var mediaKind: MyPlaybillMediaKind {
        switch self {
        case .seriesWatching, .seriesWaiting, .seriesWatchLater, .seriesCompleted, .seriesDropped: .series
        case .filmInProgress, .filmWatchLater, .filmWatched: .films
        }
    }
    var title: String {
        switch self {
        case .seriesWatching: "Watching"
        case .seriesWaiting: "Waiting for More"
        case .seriesWatchLater, .filmWatchLater: "Watch Later"
        case .seriesCompleted: "Completed"
        case .seriesDropped: "Dropped"
        case .filmInProgress: "In Progress"
        case .filmWatched: "Watched"
        }
    }
    var icon: String {
        switch self {
        case .seriesWatching: "play.circle.fill"
        case .seriesWaiting: "clock.badge.checkmark.fill"
        case .seriesWatchLater, .filmWatchLater: "bookmark.fill"
        case .seriesCompleted, .filmWatched: "checkmark.circle.fill"
        case .seriesDropped: "minus.circle.fill"
        case .filmInProgress: "play.square.stack.fill"
        }
    }
    var tint: Color {
        switch self {
        case .seriesWatching, .filmInProgress: KinemaTheme.accent
        case .seriesWaiting: .blue
        case .seriesWatchLater, .filmWatchLater: KinemaTheme.brass
        case .seriesCompleted, .filmWatched: .green
        case .seriesDropped: KinemaTheme.secondaryText
        }
    }
}

private struct MyPlaybillItem: Identifiable {
    let entry: CatalogEntry
    let progress: Double
    let progressLabel: String
    let lastActivityAt: Date
    let activityID: UUID?
    let repeatCount: Int
    var isNewEpisode: Bool = false
    var id: String { entry.id }
}

private struct MyPlaybillShelf: Identifiable {
    let kind: MyPlaybillShelfKind
    let items: [MyPlaybillItem]
    var id: String { kind.rawValue }
}

/// Title-level ownership and lifecycle. This is intentionally not an episode grid:
/// episodes roll up into their parent show and activity remains a secondary record.
struct PlaybillMyPlaybillSection: View {
    @Bindable var viewModel: PlayerViewModel
    @State private var shelves: [PlaybillStateShelf] = []
    @State private var recent: [PlaybillActivityGroup] = []
    @State private var playbillToken: UUID?

    private let columns = [GridItem(.adaptive(minimum: 300, maximum: 520), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if shelves.allSatisfy({ $0.items.isEmpty }) && recent.isEmpty {
                emptyState
            } else {
                stateOverview
                if !recent.isEmpty { recentActivity }
            }
        }
        .onAppear {
            reload()
            playbillToken = EventBus.shared.subscribe { event in
                switch event {
                case .playbillUpdated, .watchProgressUpdated: reload()
                default: break
                }
            }
        }
        .onDisappear {
            if let playbillToken { EventBus.shared.unsubscribe(playbillToken) }
        }
        .task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await refreshDerivedStates()
        }
    }

    private var stateOverview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                KinemaSectionTitle("Where everything stands", systemImage: "square.grid.2x2")
                Spacer()
                Text("\(shelves.reduce(0) { $0 + $1.items.count }) titles")
                    .font(KinemaType.metadataStrong)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }

            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(shelves.filter { !$0.items.isEmpty }) { shelf in
                    stateCard(shelf)
                }
            }
        }
    }

    private func stateCard(_ shelf: PlaybillStateShelf) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: shelf.icon)
                    .foregroundStyle(shelf.tint)
                Text(shelf.title)
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)
                Spacer()
                Text("\(shelf.items.count)")
                    .font(KinemaType.metadataBold)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(KinemaTheme.raisedBackground, in: Capsule())
            }
            .padding(12)

            Divider().overlay(KinemaTheme.hairline.opacity(0.5))

            ForEach(Array(shelf.items.prefix(5))) { item in
                compactTitleRow(item)
                if item.id != shelf.items.prefix(5).last?.id {
                    Divider().padding(.leading, 80).overlay(KinemaTheme.hairline.opacity(0.35))
                }
            }

            if shelf.items.count > 5 {
                Text("+ \(shelf.items.count - 5) more")
                    .font(KinemaType.metadataStrong)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
            }
        }
        .background(KinemaTheme.cardBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.62), lineWidth: 0.6)
        }
    }

    private func compactTitleRow(_ item: PlaybillStateItem) -> some View {
        HStack(spacing: 10) {
            NavigationLink(value: route(for: item.entry, activityID: item.activityID)) {
                HStack(spacing: 10) {
                    PlaybillPosterThumb(path: item.entry.posterPath, kind: item.entry.kind, aspectOverride: PlaybillPosterLayout.posterAspect)
                        .frame(width: 34, height: 51)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(item.entry.title)
                                .font(KinemaType.labelStrong)
                                .foregroundStyle(KinemaTheme.paper)
                                .lineLimit(1)
                            if item.repeatCount > 1 {
                                PlaybillRepeatBadge(count: item.repeatCount, scale: .chip)
                            }
                        }
                        Text(item.detail)
                            .font(KinemaType.micro)
                            .foregroundStyle(KinemaTheme.secondaryText)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.5))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
    }

    private var recentActivity: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinemaSectionTitle("Recently watched", systemImage: "clock.arrow.circlepath")
            VStack(spacing: 0) {
                ForEach(recent.prefix(12)) { group in
                    NavigationLink(value: route(for: group.entry, activityID: group.activityID)) {
                        HStack(spacing: 12) {
                            PlaybillPosterThumb(path: group.entry.posterPath, kind: group.entry.kind, aspectOverride: PlaybillPosterLayout.posterAspect)
                                .frame(width: 38, height: 57)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.entry.title)
                                    .font(KinemaType.labelStrong)
                                    .foregroundStyle(KinemaTheme.paper)
                                Text(group.detail)
                                    .font(KinemaType.metadata)
                                    .foregroundStyle(KinemaTheme.secondaryText)
                            }
                            Spacer()
                            if group.repeatCount > 1 {
                                PlaybillRepeatBadge(count: group.repeatCount, scale: .chip)
                            }
                            Text(group.lastWatched, style: .relative)
                                .font(KinemaType.micro)
                                .foregroundStyle(KinemaTheme.secondaryText)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(KinemaTheme.secondaryText.opacity(0.55))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if group.id != recent.prefix(12).last?.id {
                        Divider().padding(.leading, 88).overlay(KinemaTheme.hairline.opacity(0.4))
                    }
                }
            }
            .background(KinemaTheme.cardBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(KinemaTheme.hairline.opacity(0.62), lineWidth: 0.6)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "Your Playbill is empty",
            systemImage: "rectangle.stack",
            description: Text("Track a series or save a film to see where everything stands.")
        )
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    private func route(for entry: CatalogEntry, activityID: UUID?) -> PlaybillRoute {
        entry.kind == .tvShow ? .show(entry) : .title(entry, activityID)
    }

    private func reload() {
        let db = PlaybillStore.rawDatabase()
        let full = db.activities.filter { $0.completion == .full }
        let trackedShows = db.trackedShows
        let episodeWatchesByShow = playbillWatchedEpisodesByShow(
            db: db,
            trackedShows: trackedShows,
            fullActivities: full
        )
        var byStatus: [TrackedShowStatus: [PlaybillStateItem]] = [:]

        for tracked in trackedShows {
            guard let show = db.catalog[tracked.targetID] else { continue }
            let episodeWatches = episodeWatchesByShow[show.id, default: []]
            let detail: String
            switch tracked.status {
            case .watching:
                let watchedCount = PlaybillShowProgress.watchedEpisodeIDs(for: show.id).count
                detail = watchedCount == 0 ? "Not started" : "\(watchedCount) episodes watched"
            case .planToWatch: detail = "Saved to watch later"
            case .waiting: detail = "Caught up · waiting for a new season"
            case .completed: detail = "Finished series"
            case .dropped: detail = "Stopped watching"
            }
            byStatus[tracked.status, default: []].append(
                PlaybillStateItem(
                    entry: show,
                    detail: detail,
                    activityID: episodeWatches.max(by: { $0.watchedAt < $1.watchedAt })?.id,
                    repeatCount: PlaybillStore.seriesRepeatWatchCount(for: show.id)
                )
            )
        }

        if let watchlistID = db.lists.first(where: { $0.systemKind == .watchlist })?.id {
            let trackedIDs = Set(db.trackedShows.map(\.targetID))
            for listItem in db.listItems where listItem.listID == watchlistID && !trackedIDs.contains(listItem.targetID) {
                guard let entry = db.catalog[listItem.targetID] else { continue }
                byStatus[.planToWatch, default: []].append(
                    PlaybillStateItem(
                        entry: entry,
                        detail: "Added \(listItem.addedAt.formatted(date: .abbreviated, time: .omitted))",
                        activityID: nil,
                        repeatCount: 0
                    )
                )
            }
        }

        let watchedMovies = Dictionary(grouping: full.compactMap { activity -> PlaybillDiaryItem? in
            guard let entry = db.catalog[activity.targetID], entry.kind == .movie else { return nil }
            return PlaybillDiaryItem(activity: activity, entry: entry)
        }, by: { $0.entry.id })
        for (_, watches) in watchedMovies {
            guard let latest = watches.max(by: { $0.activity.watchedAt < $1.activity.watchedAt }) else { continue }
            let detail = "Watched"
            byStatus[.completed, default: []].append(
                PlaybillStateItem(
                    entry: latest.entry,
                    detail: detail,
                    activityID: latest.activity.id,
                    repeatCount: watches.count
                )
            )
        }

        let order: [(TrackedShowStatus, String, String)] = [
            (.watching, "Watching", "play.circle.fill"),
            (.waiting, "Waiting for more", "clock.badge.checkmark.fill"),
            (.planToWatch, "Watch later", "bookmark.fill"),
            (.completed, "Completed", "checkmark.circle.fill"),
            (.dropped, "Dropped", "minus.circle.fill")
        ]
        shelves = order.map { status, title, icon in
            PlaybillStateShelf(
                status: status,
                title: title,
                icon: icon,
                tint: status.tint,
                items: byStatus[status, default: []].sorted { $0.entry.title < $1.entry.title }
            )
        }

        let grouped = Dictionary(grouping: full) { activity -> String in
            guard let entry = db.catalog[activity.targetID] else { return activity.targetID }
            return entry.parentShowID ?? entry.id
        }
        recent = grouped.compactMap { key, activities in
            guard let latest = activities.max(by: { $0.watchedAt < $1.watchedAt }),
                  let watchedEntry = db.catalog[latest.targetID] else { return nil }
            let entry = watchedEntry.parentShowID.flatMap { db.catalog[$0] } ?? watchedEntry
            let distinctCount = Set(activities.map(\.targetID)).count
            let detail = watchedEntry.kind == .episode
                ? "\(distinctCount) episode\(distinctCount == 1 ? "" : "s") watched"
                : "Film watched"
            let repeatCount = entry.kind == .tvShow
                ? PlaybillStore.seriesRepeatWatchCount(for: entry.id)
                : activities.count
            return PlaybillActivityGroup(
                entry: entry,
                detail: detail,
                lastWatched: latest.watchedAt,
                activityID: latest.id,
                repeatCount: repeatCount
            )
        }
        .sorted { $0.lastWatched > $1.lastWatched }
    }

    private func refreshDerivedStates() async {
        await Task.yield()
        if PlaybillStore.demoteIncompleteCompletedShows() > 0 {
            reload()
        }
    }
}

private struct PlaybillStateItem: Identifiable {
    let entry: CatalogEntry
    let detail: String
    let activityID: UUID?
    let repeatCount: Int
    var id: String { entry.id }
}

private struct PlaybillStateShelf: Identifiable {
    let status: TrackedShowStatus
    let title: String
    let icon: String
    let tint: Color
    let items: [PlaybillStateItem]
    var id: String { status.rawValue }
}

private struct PlaybillActivityGroup: Identifiable {
    let entry: CatalogEntry
    let detail: String
    let lastWatched: Date
    let activityID: UUID
    let repeatCount: Int
    var id: String { entry.id }
}

struct PlaybillDiarySection: View {
    @Bindable var viewModel: PlayerViewModel
    var horizontalSizeClass: UserInterfaceSizeClass?
    @State private var items: [PlaybillDiaryItem] = []
    @State private var continueItems: [PlaybillContinueItem] = []
    @State private var refreshID = UUID()
    @State private var playbillToken: UUID?

    private var accent: Color { KinemaTheme.accent }

    var body: some View {
        Group {
            if continueItems.isEmpty && items.isEmpty {
                emptyDiary
            } else {
                VStack(alignment: .leading, spacing: 24) {
                    if !continueItems.isEmpty {
                        continueSection
                    }
                    if !items.isEmpty {
                        diarySection
                    }
                }
            }
        }
        .id(refreshID)
        .onAppear {
            reload()
            playbillToken = EventBus.shared.subscribe { event in
                switch event {
                case .playbillUpdated, .watchProgressUpdated:
                    reload()
                default:
                    break
                }
            }
        }
        .onDisappear {
            if let playbillToken { EventBus.shared.unsubscribe(playbillToken) }
        }
    }

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinemaSectionTitle(KinemaCopy.playbillContinue, systemImage: "play.circle")

            LazyVGrid(
                columns: PlaybillPosterLayout.posterColumns(horizontalSizeClass: horizontalSizeClass),
                spacing: PlaybillPosterLayout.gridSpacing(horizontalSizeClass: horizontalSizeClass)
            ) {
                ForEach(continueItems) { item in
                    NavigationLink(value: PlaybillRoute.title(item.entry, nil)) {
                        PlaybillPosterCard(
                            entry: item.entry,
                            accent: accent,
                            badge: KinemaCopy.playbillInProgress,
                            progress: item.progress
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            playContinueItem(item)
                        } label: {
                            Label(KinemaCopy.playbillResumeInKinema, systemImage: "play.fill")
                        }
                    }
                }
            }
        }
    }

    private var diarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !continueItems.isEmpty {
                KinemaSectionTitle(KinemaCopy.playbillDiary, systemImage: "book.closed")
            }

            LazyVGrid(
                columns: PlaybillPosterLayout.posterColumns(horizontalSizeClass: horizontalSizeClass),
                spacing: PlaybillPosterLayout.gridSpacing(horizontalSizeClass: horizontalSizeClass)
            ) {
                ForEach(items) { item in
                    NavigationLink(value: PlaybillRoute.title(item.entry, item.activity.id)) {
                        PlaybillPosterCard(
                            entry: item.entry,
                            accent: accent,
                            badge: item.activity.source.displayBadge,
                            progress: PlaybillStore.playbackProgress(for: item.entry.id)
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if PlaybillLibraryResolver.hasLinkedMedia(for: item.entry.id) {
                            Button {
                                playDiaryItem(item)
                            } label: {
                                Label(
                                    playLabel(for: item.entry.id),
                                    systemImage: "play.fill"
                                )
                            }
                        }
                        Button(role: .destructive) {
                            PlaybillStore.removeActivity(id: item.activity.id)
                            reload()
                        } label: {
                            Label("Remove entry", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    private var emptyDiary: some View {
        VStack(spacing: 14) {
            Text(KinemaCopy.playbillEmptyTitle)
                .font(KinemaType.cardTitle)
                .foregroundStyle(KinemaTheme.paper)
            Text(KinemaCopy.playbillEmptyMessage)
                .font(KinemaType.label)
                .foregroundStyle(KinemaTheme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }

    private func reload() {
        continueItems = PlaybillStore.continueItems(limit: 40)
        items = PlaybillStore.diaryItems(limit: 120)
    }

    private func diaryItem(for continueItem: PlaybillContinueItem) -> PlaybillDiaryItem {
        PlaybillDiaryItem(
            activity: WatchActivity(
                targetID: continueItem.entry.id,
                source: .player,
                completion: .partial,
                watchedSeconds: continueItem.progress.position
            ),
            entry: continueItem.entry
        )
    }

    private func playContinueItem(_ item: PlaybillContinueItem) {
        playEntry(item.entry)
    }

    private func playDiaryItem(_ item: PlaybillDiaryItem) {
        playEntry(item.entry)
    }

    private func playEntry(_ entry: CatalogEntry) {
        playShowEntry(entry, viewModel: viewModel)
    }

    private func playLabel(for targetID: String) -> String {
        PlaybillStore.playbackProgress(for: targetID)?.hasPartialResume == true
            ? KinemaCopy.playbillResumeInKinema
            : KinemaCopy.playbillPlayInKinema
    }
}

@MainActor
private enum PlaybillDiscoverMemoryCache {
    static let ttl: TimeInterval = 5 * 60
    static var charts: [PlaybillDiscoverSection] = []
    static var personalized: [PlaybillDiscoverSection] = []
    static var dismissed: Set<String> = []
    static var fetchedAt: Date?
}

struct PlaybillDiscoverTab: View {
    @Bindable var viewModel: PlayerViewModel
    @State private var query = ""
    @State private var results: [PlaybillSearchResult] = []
    @State private var chartSections: [PlaybillDiscoverSection] = []
    @State private var personalizedSections: [PlaybillDiscoverSection] = []
    @State private var dismissedIDs: Set<String> = []
    @State private var isSearching = false
    @State private var isLoadingCharts = false
    @State private var isLoadingPersonalized = false
    @State private var errorMessage: String?
    @State private var selectedResult: PlaybillSearchResult?
    @State private var watchedAt = Date()
    @State private var connectivity = PlaybillConnectivity.shared
    @State private var searchTask: Task<Void, Never>?
    @State private var personalizedReloadTask: Task<Void, Never>?
    @State private var libraryRevision = 0
    @State private var playbillToken: UUID?
    @FocusState private var focused: Bool

    private var isQueryActive: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                headerAndSearch

                if let errorMessage {
                    Text(errorMessage)
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.accent)
                }

                if !connectivity.isOnline {
                    offlineCard
                } else if isQueryActive {
                    searchResultsBlock
                } else {
                    discoverRails
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 18)
            .padding(.bottom, 44)
        }
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        .kinemaKeyboardDone(focused: $focused)
        #endif
        .sheet(item: $selectedResult, onDismiss: {
            invalidateLibraryState()
        }) { result in
            NavigationStack {
                PlaybillAddSheet(result: result, watchedAt: $watchedAt, viewModel: viewModel)
                    .navigationDestination(for: PlaybillRoute.self) { route in
                        searchSheetDestination(for: route)
                    }
            }
            #if os(iOS)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            #endif
            #if os(macOS)
            .frame(minWidth: 400)
            #endif
        }
        .task { await loadDiscoverRails() }
        .refreshable { await loadDiscoverRails(force: true) }
        .onAppear {
            playbillToken = EventBus.shared.subscribe { event in
                switch event {
                case .playbillUpdated, .watchProgressUpdated:
                    invalidateLibraryState()
                    schedulePersonalizedReload()
                case .discoverFeedbackChanged:
                    Task { @MainActor in
                        await loadFeedback()
                    }
                    schedulePersonalizedReload()
                default:
                    break
                }
            }
        }
        .onDisappear {
            searchTask?.cancel()
            personalizedReloadTask?.cancel()
            if let playbillToken { EventBus.shared.unsubscribe(playbillToken) }
        }
    }

    private var headerAndSearch: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinemaSectionTitle(KinemaCopy.playbillDiscover, systemImage: "sparkles")
            Text(KinemaCopy.playbillDiscoverSubtitle)
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KinemaTheme.brass.opacity(0.85))
                TextField(KinemaCopy.playbillSearchPlaceholder, text: $query)
                    .textFieldStyle(.plain)
                    .font(KinemaType.label)
                    .foregroundStyle(KinemaTheme.paper)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                    .focused($focused)
                    .onSubmit { runSearch(immediate: true) }
                    .disabled(!connectivity.isOnline)
                    .onChange(of: query) { _, _ in
                        runSearch(immediate: false)
                    }

                if isSearching {
                    ProgressView().controlSize(.mini)
                } else if !query.isEmpty {
                    Button {
                        query = ""
                        results = []
                        errorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(KinemaTheme.secondaryText.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
            }
        }
    }

    private var offlineCard: some View {
        Label(
            "Connect to browse trends and search. Everything already in your Playbill remains available.",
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

    @ViewBuilder
    private var searchResultsBlock: some View {
        if results.isEmpty, !isSearching {
            Text("No titles matched that search.")
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                }
        } else if isSearching {
            PlaybillDiscoverRowsSkeleton(rows: 3)
        } else if !results.isEmpty {
            resultList(title: "Results", icon: "sparkles", items: results)
        }
    }

    @ViewBuilder
    private var discoverRails: some View {
        if (isLoadingCharts || isLoadingPersonalized), chartSections.isEmpty, personalizedSections.isEmpty {
            PlaybillDiscoverRailsSkeleton()
        }

        ForEach(filteredSections(personalizedSections)) { section in
            discoverRail(section)
        }

        ForEach(filteredSections(chartSections)) { section in
            discoverRail(section)
        }
    }

    private func filteredSections(_ sections: [PlaybillDiscoverSection]) -> [PlaybillDiscoverSection] {
        sections.compactMap { section in
            let items = section.items.filter { !dismissedIDs.contains($0.id) }
            guard !items.isEmpty else { return nil }
            return PlaybillDiscoverSection(
                id: section.id,
                title: section.title,
                subtitle: section.subtitle,
                items: items
            )
        }
    }

    private func discoverRail(_ section: PlaybillDiscoverSection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                KinemaSectionTitle(section.title, systemImage: railIcon(for: section.id))
                if let subtitle = section.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.secondaryText)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(section.items.prefix(16)) { result in
                        discoverPosterCard(result)
                            .id("\(result.id):\(libraryRevision)")
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func discoverPosterCard(_ result: PlaybillSearchResult) -> some View {
        let state = PlaybillStore.titleState(for: result)
        return ZStack(alignment: .topLeading) {
            Group {
                if state.isExisting {
                    NavigationLink(value: route(for: result)) {
                        discoverPosterLabel(result, state: state)
                    }
                    .buttonStyle(PlaybillCardPressStyle())
                } else {
                    Button {
                        selectedResult = result
                        watchedAt = Date()
                    } label: {
                        discoverPosterLabel(result, state: state)
                    }
                    .buttonStyle(PlaybillCardPressStyle())
                }
            }

            Button {
                dismissResult(result)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .padding(4)
                    .background(.black.opacity(0.42), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(5)
            .accessibilityLabel("Not interested in \(result.title)")
        }
        .frame(width: 96, alignment: .topLeading)
        .contextMenu {
            Button(role: .destructive) {
                dismissResult(result)
            } label: {
                Label("Not interested", systemImage: "eye.slash")
            }
        }
    }

    private func dismissResult(_ result: PlaybillSearchResult) {
        guard !dismissedIDs.contains(result.id) else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            _ = dismissedIDs.insert(result.id)
        }
        PlaybillDiscoverMemoryCache.dismissed = dismissedIDs
        Task { @MainActor in
            do {
                _ = try await TMDBClient.updateDiscoverFeedback(
                    targetID: result.id,
                    tmdbID: result.tmdbID,
                    kind: result.kind,
                    title: result.title,
                    update: .notInterested(true)
                )
                errorMessage = nil
                await loadFeedback()
                await loadPersonalized()
            } catch {
                dismissedIDs.remove(result.id)
                PlaybillDiscoverMemoryCache.dismissed = dismissedIDs
                errorMessage = error.localizedDescription
            }
        }
    }

    private func schedulePersonalizedReload() {
        personalizedReloadTask?.cancel()
        personalizedReloadTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, !isQueryActive else { return }
            await loadPersonalized()
        }
    }

    private func loadFeedback() async {
        guard connectivity.isOnline, PlaybillPreferencesStore.isConfigured else { return }
        do {
            let items = try await TMDBClient.discoverFeedback()
            guard !Task.isCancelled else { return }
            dismissedIDs = Set(items.filter(\.notInterested).map(\.targetID))
            PlaybillDiscoverMemoryCache.dismissed = dismissedIDs
        } catch {
            // Discover rails still render if feedback can't be fetched.
        }
    }

    private func discoverPosterLabel(_ result: PlaybillSearchResult, state: PlaybillTitleState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PlaybillPosterThumb(
                path: result.posterPath,
                kind: result.kind,
                aspectOverride: PlaybillPosterLayout.posterAspect
            )
            .frame(width: 96, height: 144)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if state.isExisting {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(KinemaTheme.brass)
                        .padding(6)
                }
            }

            Text(result.title)
                .font(KinemaType.metadataStrong)
                .foregroundStyle(KinemaTheme.paper)
                .lineLimit(2)
                .frame(width: 96, alignment: .leading)

            if result.year != nil || (result.voteAverage ?? 0) > 0 {
                HStack(spacing: 4) {
                    if let year = result.year {
                        Text(String(year))
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                    if let rating = result.voteAverage, rating > 0 {
                        Text(String(format: "★ %.1f", rating))
                            .foregroundStyle(KinemaTheme.brass)
                    }
                }
                .font(KinemaType.micro)
            }
        }
        .frame(width: 96, alignment: .topLeading)
    }

    private func resultList(title: String, icon: String, items: [PlaybillSearchResult]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                KinemaSectionTitle(title, systemImage: icon)
                Spacer(minLength: 8)
                Text("\(items.count)")
                    .font(KinemaType.metadataStrong)
                    .foregroundStyle(KinemaTheme.brass)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(KinemaTheme.brass.opacity(0.12), in: Capsule())
            }

            VStack(spacing: 8) {
                ForEach(items) { result in
                    let state = PlaybillStore.titleState(for: result)
                    Group {
                        if state.isExisting {
                            NavigationLink(value: route(for: result)) {
                                PlaybillSearchRow(result: result, state: state)
                            }
                            .buttonStyle(PlaybillCardPressStyle())
                        } else {
                            Button {
                                selectedResult = result
                                watchedAt = Date()
                            } label: {
                                PlaybillSearchRow(result: result, state: state)
                            }
                            .buttonStyle(PlaybillCardPressStyle())
                        }
                    }
                    .id("\(result.id):\(libraryRevision)")
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.86), value: libraryRevision)
        }
    }

    private func railIcon(for sectionID: String) -> String {
        switch sectionID {
        case "trendingTV", "trendingMovies": return "chart.line.uptrend.xyaxis"
        case "popularTV", "popularMovies": return "flame"
        case "topRatedTV": return "star.fill"
        case "forYou": return "sparkles"
        case "watchlistForYou": return "bookmark.fill"
        case let id where id.hasPrefix("genre-"): return "square.grid.2x2.fill"
        default: return "sparkles"
        }
    }

    private func invalidateLibraryState() {
        libraryRevision &+= 1
    }

    @ViewBuilder
    private func searchSheetDestination(for route: PlaybillRoute) -> some View {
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

    private func hydrateDiscoverCacheIfNeeded() {
        guard chartSections.isEmpty, personalizedSections.isEmpty else { return }
        chartSections = PlaybillDiscoverMemoryCache.charts
        personalizedSections = PlaybillDiscoverMemoryCache.personalized
        dismissedIDs = PlaybillDiscoverMemoryCache.dismissed
    }

    private func loadDiscoverRails(force: Bool = false) async {
        hydrateDiscoverCacheIfNeeded()
        guard connectivity.isOnline, PlaybillPreferencesStore.isConfigured else { return }
        if !force,
           let fetchedAt = PlaybillDiscoverMemoryCache.fetchedAt,
           Date().timeIntervalSince(fetchedAt) < PlaybillDiscoverMemoryCache.ttl,
           !chartSections.isEmpty,
           !personalizedSections.isEmpty {
            return
        }
        if chartSections.isEmpty { isLoadingCharts = true }
        if personalizedSections.isEmpty { isLoadingPersonalized = true }
        defer {
            isLoadingCharts = false
            isLoadingPersonalized = false
        }
        async let chartsTask: Void = loadCharts()
        async let personalizedTask: Void = loadPersonalized()
        async let feedbackTask: Void = loadFeedback()
        _ = await (chartsTask, personalizedTask, feedbackTask)
        PlaybillDiscoverMemoryCache.fetchedAt = Date()
    }

    private func loadCharts() async {
        do {
            let sections = try await TMDBClient.discoverHome(limit: 12)
            guard !Task.isCancelled else { return }
            chartSections = sections
            PlaybillDiscoverMemoryCache.charts = sections
        } catch {
            if chartSections.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadPersonalized() async {
        guard connectivity.isOnline, PlaybillPreferencesStore.isConfigured else {
            personalizedSections = []
            return
        }
        do {
            let sections = try await TMDBClient.personalizedDiscover(limit: 12)
            guard !Task.isCancelled else { return }
            personalizedSections = sections.filter { !$0.items.isEmpty }
            PlaybillDiscoverMemoryCache.personalized = personalizedSections
        } catch {
            // Charts remain available if personalization fails.
        }
    }

    private func runSearch(immediate: Bool) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            results = []
            errorMessage = nil
            isSearching = false
            return
        }
        guard connectivity.isOnline else {
            errorMessage = "Search needs an internet connection."
            return
        }
        searchTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
            }
            await MainActor.run {
                isSearching = true
                errorMessage = nil
            }
            do {
                let found = try await TMDBClient.search(query: trimmed)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    results = found
                    isSearching = false
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    results = []
                    isSearching = false
                }
            }
        }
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
}

struct PlaybillSearchRow: View {
    let result: PlaybillSearchResult
    var state: PlaybillTitleState = .new

    var body: some View {
        HStack(spacing: 12) {
            PlaybillPosterThumb(
                path: result.posterPath,
                kind: result.kind,
                aspectOverride: PlaybillPosterLayout.posterAspect
            )
            .frame(width: 40, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 3) {
                Text(result.kind == .movie ? "Film" : "Series")
                    .font(KinemaType.microStrong)
                    .foregroundStyle(KinemaTheme.secondaryText)
                    .lineLimit(1)

                Text(result.title)
                    .font(KinemaType.labelStrong)
                    .foregroundStyle(KinemaTheme.paper)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if result.year != nil || (result.voteAverage ?? 0) > 0 {
                    HStack(spacing: 4) {
                        if let year = result.year {
                            Text(String(year))
                                .foregroundStyle(KinemaTheme.secondaryText)
                        }
                        if let rating = result.voteAverage, rating > 0 {
                            Text(String(format: "★ %.1f", rating))
                                .foregroundStyle(KinemaTheme.brass)
                        }
                    }
                    .font(KinemaType.micro)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            stateBadge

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

    private var stateBadge: some View {
        Text(stateLabel)
            .font(KinemaType.microStrong)
            .foregroundStyle(stateTint)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(stateTint.opacity(0.12), in: Capsule())
            .accessibilityLabel(stateLabel)
    }

    private var stateLabel: String {
        switch state {
        case .new:
            return result.kind == .tvShow ? "Track" : "Add"
        case let .tracked(status):
            return status.label
        case let .watched(count):
            return count == 1 ? "Watched" : "\(count)×"
        case .watchLater:
            return "Later"
        }
    }

    private var stateTint: Color {
        switch state {
        case .new: return KinemaTheme.accent
        case let .tracked(status): return status.tint
        case .watched: return KinemaTheme.accent
        case .watchLater: return KinemaTheme.brass
        }
    }
}

private struct PlaybillSeriesPreviewEntry {
    var details: CatalogEntry?
    var seasons: [TMDBSeasonSummary]
    var episodes: [Int: [TMDBEpisodeSummary]]
    var fetchedAt: Date
}

@MainActor
private enum PlaybillSeriesPreviewCache {
    static let ttl: TimeInterval = 30 * 60
    private static var entries: [Int: PlaybillSeriesPreviewEntry] = [:]

    static func entry(for tmdbID: Int) -> PlaybillSeriesPreviewEntry? {
        guard let entry = entries[tmdbID],
              Date().timeIntervalSince(entry.fetchedAt) < ttl
        else { return nil }
        return entry
    }

    static func store(
        tmdbID: Int,
        details: CatalogEntry?,
        seasons: [TMDBSeasonSummary],
        episodes: [Int: [TMDBEpisodeSummary]]
    ) {
        entries[tmdbID] = PlaybillSeriesPreviewEntry(
            details: details,
            seasons: seasons,
            episodes: episodes,
            fetchedAt: Date()
        )
    }
}

private struct PlaybillMoviePreviewEntry {
    var details: CatalogEntry?
    var similar: [PlaybillSearchResult]
    var fetchedAt: Date
}

@MainActor
private enum PlaybillMoviePreviewCache {
    static let ttl: TimeInterval = 30 * 60
    private static var entries: [Int: PlaybillMoviePreviewEntry] = [:]

    static func entry(for tmdbID: Int) -> PlaybillMoviePreviewEntry? {
        guard let entry = entries[tmdbID],
              Date().timeIntervalSince(entry.fetchedAt) < ttl
        else { return nil }
        return entry
    }

    static func store(
        tmdbID: Int,
        details: CatalogEntry?,
        similar: [PlaybillSearchResult]
    ) {
        entries[tmdbID] = PlaybillMoviePreviewEntry(
            details: details,
            similar: similar,
            fetchedAt: Date()
        )
    }
}

struct PlaybillAddSheet: View {
    let result: PlaybillSearchResult
    @Binding var watchedAt: Date
    @Bindable var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var connectivity = PlaybillConnectivity.shared
    @State private var seriesDetails: CatalogEntry?
    @State private var seasonSummaries: [TMDBSeasonSummary] = []
    @State private var selectedSeasonNumber: Int?
    @State private var seasonEpisodes: [Int: [TMDBEpisodeSummary]] = [:]
    @State private var loadingSeasonNumbers: Set<Int> = []
    @State private var isLoadingSeriesInfo = false
    @State private var movieDetails: CatalogEntry?
    @State private var similarMovies: [PlaybillSearchResult] = []
    @State private var isLoadingMovieInfo = false
    @State private var selectedSimilarMovie: PlaybillSearchResult?

    private var isSeries: Bool { result.kind == .tvShow }
    private var titleState: PlaybillTitleState { PlaybillStore.titleState(for: result) }
    private var alreadyInPlaybill: Bool { titleState.isExisting }
    private var previewDetails: CatalogEntry? { seriesDetails ?? movieDetails }
    private var displayPosterPath: String? { previewDetails?.posterPath ?? result.posterPath }
    private var displayTitle: String { previewDetails?.title ?? result.title }
    private var displayYear: Int? { previewDetails?.year ?? result.year }
    private var displayRating: Double? { previewDetails?.voteAverage ?? result.voteAverage }
    private var displayOverview: String? {
        if let overview = previewDetails?.overview, !overview.isEmpty { return overview }
        return result.overview
    }

    var body: some View {
        ZStack {
            KinemaBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(alignment: .top, spacing: 12) {
                        PlaybillPosterThumb(
                            path: displayPosterPath,
                            kind: result.kind,
                            aspectOverride: PlaybillPosterLayout.posterAspect
                        )
                        .frame(width: 40, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 5) {
                            Text(result.kind == .movie ? "Film" : "Series")
                                .font(KinemaType.microStrong)
                                .foregroundStyle(KinemaTheme.secondaryText)
                            Text(displayTitle)
                                .font(KinemaType.labelStrong)
                                .foregroundStyle(KinemaTheme.paper)
                                .fixedSize(horizontal: false, vertical: true)
                            if displayYear != nil || (displayRating ?? 0) > 0 {
                                HStack(spacing: 4) {
                                    if let year = displayYear {
                                        Text(String(year))
                                            .foregroundStyle(KinemaTheme.secondaryText)
                                    }
                                    if let rating = displayRating, rating > 0 {
                                        Text(String(format: "★ %.1f", rating))
                                            .foregroundStyle(KinemaTheme.brass)
                                    }
                                }
                                .font(KinemaType.micro)
                            }
                            if let genres = previewDetails?.genres, !genres.isEmpty {
                                Text(genres.prefix(3).joined(separator: " · "))
                                    .font(KinemaType.micro)
                                    .foregroundStyle(KinemaTheme.brass.opacity(0.85))
                                    .lineLimit(2)
                            }
                            if let overview = displayOverview, !overview.isEmpty {
                                Text(overview)
                                    .font(KinemaType.metadata)
                                    .foregroundStyle(KinemaTheme.secondaryText)
                                    .lineLimit(5)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if alreadyInPlaybill {
                        existingStateBlock
                    } else if !isSeries {
                        VStack(alignment: .leading, spacing: 12) {
                            KinemaSectionTitle("Watch date", systemImage: "calendar")
                            DatePicker(
                                KinemaCopy.playbillWatchedDate,
                                selection: $watchedAt,
                                displayedComponents: [.date, .hourAndMinute]
                            )
                            .labelsHidden()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
                            }
                        }
                    } else {
                        Text("Track this series to see the next episode, catch up on what you missed, and follow your progress.")
                            .font(KinemaType.metadata)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }

                    if isSeries {
                        seriesInfoBlocks
                    } else {
                        movieInfoBlocks
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(KinemaType.metadata)
                            .foregroundStyle(KinemaTheme.accent)
                    }

                    VStack(spacing: 8) {
                        if alreadyInPlaybill {
                            NavigationLink(value: openRoute) {
                                primaryActionLabel(systemImage: "arrow.right", title: primaryButtonTitle)
                            }
                            .buttonStyle(PlaybillCardPressStyle())
                        } else {
                            Button(action: primaryAction) {
                                primaryActionLabel(
                                    systemImage: isSeries ? "plus" : "checkmark",
                                    title: primaryButtonTitle,
                                    showsProgress: isSaving
                                )
                            }
                            .buttonStyle(PlaybillCardPressStyle())
                            .disabled(isSaving)
                        }

                        if !isSeries && !alreadyInPlaybill {
                            Button(action: addToWatchlist) {
                                HStack(spacing: 12) {
                                    Image(systemName: "bookmark")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(KinemaTheme.brass)
                                        .frame(width: 36, height: 36)
                                        .background(KinemaTheme.brass.opacity(0.14), in: Circle())
                                    Text(KinemaCopy.playbillAddToWatchlist)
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
                            .disabled(isSaving)
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 18)
                .padding(.bottom, 44)
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(KinemaCopy.playbillAddTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(KinemaCopy.cancel) { dismiss() }
            }
        }
        .task(id: result.id) {
            if isSeries {
                hydrateCachedSeriesInfo()
                await loadSeriesInfo()
            } else if result.kind == .movie {
                hydrateCachedMovieInfo()
                await loadMovieInfo()
            }
        }
        .sheet(item: $selectedSimilarMovie) { similar in
            NavigationStack {
                PlaybillAddSheet(result: similar, watchedAt: $watchedAt, viewModel: viewModel)
            }
            #if os(iOS)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            #endif
            #if os(macOS)
            .frame(minWidth: 400)
            #endif
        }
    }

    private func hydrateCachedMovieInfo() {
        guard movieDetails == nil, similarMovies.isEmpty,
              let cached = PlaybillMoviePreviewCache.entry(for: result.tmdbID)
        else { return }
        movieDetails = cached.details ?? PlaybillStore.entry(for: result.id)
        similarMovies = cached.similar
    }

    private func loadMovieInfo() async {
        guard connectivity.isOnline, PlaybillPreferencesStore.isConfigured else { return }
        if PlaybillMoviePreviewCache.entry(for: result.tmdbID) != nil { return }
        if movieDetails == nil {
            movieDetails = PlaybillStore.entry(for: result.id)
        }
        isLoadingMovieInfo = true
        let loadedDetails: CatalogEntry?
        let loadedSimilar: [PlaybillSearchResult]
        do {
            async let detailsTask = TMDBClient.fetchMovie(id: result.tmdbID)
            async let similarTask = TMDBClient.recommendations(
                kind: .movie,
                tmdbID: result.tmdbID,
                limit: 10
            )
            let resolved = try await (detailsTask, similarTask)
            loadedDetails = resolved.0
            loadedSimilar = resolved.1
        } catch {
            loadedDetails = try? await TMDBClient.fetchMovie(id: result.tmdbID)
            loadedSimilar = (try? await TMDBClient.recommendations(
                kind: .movie,
                tmdbID: result.tmdbID,
                limit: 10
            )) ?? []
        }
        isLoadingMovieInfo = false
        if let loadedDetails { movieDetails = loadedDetails }
        similarMovies = loadedSimilar.filter { $0.kind == .movie }
        PlaybillMoviePreviewCache.store(
            tmdbID: result.tmdbID,
            details: movieDetails,
            similar: similarMovies
        )
    }

    private func hydrateCachedSeriesInfo() {
        guard seriesDetails == nil, seasonSummaries.isEmpty,
              let cached = PlaybillSeriesPreviewCache.entry(for: result.tmdbID)
        else { return }
        seriesDetails = cached.details ?? PlaybillStore.entry(for: result.id)
        seasonSummaries = cached.seasons
        seasonEpisodes = cached.episodes
        if selectedSeasonNumber == nil {
            selectedSeasonNumber = seasonSummaries.first(where: { $0.seasonNumber > 0 })?.seasonNumber
                ?? seasonSummaries.first?.seasonNumber
        }
    }

    private struct PlaybillSeriesFact: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private var previewFacts: [PlaybillSeriesFact] {
        var facts: [PlaybillSeriesFact] = []
        if isSeries {
            if let status = seriesDetails?.seriesStatus, !status.isEmpty {
                facts.append(PlaybillSeriesFact(label: "Status", value: status))
            }
            let seasonCount = seasonSummaries.filter { $0.seasonNumber > 0 }.count
            if seasonCount > 0 {
                facts.append(PlaybillSeriesFact(label: "Seasons", value: "\(seasonCount)"))
            }
            if let total = seriesDetails?.totalEpisodeCount, total > 0 {
                facts.append(PlaybillSeriesFact(label: "Episodes", value: "\(total)"))
            }
            if let runtime = seriesDetails?.runtimeMinutes, runtime > 0 {
                facts.append(PlaybillSeriesFact(label: "Episode length", value: "\(runtime) min"))
            }
            if let next = seriesDetails?.nextEpisodeAirDate {
                facts.append(
                    PlaybillSeriesFact(
                        label: "Next episode",
                        value: next.formatted(date: .abbreviated, time: .omitted)
                    )
                )
            }
            if let last = seriesDetails?.lastEpisodeAirDate {
                facts.append(
                    PlaybillSeriesFact(
                        label: "Last aired",
                        value: last.formatted(date: .abbreviated, time: .omitted)
                    )
                )
            }
        } else {
            if let runtime = movieDetails?.runtimeMinutes, runtime > 0 {
                facts.append(
                    PlaybillSeriesFact(label: "Runtime", value: formattedRuntime(runtime))
                )
            }
            if let rating = movieDetails?.voteAverage, rating > 0 {
                facts.append(
                    PlaybillSeriesFact(label: "TMDB rating", value: String(format: "★ %.1f", rating))
                )
            }
            if let votes = movieDetails?.voteCount, votes > 0 {
                facts.append(PlaybillSeriesFact(label: "Votes", value: compactCount(votes)))
            }
            if let year = movieDetails?.year {
                facts.append(PlaybillSeriesFact(label: "Released", value: "\(year)"))
            }
        }
        return facts
    }

    private func formattedRuntime(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours > 0 {
            return remainder > 0 ? "\(hours)h \(remainder)m" : "\(hours)h"
        }
        return "\(minutes) min"
    }

    private func compactCount(_ value: Int) -> String {
        if value >= 1_000_000 {
            return String(format: "%.1fM", Double(value) / 1_000_000)
        }
        if value >= 1_000 {
            return String(format: "%.1fK", Double(value) / 1_000)
        }
        return "\(value)"
    }

    @ViewBuilder
    private var previewFactsGrid: some View {
        if !previewFacts.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                KinemaSectionTitle(
                    isSeries ? "About this series" : "About this film",
                    systemImage: "info.circle"
                )
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 130), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(previewFacts) { fact in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(fact.label.uppercased())
                                .font(KinemaType.microBold)
                                .foregroundStyle(KinemaTheme.secondaryText)
                            Text(fact.value)
                                .font(KinemaType.metadataStrong)
                                .foregroundStyle(KinemaTheme.paper)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(KinemaTheme.hairline.opacity(0.5), lineWidth: 0.6)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var movieInfoBlocks: some View {
        if isLoadingMovieInfo && movieDetails == nil && similarMovies.isEmpty {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Loading film details…")
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            previewFactsGrid
            if !similarMovies.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    KinemaSectionTitle("More like this", systemImage: "sparkles")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(similarMovies) { item in
                                Button {
                                    selectedSimilarMovie = item
                                } label: {
                                    movieSimilarCard(item)
                                }
                                .buttonStyle(PlaybillCardPressStyle())
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func movieSimilarCard(_ item: PlaybillSearchResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            PlaybillPosterThumb(
                path: item.posterPath,
                kind: item.kind,
                aspectOverride: PlaybillPosterLayout.posterAspect
            )
            .frame(width: 92, height: 138)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(item.title)
                .font(KinemaType.metadataStrong)
                .foregroundStyle(KinemaTheme.paper)
                .lineLimit(2)
                .frame(width: 92, alignment: .leading)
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
        .frame(width: 92, alignment: .topLeading)
    }

    @ViewBuilder
    private var seriesInfoBlocks: some View {
        if isLoadingSeriesInfo && seriesDetails == nil && seasonSummaries.isEmpty {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Loading series details…")
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            previewFactsGrid

            if !seasonSummaries.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    KinemaSectionTitle("Seasons", systemImage: "rectangle.stack")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(seasonSummaries, id: \.seasonNumber) { season in
                                let isSelected = selectedSeasonNumber == season.seasonNumber
                                Button {
                                    selectSeason(season.seasonNumber)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(seasonChipTitle(season))
                                            .font(KinemaType.metadataStrong)
                                        Text("\(season.episodeCount)")
                                            .font(KinemaType.micro)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(
                                                (isSelected ? KinemaTheme.accent : KinemaTheme.secondaryText).opacity(0.18),
                                                in: Capsule()
                                            )
                                    }
                                    .foregroundStyle(isSelected ? KinemaTheme.paper : KinemaTheme.secondaryText)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(
                                        isSelected ? KinemaTheme.accent.opacity(0.22) : KinemaTheme.cardBackground,
                                        in: Capsule()
                                    )
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(
                                                isSelected ? KinemaTheme.accent.opacity(0.65) : KinemaTheme.hairline.opacity(0.55),
                                                lineWidth: 0.7
                                            )
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let seasonNumber = selectedSeasonNumber {
                        if loadingSeasonNumbers.contains(seasonNumber), seasonEpisodes[seasonNumber] == nil {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.mini)
                                Text("Loading episodes…")
                                    .font(KinemaType.metadata)
                                    .foregroundStyle(KinemaTheme.secondaryText)
                            }
                            .padding(.vertical, 6)
                        } else if let episodes = seasonEpisodes[seasonNumber] {
                            if episodes.isEmpty {
                                Text("No episodes listed for this season.")
                                    .font(KinemaType.metadata)
                                    .foregroundStyle(KinemaTheme.secondaryText)
                                    .padding(.vertical, 6)
                            } else {
                                LazyVStack(spacing: 6) {
                                    ForEach(episodes, id: \.episodeNumber) { episode in
                                        seriesEpisodePreviewRow(season: seasonNumber, episode: episode)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func seriesEpisodePreviewRow(
        season: Int,
        episode: TMDBEpisodeSummary
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let still = episode.stillPath {
                PlaybillPosterThumb(
                    path: still,
                    kind: .episode,
                    aspectOverride: 16 / 9
                )
                .frame(width: 68, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(String(format: "S%02dE%02d", season, episode.episodeNumber))
                        .font(KinemaType.microStrong)
                        .foregroundStyle(KinemaTheme.secondaryText)
                    if let rating = episode.voteAverage, rating > 0 {
                        Text(String(format: "★ %.1f", rating))
                            .font(KinemaType.microStrong)
                            .foregroundStyle(KinemaTheme.brass)
                    }
                }
                Text(episode.name)
                    .font(KinemaType.label)
                    .foregroundStyle(KinemaTheme.paper)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    if let airDate = episode.airDate {
                        Text(airDate.formatted(date: .abbreviated, time: .omitted))
                        if airDate > Date() {
                            Text("· Upcoming")
                                .foregroundStyle(KinemaTheme.brass)
                        }
                    }
                    if let runtime = episode.runtimeMinutes, runtime > 0 {
                        if episode.airDate != nil { Text("·") }
                        Text("\(runtime) min")
                    }
                }
                .font(KinemaType.micro)
                .foregroundStyle(KinemaTheme.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(KinemaTheme.cardBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.45), lineWidth: 0.6)
        }
    }

    private func seasonChipTitle(_ season: TMDBSeasonSummary) -> String {
        season.seasonNumber == 0 ? "Specials" : "Season \(season.seasonNumber)"
    }

    private func selectSeason(_ seasonNumber: Int) {
        guard selectedSeasonNumber != seasonNumber else { return }
        selectedSeasonNumber = seasonNumber
        Task { await loadSeasonEpisodes(seasonNumber) }
    }

    private func loadSeriesInfo() async {
        guard connectivity.isOnline, PlaybillPreferencesStore.isConfigured else { return }
        if PlaybillSeriesPreviewCache.entry(for: result.tmdbID) != nil {
            return
        }
        if seriesDetails == nil {
            seriesDetails = PlaybillStore.entry(for: result.id)
        }
        isLoadingSeriesInfo = true
        let loadedDetails: CatalogEntry?
        let loadedSeasons: [TMDBSeasonSummary]
        do {
            async let detailsTask = TMDBClient.fetchTVShow(id: result.tmdbID)
            async let seasonsTask = TMDBClient.fetchSeasonSummaries(showID: result.tmdbID)
            let resolved = try await (detailsTask, seasonsTask)
            loadedDetails = resolved.0
            loadedSeasons = resolved.1
        } catch {
            loadedDetails = try? await TMDBClient.fetchTVShow(id: result.tmdbID)
            loadedSeasons = (try? await TMDBClient.fetchSeasonSummaries(showID: result.tmdbID)) ?? []
        }
        isLoadingSeriesInfo = false
        if let loadedDetails {
            seriesDetails = loadedDetails
        }
        if !loadedSeasons.isEmpty {
            seasonSummaries = loadedSeasons
        }
        if selectedSeasonNumber == nil || !seasonSummaries.contains(where: { $0.seasonNumber == selectedSeasonNumber }) {
            selectedSeasonNumber = seasonSummaries.first(where: { $0.seasonNumber > 0 })?.seasonNumber
                ?? seasonSummaries.first?.seasonNumber
        }
        if let season = selectedSeasonNumber {
            await loadSeasonEpisodes(season)
        } else {
            PlaybillSeriesPreviewCache.store(
                tmdbID: result.tmdbID,
                details: seriesDetails,
                seasons: seasonSummaries,
                episodes: seasonEpisodes
            )
        }
    }

    private func loadSeasonEpisodes(_ seasonNumber: Int) async {
        guard seasonEpisodes[seasonNumber] == nil, !loadingSeasonNumbers.contains(seasonNumber) else {
            return
        }
        loadingSeasonNumbers.insert(seasonNumber)
        let loaded = (try? await TMDBClient.fetchSeasonEpisodes(
            showID: result.tmdbID,
            season: seasonNumber
        )) ?? []
        loadingSeasonNumbers.remove(seasonNumber)
        seasonEpisodes[seasonNumber] = loaded
        PlaybillSeriesPreviewCache.store(
            tmdbID: result.tmdbID,
            details: seriesDetails,
            seasons: seasonSummaries,
            episodes: seasonEpisodes
        )
    }

    private var existingStateBlock: some View {
        HStack(spacing: 12) {
            Image(systemName: existingStateIcon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(existingStateTint)
                .frame(width: 36, height: 36)
                .background(existingStateTint.opacity(0.14), in: Circle())
            Text(existingStateMessage)
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(KinemaTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(KinemaTheme.hairline.opacity(0.65), lineWidth: 0.6)
        }
    }

    private var primaryButtonTitle: String {
        if alreadyInPlaybill {
            return isSeries ? "Open series" : "Open title"
        }
        return isSeries ? KinemaCopy.playbillTrackSeries : KinemaCopy.playbillMarkWatched
    }

    private var openRoute: PlaybillRoute {
        let entry = savedEntry()
        return entry.kind == .tvShow ? .show(entry) : .title(entry, nil)
    }

    private func primaryActionLabel(
        systemImage: String,
        title: String,
        showsProgress: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            if showsProgress {
                ProgressView().controlSize(.mini)
                    .frame(width: 36, height: 36)
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KinemaTheme.accent)
                    .frame(width: 36, height: 36)
                    .background(KinemaTheme.accent.opacity(0.14), in: Circle())
            }
            Text(title)
                .font(KinemaType.labelStrong)
                .foregroundStyle(KinemaTheme.paper)
            Spacer(minLength: 0)
            if alreadyInPlaybill {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(KinemaTheme.secondaryText.opacity(0.45))
            }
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

    private var existingStateMessage: String {
        switch titleState {
        case let .tracked(status):
            return "Already in Playbill · \(status.label)"
        case let .watched(count):
            let noun = isSeries ? "episodes watched" : "watches"
            return "Already in Playbill · \(count) \(noun)"
        case .watchLater:
            return "Already in Playbill · Watch later"
        case .new:
            return ""
        }
    }

    private var existingStateIcon: String {
        switch titleState {
        case let .tracked(status): return status.icon
        case .watched: return "checkmark.circle.fill"
        case .watchLater: return "bookmark.fill"
        case .new: return "plus.circle.fill"
        }
    }

    private var existingStateTint: Color {
        switch titleState {
        case let .tracked(status): return status.tint
        case .watched: return .green
        case .watchLater: return KinemaTheme.brass
        case .new: return KinemaTheme.accent
        }
    }

    private func primaryAction() {
        if isSeries {
            trackSeries()
        } else {
            logWatch()
        }
    }

    private func trackSeries() {
        isSaving = true
        errorMessage = nil
        let entry = savedEntry()
        _ = PlaybillStore.upsertCatalog(entry)
        _ = PlaybillStore.trackShow(targetID: entry.id)
        viewModel.showOSD(KinemaCopy.playbillTracked)
        dismiss()
        enrichWhenPossible(entry)
    }

    private func logWatch() {
        isSaving = true
        errorMessage = nil
        let entry = savedEntry()
        _ = PlaybillStore.upsertCatalog(entry)
        _ = PlaybillStore.logWatch(targetID: entry.id, watchedAt: watchedAt, source: .manual)
        viewModel.showOSD(KinemaCopy.playbillLogged)
        dismiss()
        enrichWhenPossible(entry)
    }

    private func addToWatchlist() {
        isSaving = true
        errorMessage = nil
        let entry = savedEntry()
        _ = PlaybillStore.upsertCatalog(entry)
        _ = PlaybillStore.addToWatchlist(targetID: entry.id)
        viewModel.showOSD(KinemaCopy.playbillAddedToWatchlist)
        dismiss()
        enrichWhenPossible(entry)
    }

    private func savedEntry() -> CatalogEntry {
        PlaybillStore.entry(for: result.id) ?? CatalogEntry(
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
    }

    private func enrichWhenPossible(_ localEntry: CatalogEntry) {
        guard connectivity.isOnline else { return }
        Task(priority: .utility) {
            guard let enriched = try? await TMDBClient.catalogEntry(from: result) else { return }
            _ = PlaybillStore.upsertCatalog(enriched)
            if localEntry.kind == .tvShow {
                await PlaybillShowProgress.warmCache(for: localEntry.id)
                _ = await PlaybillShowProgress.reconcileTrackingState(for: localEntry.id, allowNetwork: true)
            }
        }
    }
}

// PlaybillStatsSection / My Reel lives in PlaybillReelView.swift

struct PlaybillDataSection: View {
    @State private var statusMessage: String?
    @State private var importProgress: TraktImporter.ImportProgress?
    @State private var isImporting = false
    @State private var showImporter = false
    @State private var showTraktImporter = false

    var body: some View {
        KinemaCard(title: KinemaCopy.playbillDataTitle, icon: "arrow.triangle.2.circlepath") {
            VStack(alignment: .leading, spacing: 12) {
                Text(KinemaCopy.playbillDataSubtitle)
                    .font(KinemaType.metadata)
                    .foregroundStyle(KinemaTheme.secondaryText)

                HStack(spacing: 10) {
                    Button(KinemaCopy.playbillExport, action: exportBackup)
                        .buttonStyle(.bordered)
                        .disabled(isImporting)
                    Button(KinemaCopy.playbillImport, action: { showImporter = true })
                        .buttonStyle(.bordered)
                        .disabled(isImporting)
                    Button(KinemaCopy.playbillImportTrakt, action: { showTraktImporter = true })
                        .buttonStyle(.bordered)
                        .disabled(isImporting)
                }

                if let importProgress {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: importProgress.fraction)
                            .progressViewStyle(.linear)
                            .tint(KinemaTheme.brass)
                        Text(importProgress.message)
                            .font(KinemaType.metadata)
                            .foregroundStyle(KinemaTheme.secondaryText)
                    }
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(KinemaType.metadata)
                        .foregroundStyle(KinemaTheme.brass)
                }
            }
        }
        #if os(iOS) || os(macOS)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            handleImport(result, trakt: false)
        }
        .fileImporter(isPresented: $showTraktImporter, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            handleImport(result, trakt: true)
        }
        #endif
    }

    private func exportBackup() {
        do {
            let data = try PlaybillStore.exportBackup()
            #if os(macOS)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "kinema-playbill-backup.json"
            if panel.runModal() == .OK, let url = panel.url {
                try data.write(to: url)
                statusMessage = KinemaCopy.playbillExportDone
            }
            #elseif os(iOS)
            shareData(data, filename: "kinema-playbill-backup.json")
            statusMessage = KinemaCopy.playbillExportDone
            #endif
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    #if os(iOS)
    private func shareData(_ data: Data, filename: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try? data.write(to: url)
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first?.rootViewController else { return }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        root.present(controller, animated: true)
    }
    #endif

    #if os(iOS) || os(macOS)
    private func handleImport(_ result: Result<[URL], Error>, trakt: Bool) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        Task {
            do {
                isImporting = true
                importProgress = trakt ? TraktImporter.ImportProgress(
                    processed: 0,
                    total: 1,
                    imported: 0,
                    message: "Preparing Trakt import..."
                ) : nil
                statusMessage = nil
                defer {
                    isImporting = false
                    importProgress = nil
                }
                guard url.startAccessingSecurityScopedResource() else { return }
                defer { url.stopAccessingSecurityScopedResource() }
                let data = try Data(contentsOf: url)
                if trakt {
                    let summary = try await TraktImporter.importHistorySummary(from: data) { progress in
                        importProgress = progress
                    }
                    statusMessage = traktImportStatusMessage(summary)
                } else {
                    let count = try PlaybillStore.importBackup(from: data, merge: true)
                    statusMessage = "Merged \(count) diary entries."
                }
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func traktImportStatusMessage(_ summary: TraktImportSummary) -> String {
        var parts = ["Imported \(summary.added) new Trakt \(summary.added == 1 ? "entry" : "entries")"]
        if summary.alreadyPresent > 0 {
            parts.append("\(summary.alreadyPresent) already present")
        }
        if summary.repaired > 0 {
            parts.append("repaired \(summary.repaired) Playbill \(summary.repaired == 1 ? "record" : "records")")
        }
        return parts.joined(separator: ", ") + "."
    }
    #endif
}

extension WatchSource {
    var displayBadge: String? {
        switch self {
        case .player: return "Kinema"
        case .manual: return nil
        case .importTrakt: return "Trakt"
        case .importBackup: return "Import"
        }
    }
}

extension PlaybillDiaryItem: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    public static func == (lhs: PlaybillDiaryItem, rhs: PlaybillDiaryItem) -> Bool {
        lhs.id == rhs.id
    }
}
