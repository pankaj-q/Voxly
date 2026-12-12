import Foundation
import PostHog

/// Single PostHog init point. Call `Analytics.setup()` once at launch; afterwards
/// call sites use `PostHogSDK.shared` directly (e.g. `PostHogSDK.shared.capture("event_name")`).
public enum Analytics {
    // The project token is a public client-side key, safe to ship in the binary.
    // Release builds have no scheme/shell environment, so a value must always ship.
    private static let defaultProjectToken = "phc_nvEgQztBJTKVXrpxqhTAYFHDvdmJgPSS3hHsoBP4PXBW"
    private static let defaultHost = "https://us.i.posthog.com"

    private static var isConfigured = false

    public static func setup() {
        guard !isConfigured else { return }

        // Environment values are an optional override for development.
        let env = ProcessInfo.processInfo.environment
        let token = nonEmpty(env["POSTHOG_PROJECT_TOKEN"]) ?? defaultProjectToken
        let host = nonEmpty(env["POSTHOG_HOST"]) ?? defaultHost

        let config = PostHogConfig(projectToken: token, host: host)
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
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }
}
