import Foundation

@MainActor
public enum PlaybillPreferencesStore {
    private static let tmdbAPIKeyKey = "playbill.tmdbAPIKey"
    private static let autoScrobbleKey = "playbill.autoScrobble"
    private static let completionThresholdKey = "playbill.completionThreshold"
    private static let scrobbleStreamsKey = "playbill.scrobbleStreams"
    private static let episodeAirAlertsKey = "playbill.episodeAirAlerts"
    public static let watchRegionKey = "playbill.watchRegion"

    /// Legacy device TMDB key — cleared after Kinema sign-in. Kept only for migration cleanup.
    public static var tmdbAPIKey: String {
        get { UserDefaults.standard.string(forKey: tmdbAPIKeyKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: tmdbAPIKeyKey) }
    }

    public static func clearLegacyTMDBAPIKey() {
        UserDefaults.standard.removeObject(forKey: tmdbAPIKeyKey)
    }

    /// Ready for TMDB-backed discovery: signed into Kinema (server holds the TMDB credentials).
    public static var isConfigured: Bool {
        KinemaAuthStore.isSignedIn
    }

    /// Auto-log watches from Kinema playback when completion threshold is reached.
    public static var autoScrobbleEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: autoScrobbleKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: autoScrobbleKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: autoScrobbleKey) }
    }

    /// Fraction of runtime (0–1) required to count as watched. Default 1.0 (100%); adjustable down to 0.90.
    public static var completionThreshold: Double {
        get {
            let stored = UserDefaults.standard.double(forKey: completionThresholdKey)
            let resolved = stored > 0 ? stored : 1.0
            return min(1.0, max(0.90, resolved))
        }
        set { UserDefaults.standard.set(min(1.0, max(0.90, newValue)), forKey: completionThresholdKey) }
    }

    /// When false, only local files are scrobbled (not stream URLs). Default: true.
    public static var scrobbleStreams: Bool {
        get {
            if UserDefaults.standard.object(forKey: scrobbleStreamsKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: scrobbleStreamsKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: scrobbleStreamsKey) }
    }

    /// Local OS alerts on air mornings for the next unwatched episode per tracked show. Default: off.
    public static var episodeAirAlertsEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: episodeAirAlertsKey) }
        set { UserDefaults.standard.set(newValue, forKey: episodeAirAlertsKey) }
    }

    /// User-selected ISO country code override for streaming availability ("US", "GB", …).
    public static var watchRegionOverride: String {
        get { UserDefaults.standard.string(forKey: watchRegionKey) ?? "" }
        set {
            let code = newValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if code.count == 2, code.allSatisfy(\.isLetter) {
                UserDefaults.standard.set(code, forKey: watchRegionKey)
            } else {
                UserDefaults.standard.removeObject(forKey: watchRegionKey)
            }
        }
    }

    /// Device region fallback when the user has not chosen an explicit region.
    public static var deviceWatchRegion: String {
        let code = (Locale.current.region?.identifier ?? "US").uppercased()
        return code.count == 2 && code.allSatisfy(\.isLetter) ? code : "US"
    }

    public static var effectiveWatchRegion: String {
        let override = watchRegionOverride
        return override.isEmpty ? deviceWatchRegion : override
    }
}
