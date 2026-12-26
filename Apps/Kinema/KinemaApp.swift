import SwiftUI
import SwiftData
import KinemaCore
import KinemaPlaybill
import KinemaUI
import KinemaPlayback
import KinemaPlugins
import KinemaSharing

@main
struct KinemaApp: App {
    #if os(iOS) || os(tvOS)
    @UIApplicationDelegateAdaptor(KinemaAppDelegate.self) private var appDelegate
    #elseif os(macOS)
    @NSApplicationDelegateAdaptor(KinemaAppDelegate.self) private var appDelegate
    #endif
    @State private var viewModel = PlayerViewModel()
    @State private var airAlertBusToken: UUID?
    @State private var airAlertRefreshTask: Task<Void, Never>?
    @State private var widgetRefreshTask: Task<Void, Never>?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(viewModel)
                #if os(macOS)
                .macOSFileDrop(viewModel: viewModel)
                #endif
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
                .onAppear {
                    _ = SubtitleFontRegistry.prepare()
                    // Defer library I/O and Wi‑Fi so the first frame can paint.
                    Task { @MainActor in
                        _ = PlaybillStore.repairWatchedSeriesTracking()
                        _ = PlaybillStore.demoteIncompleteCompletedShows(notify: false)
                        LibraryRootStore.shared.prepareLibraryServices()
                        syncWiFiSharing()
                        if KinemaAuthStore.isSignedIn {
                            KinemaPlaybillSync.syncInBackground()
                            Task(priority: .utility) { @MainActor in
                                await PlaybillShowProgress.reconcileTrackedShowsIfNeeded()
                            }
                        }
                        await PlaybillRemoteAlerts.activate()
                        await PlaybillAirAlertScheduler.refresh()
                    }
                    Task { @MainActor in
                        await PlaybillWidgetSnapshotPublisher.publish()
                    }
                    Task { await PluginRegistry.shared.activateAll(for: viewModel.session) }
                    if airAlertBusToken == nil {
                        airAlertBusToken = EventBus.shared.subscribe { event in
                            switch event {
                            case .playbillUpdated:
                                scheduleAirAlertRefresh()
                                scheduleWidgetRefresh()
                            case .playbillSynced:
                                scheduleWidgetRefresh()
                            default:
                                break
                            }
                        }
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Task { @MainActor in
                            LibraryRootStore.shared.handleAppBecameActive()
                            WiFiSharingServer.shared.refreshAddress()
                            if KinemaAuthStore.isSignedIn {
                                await PlaybillShowProgress.reconcileTrackedShowsIfNeeded()
                            }
                            await PlaybillRemoteAlerts.activate()
                            await PlaybillAirAlertScheduler.refresh()
                        }
                        scheduleWidgetRefresh(immediate: true)
                    }
                }
        }
        .modelContainer(try! HistoryStore.container())
        #if os(macOS)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open File…") { openFilePanel() }
                    .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(after: .windowArrangement) {
                Button("Music Mode") {
                    openMusicMode()
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }
        #endif

        #if os(macOS)
        Window("Music Mode", id: "music-mode") {
            MusicModeView(viewModel: viewModel)
        }
        .defaultSize(width: 360, height: 280)
        #endif
    }

    private func handleIncomingURL(_ url: URL) {
        if let link = DeepLinkParser.parse(url) {
            handleDeepLink(link)
            return
        }

        // Avoid opening incomplete Finder/USB copies — that fights AFC and drops the link.
        if url.isFileURL,
           LibraryMediaPaths.isInsideBuiltInLibrary(url),
           !LibraryMediaPaths.isStableMediaFile(url) {
            return
        }

        Task {
            viewModel.session.grantFileAccess(to: url)
            await viewModel.open(url)
        }
    }

    private func handleDeepLink(_ link: KinemaDeepLink) {
        if link.action == .playbill {
            if let showID = link.playbillShowID, !showID.isEmpty {
                EventBus.shared.emit(.openPlaybillShow(showID))
            } else if link.playbillSection == "air" {
                EventBus.shared.emit(.openPlaybillAir)
            } else {
                viewModel.librarySection = .playbill
            }
            return
        }
        guard let mediaURL = link.mediaURL else { return }
        if link.newWindow {
            let session = PlayerSessionPool.createSession()
            Task {
                try? await session.load(MediaItem(url: mediaURL))
                session.play()
            }
            return
        }
        Task {
            viewModel.session.grantFileAccess(to: mediaURL)
            await viewModel.open(mediaURL)
        }
    }

    private func syncWiFiSharing() {
        let prefs = PreferencesStore.shared.preferences
        if prefs.wifiSharingEnabled {
            _ = WiFiSharingServer.shared.start(
                passcode: prefs.wifiSharingPasscode,
                preferIPv6: prefs.wifiSharingPreferIPv6
            )
        } else {
            WiFiSharingServer.shared.stop()
        }
    }

    private func scheduleAirAlertRefresh() {
        airAlertRefreshTask?.cancel()
        airAlertRefreshTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            await PlaybillAirAlertScheduler.refresh()
        }
    }

    private func scheduleWidgetRefresh(immediate: Bool = false) {
        widgetRefreshTask?.cancel()
        widgetRefreshTask = Task { @MainActor in
            if !immediate {
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard !Task.isCancelled else { return }
            }
            await PlaybillWidgetSnapshotPublisher.publish()
        }
    }

    #if os(macOS)
    private func openFilePanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie, .audio]
        if panel.runModal() == .OK {
            let items = panel.urls.map { MediaItem(url: $0) }
            Task { await viewModel.openItems(items) }
        }
    }

    private func openMusicMode() {
        openWindow(id: "music-mode")
    }
    #endif
}

#if os(iOS) || os(tvOS)
import UIKit

final class KinemaAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Must be set before launch returns so cold notification taps route.
        PlaybillRemoteAlerts.installNotificationDelegateIfNeeded()
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        PlaybillRemoteAlerts.didRegister(deviceToken: deviceToken)
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        PlaybillRemoteAlerts.didFailToRegister(error: error)
    }
}
#elseif os(macOS)
import AppKit

final class KinemaAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        PlaybillRemoteAlerts.installNotificationDelegateIfNeeded()
    }

    func application(
        _ application: NSApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        PlaybillRemoteAlerts.didRegister(deviceToken: deviceToken)
    }

    func application(
        _ application: NSApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        PlaybillRemoteAlerts.didFailToRegister(error: error)
    }
}
#endif
