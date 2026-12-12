import Foundation

enum AppVersion {
    static var current: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? "1.0.0"
    }

    static var buildNumber: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? "10000"
    }

    static var npmPackageName: String {
        (Bundle.main.infoDictionary?["NpmPackageName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? "voxly"
    }

    static func isNewerVersion(_ candidate: String, than base: String) -> Bool {
        let lhs = parseSemver(candidate)
        let rhs = parseSemver(base)
        for i in 0..<3 {
            if lhs[i] != rhs[i] {
                return lhs[i] > rhs[i]
            }
        }
        return false
    }

    private static func parseSemver(_ version: String) -> [Int] {
        let cleaned = version
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^v", with: "", options: .regularExpression)
            .split(separator: "-")
            .first ?? ""
        let parts = cleaned.split(separator: ".").compactMap { Int($0) }
        return [
            parts.count > 0 ? parts[0] : 0,
            parts.count > 1 ? parts[1] : 0,
            parts.count > 2 ? parts[2] : 0
        ]
    }

    enum UpdateCheckResult: Equatable {
        case upToDate(current: String)
        case updateAvailable(latest: String, installCommand: String)
        case unavailable(String)
    }

    static func checkLatestNpmVersion() async -> UpdateCheckResult {
        let encodedPkg = npmPackageName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? npmPackageName
        guard let url = URL(string: "https://registry.npmjs.org/\(encodedPkg)/latest") else {
            return .unavailable("Invalid package registry URL.")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .unavailable("Unable to reach npm registry.")
            }
            if http.statusCode == 404 {
                return .unavailable("Not yet published on npm (\(npmPackageName)).")
            }
            guard (200..<300).contains(http.statusCode) else {
                return .unavailable("Registry returned HTTP \(http.statusCode).")
            }

            struct RegistryPayload: Decodable {
                let version: String
            }
            let payload = try JSONDecoder().decode(RegistryPayload.self, from: data)
            if isNewerVersion(payload.version, than: current) {
                return .updateAvailable(
                    latest: payload.version,
                    installCommand: "npm install -g \(npmPackageName)@latest"
                )
            }
            return .upToDate(current: current)
        } catch {
            return .unavailable("Offline or registry unreachable.")
        }
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
