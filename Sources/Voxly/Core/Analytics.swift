import Foundation

/// Lightweight, swizzle-free PostHog event client using native URLSession.
/// Sends only anonymous aggregate metrics (random install UUID, versions, and feature counts).
public enum Analytics {
    public static let defaultProjectToken = "phc_nvEgQztBJTKVXrpxqhTAYFHDvdmJgPSS3hHsoBP4PXBW"
    public static let defaultHost = "https://us.i.posthog.com"

    private static let installIdDefaultsKey = "wf.analyticsInstallId"
    private static let lock = NSLock()
    private static var isConfigured = false
    private static var isEnabled = true
    private static var projectToken = defaultProjectToken
    private static var captureEndpoint = URL(string: "\(defaultHost)/capture/")!

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 8
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    private static let distinctId: String = {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: installIdDefaultsKey), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString
        defaults.set(generated, forKey: installIdDefaultsKey)
        return generated
    }()

    public static func setup(enabled: Bool = true) {
        lock.lock()
        defer { lock.unlock() }

        let env = ProcessInfo.processInfo.environment
        projectToken = nonEmpty(env["POSTHOG_PROJECT_TOKEN"]) ?? defaultProjectToken
        let rawHost = nonEmpty(env["POSTHOG_HOST"]) ?? defaultHost
        if let hostURL = URL(string: rawHost), hostURL.scheme?.lowercased() == "https",
           let capture = URL(string: rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/capture/") {
            captureEndpoint = capture
        } else {
            captureEndpoint = URL(string: "\(defaultHost)/capture/")!
        }

        isEnabled = enabled
        isConfigured = true
    }

    public static func setEnabled(_ enabled: Bool) {
        lock.lock()
        isEnabled = enabled
        lock.unlock()
    }

    public static func captureAppLaunch(version: String, buildNumber: String) {
        capture("app_launched", properties: [
            "app_version": version,
            "build_number": buildNumber
        ])
    }

    public static func capture(_ event: String, properties: [String: Any] = [:]) {
        lock.lock()
        let active = isConfigured && isEnabled
        let token = projectToken
        let endpoint = captureEndpoint
        lock.unlock()

        guard active, !token.isEmpty else { return }

        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osString = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"

        var mergedProps: [String: Any] = [
            "app_version": AppVersion.current,
            "build_number": AppVersion.buildNumber,
            "macos_version": osString,
            "$process_person_profile": false
        ]
        for (key, value) in properties {
            mergedProps[key] = value
        }

        let payload: [String: Any] = [
            "api_key": token,
            "event": event,
            "distinct_id": distinctId,
            "properties": mergedProps
        ]

        guard JSONSerialization.isValidJSONObject(payload),
              let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        session.dataTask(with: request) { _, _, _ in }.resume()
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }
}
