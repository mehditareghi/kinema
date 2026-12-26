import Foundation
import KinemaCore
#if canImport(UserNotifications)
import UserNotifications
#endif
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Remote new-episode alerts: APNs token upload + server preference sync.
/// Local morning scheduling (`PlaybillAirAlertScheduler`) remains the fallback
/// whenever a remote device token is not active.
@MainActor
public enum PlaybillRemoteAlerts {
    private static let apnsTokenKey = "playbill.apnsToken"
    private static let remoteActiveKey = "playbill.remoteAlertsActive"
    private static let tokenUploadedKey = "playbill.apnsTokenUploaded"
    private static let mutedShowsKey = "playbill.alertMutedShowIDs"
    private static let pendingShowsKey = "playbill.pendingShowAlertOverrides"
    private static let quietHoursEnabledKey = "playbill.quietHoursEnabled"
    private static let quietHoursStartKey = "playbill.quietHoursStartMinutes"
    private static let quietHoursEndKey = "playbill.quietHoursEndMinutes"

    private static let alertsPath = "api/playbill/alerts/"
    private static let devicePath = "api/playbill/alerts/device/"
    private static let showPath = "api/playbill/alerts/show/"

    private static let defaultQuietStartMinutes = 22 * 60
    private static let defaultQuietEndMinutes = 7 * 60

    // MARK: - Local state

    public static var apnsToken: String? {
        get { UserDefaults.standard.string(forKey: apnsTokenKey) }
        set {
            if let newValue, !newValue.isEmpty {
                UserDefaults.standard.set(newValue, forKey: apnsTokenKey)
            } else {
                UserDefaults.standard.removeObject(forKey: apnsTokenKey)
            }
        }
    }

    /// True only after Backlot accepted this install's APNs token. Local
    /// morning alerts stay scheduled until this becomes true.
    public static var isRemoteActive: Bool {
        UserDefaults.standard.bool(forKey: remoteActiveKey)
    }

    private static var tokenUploaded: Bool {
        get { UserDefaults.standard.bool(forKey: tokenUploadedKey) }
        set { UserDefaults.standard.set(newValue, forKey: tokenUploadedKey) }
    }

    private static func setRemoteActive(_ active: Bool) {
        UserDefaults.standard.set(active, forKey: remoteActiveKey)
    }

