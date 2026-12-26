import Foundation
import KinemaCore
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Schedules local OS alerts for upcoming air dates (C3).
/// Driven by the same schedule as On the air — no remote APNs yet.
@MainActor
public enum PlaybillAirAlertScheduler {
    public static let morningHour = 9
    public static let maxPending = 60

    private static let idPrefix = "playbill.air."
    private static let kindKey = "kind"
    private static let kindValue = "airAlert"
    private static let showIDKey = "showID"
    private static let episodeIDKey = "episodeID"

    /// Enable/disable alerts. Requests notification permission when turning on.
    @discardableResult
    public static func setEnabled(_ enabled: Bool) async -> Bool {
        #if os(iOS) || os(macOS)
        if enabled {
            let granted = await requestAuthorizationIfNeeded()
            PlaybillPreferencesStore.episodeAirAlertsEnabled = granted
            if granted {
                installDelegateIfNeeded()
                await PlaybillRemoteAlerts.pushPreferencesAndRefreshRegistration()
                if PlaybillRemoteAlerts.isRemoteActive {
                    await cancelAll()
                } else {
                    await refresh()
                }
            } else {
                await PlaybillRemoteAlerts.pushPreferencesAndRefreshRegistration()
                await cancelAll()
            }
            return granted
        }
        PlaybillPreferencesStore.episodeAirAlertsEnabled = false
        await cancelAll()
        await PlaybillRemoteAlerts.pushPreferencesAndRefreshRegistration()
        return false
        #else
        PlaybillPreferencesStore.episodeAirAlertsEnabled = false
        return false
        #endif
    }

    /// Rebuild pending notifications from the current air schedule.
    public static func refresh() async {
        #if os(iOS) || os(macOS)
        guard PlaybillPreferencesStore.episodeAirAlertsEnabled else {
            await cancelAll()
            return
        }
        installDelegateIfNeeded()
        // Remote APNs delivery owns alerts once the device token is registered;
        // local morning reminders only run as the fallback.
        if PlaybillRemoteAlerts.isRemoteActive {
            await cancelAll()
            return
        }

        let (days, _) = await PlaybillScheduleBuilder.load(
            horizonDays: PlaybillScheduleBuilder.defaultHorizonDays,
            lookbackDays: 0,
            forceNetwork: false
        )
        await schedule(from: days)
        #endif
    }

    /// Cancel every pending air alert we own.
    public static func cancelAll() async {
        #if os(iOS) || os(macOS)
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) }
        if !ours.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ours)
        }
        #endif
    }

    // MARK: - Scheduling

    #if os(iOS) || os(macOS)
    private static func schedule(from days: [PlaybillScheduleDay]) async {
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)

        var candidates: [PlaybillScheduleItem] = []
        for day in days {
            for item in day.items {
                let airDay = calendar.startOfDay(for: item.airDate)
                guard airDay >= today else { continue }
                // Prefer the next unwatched episode per show to keep noise low.
                guard item.isNextUnwatched else { continue }
                candidates.append(item)
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.airDate != rhs.airDate { return lhs.airDate < rhs.airDate }
            return lhs.show.title.localizedStandardCompare(rhs.show.title) == .orderedAscending
        }
        if candidates.count > maxPending {
            candidates = Array(candidates.prefix(maxPending))
        }

        await cancelAll()

        let center = UNUserNotificationCenter.current()
        for item in candidates {
            guard let request = makeRequest(for: item, calendar: calendar, now: now) else { continue }
            do {
                try await center.add(request)
            } catch {
                // Best-effort — skip failing requests.
            }
        }
    }

    private static func makeRequest(
        for item: PlaybillScheduleItem,
        calendar: Calendar,
        now: Date
    ) -> UNNotificationRequest? {
        guard !PlaybillRemoteAlerts.isWithinQuietHours(hour: morningHour, minute: 0) else {
            return nil
        }
        let airDay = calendar.startOfDay(for: item.airDate)
        var components = calendar.dateComponents([.year, .month, .day], from: airDay)
        components.hour = morningHour
        components.minute = 0
        components.second = 0
        guard let fireDate = calendar.date(from: components), fireDate > now else { return nil }

        let content = UNMutableNotificationContent()
        content.title = item.show.title
        if let code = item.episodeCode {
            let episodeTitle = item.episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !episodeTitle.isEmpty, episodeTitle.caseInsensitiveCompare(item.show.title) != .orderedSame {
                content.body = "\(code) · \(episodeTitle)"
            } else {
                content.body = "\(code) is out today"
            }
        } else {
            content.body = "A new episode is out today"
        }
        content.sound = .default
        content.userInfo = [
            kindKey: kindValue,
            showIDKey: item.show.id,
            episodeIDKey: item.episode.id,
        ]

        let triggerComponents = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: fireDate
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: triggerComponents, repeats: false)
        let identifier = notificationID(for: item)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    private static func notificationID(for item: PlaybillScheduleItem) -> String {
        let season = item.episode.seasonNumber ?? 0
        let episode = item.episode.episodeNumber ?? 0
        return "\(idPrefix)\(item.show.id).s\(season)e\(episode)"
    }

    private static func requestAuthorizationIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                return false
            }
        @unknown default:
            return false
        }
    }

    static func installDelegateIfNeeded() {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil {
            center.delegate = PlaybillAirAlertNotificationDelegate.shared
        }
    }
    #endif
}

#if os(iOS) || os(macOS)
/// Presents banners while foregrounded and routes taps into Playbill.
final class PlaybillAirAlertNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PlaybillAirAlertNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let kind = info["kind"] as? String
        if kind == "newEpisode" {
            let showID = (info["showID"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            await MainActor.run {
                if showID.isEmpty {
                    EventBus.shared.emit(.openPlaybillAir)
                } else {
                    EventBus.shared.emit(.openPlaybillShow(showID))
                }
            }
            return
        }
        guard kind == "airAlert" else { return }
        await MainActor.run {
            EventBus.shared.emit(.openPlaybillAir)
        }
    }
}
#endif
