import Foundation
import PostHog

/// Single PostHog init point. Call `Analytics.setup()` once at launch; afterwards
/// call sites use `PostHogSDK.shared` directly (e.g. `PostHogSDK.shared.capture("event_name")`).
public enum Analytics {
    // The project token is a public client-side key, safe to ship in the binary.
    // Release builds have no scheme/shell environment, so a value must always ship.
    public static let defaultProjectToken = "phc_nvEgQztBJTKVXrpxqhTAYFHDvdmJgPSS3hHsoBP4PXBW"
    public static let defaultHost = "https://us.i.posthog.com"

    private static var isConfigured = false

    public static func setup(enabled: Bool = true) {
        if !isConfigured {
            // Environment values are an optional override for development.
            let env = ProcessInfo.processInfo.environment
            let token = nonEmpty(env["POSTHOG_PROJECT_TOKEN"]) ?? defaultProjectToken
            let rawHost = nonEmpty(env["POSTHOG_HOST"]) ?? defaultHost
            let host = (URL(string: rawHost)?.scheme?.lowercased() == "https") ? rawHost : defaultHost

            let config = PostHogConfig(projectToken: token, host: host)
            config.optOut = !enabled
            // Keep telemetry strictly anonymous and swizzle-free on macOS
            config.personProfiles = .never
            config.captureScreenViews = false
            config.captureApplicationLifecycleEvents = false
            config.preloadFeatureFlags = false
            config.sendFeatureFlagEvent = false
            config.enableSwizzling = false
            config.capturePushNotificationSubscriptions = false
            config.capturePushNotificationOpened = false
            // Autocapture uncaught exceptions and crashes so they reach PostHog Error Tracking.
            config.errorTrackingConfig.autoCapture = true
            // PostHog Logs: only lines emitted through PostHogSDK.shared.logger are exported;
            // the SDK does not capture os.Logger / print output.
            config.logs.serviceName = "voxly"
            #if DEBUG
            config.logs.environment = "development"
            #else
            config.logs.environment = "production"
            #endif
            PostHogSDK.shared.setup(config)
            isConfigured = true
        } else {
            setEnabled(enabled)
        }
    }

    public static func setEnabled(_ enabled: Bool) {
        guard isConfigured else { return }
        if enabled {
            PostHogSDK.shared.optIn()
        } else {
            PostHogSDK.shared.optOut()
        }
    }

    public static func captureAppLaunch(version: String, buildNumber: String) {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osString = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        PostHogSDK.shared.capture("app_launched", properties: [
            "app_version": version,
            "build_number": buildNumber,
            "macos_version": osString
        ])
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }
}