    private static var mutedShowIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: mutedShowsKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: mutedShowsKey) }
    }

    private static var pendingShowOverrides: [String: Bool] {
        get {
            guard let raw = UserDefaults.standard.dictionary(forKey: pendingShowsKey) else {
                return [:]
            }
            var result: [String: Bool] = [:]
            for (key, value) in raw {
                if let enabled = value as? Bool {
                    result[key] = enabled
                }
            }
            return result
        }
        set {
            if newValue.isEmpty {
                UserDefaults.standard.removeObject(forKey: pendingShowsKey)
            } else {
                UserDefaults.standard.set(newValue, forKey: pendingShowsKey)
            }
        }
    }

    public static var quietHoursEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: quietHoursEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: quietHoursEnabledKey) }
    }

    public static var quietHoursStartMinutes: Int {
        get {
            if UserDefaults.standard.object(forKey: quietHoursStartKey) == nil {
                return defaultQuietStartMinutes
            }
            return min(23 * 60 + 59, max(0, UserDefaults.standard.integer(forKey: quietHoursStartKey)))
        }
        set { UserDefaults.standard.set(min(23 * 60 + 59, max(0, newValue)), forKey: quietHoursStartKey) }
    }

    public static var quietHoursEndMinutes: Int {
        get {
            if UserDefaults.standard.object(forKey: quietHoursEndKey) == nil {
                return defaultQuietEndMinutes
            }
            return min(23 * 60 + 59, max(0, UserDefaults.standard.integer(forKey: quietHoursEndKey)))
        }
        set { UserDefaults.standard.set(min(23 * 60 + 59, max(0, newValue)), forKey: quietHoursEndKey) }
    }

    // MARK: - Per-show settings

    public static func isShowAlertEnabled(_ showTargetID: String) -> Bool {
        !mutedShowIDs.contains(showTargetID)
    }

    /// Optimistically store the per-show override and push it to Backlot.
    public static func setShowAlertEnabled(_ showTargetID: String, enabled: Bool) {
        var muted = mutedShowIDs
        if enabled {
            muted.remove(showTargetID)
        } else {
            muted.insert(showTargetID)
        }
        mutedShowIDs = muted
        var pending = pendingShowOverrides
        pending[showTargetID] = enabled
        pendingShowOverrides = pending
        Task { @MainActor in
            await syncPendingShowOverrides()
        }
    }

    // MARK: - Notification authorization + APNs registration

    public static func installNotificationDelegateIfNeeded() {
        #if os(iOS) || os(macOS)
        PlaybillAirAlertScheduler.installDelegateIfNeeded()
        #endif
    }

    public static func requestAuthorizationIfNeeded() async -> Bool {
        #if os(iOS) || os(macOS)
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
        #else
        return false
        #endif
    }

    private static func registerForRemoteNotifications() {
        #if os(iOS)
        UIApplication.shared.registerForRemoteNotifications()
        #elseif os(macOS)
        NSApplication.shared.registerForRemoteNotifications()
        #endif
    }

    public static func didRegister(deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        guard !hex.isEmpty else { return }
        if apnsToken != hex {
            tokenUploaded = false
        }
        apnsToken = hex
        guard KinemaAuthStore.isSignedIn,
              PlaybillPreferencesStore.episodeAirAlertsEnabled else { return }
        Task { @MainActor in
            await uploadToken(hex)
        }
    }

    public static func didFailToRegister(error: Error) {
        // Remote delivery stays inactive; local morning alerts remain the fallback.
        setRemoteActive(false)
        Task { @MainActor in
            await PlaybillAirAlertScheduler.refresh()
        }
    }

    // MARK: - Account / app lifecycle

    /// Called on launch, foreground, and after sign-in. Pulls server settings
    /// when present, then registers this device and pushes local settings.
    public static func activate() async {
        installNotificationDelegateIfNeeded()
        guard KinemaAuthStore.isSignedIn else {
            setRemoteActive(false)
            return
        }
        await syncPendingShowOverrides()
        await pullServerPreferences()
        if PlaybillPreferencesStore.episodeAirAlertsEnabled {
            await enableRemoteIfPossible()
        } else {
            await pushDisabledState()
        }
    }

    /// Push quiet-hours or global alert setting changes without a full refresh.
    public static func pushPreferences() async {
        guard KinemaAuthStore.isSignedIn else { return }
        await pushPreferencesToServer(enabled: PlaybillPreferencesStore.episodeAirAlertsEnabled)
    }

    /// Used by the global "New episode alerts" toggle after local state changes.
    public static func pushPreferencesAndRefreshRegistration() async {
        installNotificationDelegateIfNeeded()
        guard KinemaAuthStore.isSignedIn else {
            setRemoteActive(false)
            return
        }
        if PlaybillPreferencesStore.episodeAirAlertsEnabled {
            await enableRemoteIfPossible()
        } else {
            await pushDisabledState()
        }
    }

    public static func resetForAccountChange() {
        setRemoteActive(false)
        tokenUploaded = false
        mutedShowIDs = []
        pendingShowOverrides = [:]
        UserDefaults.standard.removeObject(forKey: quietHoursEnabledKey)
        UserDefaults.standard.removeObject(forKey: quietHoursStartKey)
        UserDefaults.standard.removeObject(forKey: quietHoursEndKey)
    }

    /// Returns an access token for best-effort device-token removal on sign-out.
    public static func prepareForSignOut() -> String? {
        let accessToken = tokenUploaded ? KinemaAuthStore.accessToken : nil
        resetForAccountChange()
        return accessToken
    }

    public static func unregisterAfterSignOut(accessToken: String) {
        Task { @MainActor in
            await unregisterDeviceToken(accessToken: accessToken)
        }
    }

    // MARK: - Server sync

    private static func enableRemoteIfPossible() async {
        guard await requestAuthorizationIfNeeded() else {
            setRemoteActive(false)
            PlaybillPreferencesStore.episodeAirAlertsEnabled = false
            await pushPreferencesToServer(enabled: false)
            return
        }
        registerForRemoteNotifications()
        await pushPreferencesToServer(enabled: true)
        await syncPendingShowOverrides()
        if let token = apnsToken, !token.isEmpty {
            await uploadToken(token)
        }
    }

    private static func pushDisabledState() async {
        setRemoteActive(false)
        await pushPreferencesToServer(enabled: false)
        if tokenUploaded {
            await unregisterDeviceToken(accessToken: nil)
        }
    }

    private static func uploadToken(_ token: String) async {
        guard KinemaAuthStore.isSignedIn,
              PlaybillPreferencesStore.episodeAirAlertsEnabled else { return }
        do {
            let body = try JSONSerialization.data(withJSONObject: [
                "token": token,
                "environment": apnsEnvironment,
            ])
            let json = try await KinemaHTTPClient.postJSON(path: devicePath, body: body)
            guard (json["registered"] as? Bool) == true else { return }
            tokenUploaded = true
            setRemoteActive(true)
            await pushPreferencesToServer(enabled: true)
            await syncPendingShowOverrides()
            await PlaybillAirAlertScheduler.refresh()
        } catch {
            // Keep the local morning fallback active until a future retry.
        }
    }

    private static func pushPreferencesToServer(enabled: Bool) async {
        guard KinemaAuthStore.isSignedIn else { return }
        do {
            let body = try JSONSerialization.data(
                withJSONObject: preferencesPayload(enabled: enabled)
            )
            _ = try await KinemaHTTPClient.putJSON(path: alertsPath, body: body)
        } catch {
            // Best effort; the next activation retries.
        }
    }

    private static func pullServerPreferences() async {
        do {
            let json = try await KinemaHTTPClient.getJSON(path: alertsPath)
            if let updatedAt = json["updatedAt"] as? String, !updatedAt.isEmpty {
                let serverEnabled = (json["newEpisodeAlertsEnabled"] as? Bool) ?? false
                PlaybillPreferencesStore.episodeAirAlertsEnabled = serverEnabled
                if let start = json["quietHoursStart"] as? String,
                   let end = json["quietHoursEnd"] as? String,
                   let startMinutes = parseMinutes(start),
                   let endMinutes = parseMinutes(end) {
                    quietHoursEnabled = true
                    quietHoursStartMinutes = startMinutes
                    quietHoursEndMinutes = endMinutes
                } else {
                    quietHoursEnabled = false
                }
            }
            if let registered = json["deviceTokenRegistered"] as? Bool, !registered {
                tokenUploaded = false
                setRemoteActive(false)
            }
            if let muted = json["mutedShowIDs"] as? [String] {
                let pendingBeforeSync = pendingShowOverrides
                if !pendingBeforeSync.isEmpty {
                    await syncPendingShowOverrides()
                }
                var merged = Set(muted)
                for (showID, enabled) in pendingBeforeSync {
                    if enabled {
                        merged.remove(showID)
                    } else {
                        merged.insert(showID)
                    }
                }
                mutedShowIDs = merged
            }
        } catch {
            // Offline or not signed in: keep local prefs as source of truth.
        }
    }

    private static func syncPendingShowOverrides() async {
        guard KinemaAuthStore.isSignedIn else { return }
        var pending = pendingShowOverrides
        guard !pending.isEmpty else { return }
        for (showID, enabled) in pending {
            do {
                let body = try JSONSerialization.data(withJSONObject: [
                    "showTargetID": showID,
                    "enabled": enabled,
                ])
                _ = try await KinemaHTTPClient.putJSON(path: showPath, body: body)
                var current = pendingShowOverrides
                if current[showID] == enabled {
                    current.removeValue(forKey: showID)
                    pendingShowOverrides = current
                }
                pending = pendingShowOverrides
            } catch {
                break
            }
        }
    }

    private static func unregisterDeviceToken(accessToken: String?) async {
        if let accessToken, !accessToken.isEmpty {
            guard var components = KinemaAuthStore.baseURL.flatMap({
                URLComponents(url: $0, resolvingAgainstBaseURL: false)
            }) else { return }
            let rootPath = (components.path).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            components.path = "/" + [rootPath, devicePath].filter { !$0.isEmpty }.joined(separator: "/")
            guard let url = components.url else { return }
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue(KinemaAuthStore.deviceID, forHTTPHeaderField: "X-Kinema-Device-Id")
            request.timeoutInterval = 15
            _ = try? await URLSession.shared.data(for: request)
        } else {
            _ = try? await KinemaHTTPClient.requestData(
                method: "DELETE",
                path: devicePath,
                body: nil
            )
        }
        tokenUploaded = false
        setRemoteActive(false)
    }

    // MARK: - Helpers

    /// Local fallback scheduling pauses on days whose morning fire time falls
    /// inside the same quiet-hours window used for remote delivery.
    public static func isWithinQuietHours(hour: Int, minute: Int) -> Bool {
        guard quietHoursEnabled else { return false }
        let start = quietHoursStartMinutes
        let end = quietHoursEndMinutes
        guard start != end else { return false }
        let value = hour * 60 + minute
        if start < end {
            return value >= start && value < end
        }
        return value >= start || value < end
    }

    private static var apnsEnvironment: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }

    private static func preferencesPayload(enabled: Bool) -> [String: Any] {
        var payload: [String: Any] = [
            "newEpisodeAlertsEnabled": enabled,
            "timezone": TimeZone.current.identifier,
        ]
        if quietHoursEnabled {
            payload["quietHoursStart"] = formatMinutes(quietHoursStartMinutes)
            payload["quietHoursEnd"] = formatMinutes(quietHoursEndMinutes)
        } else {
            payload["quietHoursStart"] = NSNull()
            payload["quietHoursEnd"] = NSNull()
        }
        return payload
    }

    private static func formatMinutes(_ minutes: Int) -> String {
        let clamped = min(23 * 60 + 59, max(0, minutes))
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    private static func parseMinutes(_ value: String) -> Int? {
        let parts = value.split(separator: ":")
        guard parts.count >= 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0...23).contains(hour),
              (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }
}
