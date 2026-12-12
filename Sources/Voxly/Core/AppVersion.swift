import AppKit
import CryptoKit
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

    struct UpdateInfo: Equatable, Sendable {
        let version: String
        let tarballURL: URL
        let shasum: String
        let integrity: String?
        let installCommand: String
    }

    enum UpdateCheckResult: Equatable, Sendable {
        case upToDate(current: String)
        case updateAvailable(UpdateInfo)
        case unavailable(String)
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

    static func checkLatestNpmVersion() async -> UpdateCheckResult {
        let encodedPkg = npmPackageName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? npmPackageName
        guard let url = URL(string: "https://registry.npmjs.org/\(encodedPkg)/latest") else {
            return .unavailable("Invalid package registry URL.")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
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
                struct Dist: Decodable {
                    let tarball: String?
                    let shasum: String?
                    let integrity: String?
                }
                let version: String
                let dist: Dist?
            }

            let payload = try JSONDecoder().decode(RegistryPayload.self, from: data)
            if isNewerVersion(payload.version, than: current),
               let tarballStr = payload.dist?.tarball,
               let tarballURL = URL(string: tarballStr),
               tarballURL.scheme?.lowercased() == "https" {
                let info = UpdateInfo(
                    version: payload.version,
                    tarballURL: tarballURL,
                    shasum: payload.dist?.shasum ?? "",
                    integrity: payload.dist?.integrity,
                    installCommand: "npm install -g \(npmPackageName)@latest"
                )
                return .updateAvailable(info)
            }
            return .upToDate(current: current)
        } catch {
            return .unavailable("Offline or registry unreachable.")
        }
    }

    // MARK: - Verified In-App Self-Updater

    static func verifyIntegrity(data: Data, integrity: String?, shasum: String) -> Bool {
        if let integrity, integrity.hasPrefix("sha512-") {
            let expectedBase64 = String(integrity.dropFirst("sha512-".count))
            let actualBase64 = Data(SHA512.hash(data: data)).base64EncodedString()
            return actualBase64 == expectedBase64
        }
        if !shasum.isEmpty {
            let actualHex = Insecure.SHA1.hash(data: data)
                .map { String(format: "%02x", $0) }
                .joined()
            return actualHex.lowercased() == shasum.lowercased()
        }
        return false
    }

    static func isSafeTarListing(_ listing: String, allowedRootPrefix: String) -> Bool {
        let entries = listing
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !entries.isEmpty else { return false }

        let rootWithoutSlash = allowedRootPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        for entry in entries {
            if entry.hasPrefix("/") || entry.split(separator: "/").contains("..") {
                return false
            }
            let matches = (entry == rootWithoutSlash || entry == "\(rootWithoutSlash)/" || entry.hasPrefix("\(rootWithoutSlash)/"))
            if !matches {
                return false
            }
        }
        return true
    }

    static func installUpdateAndRelaunch(_ info: UpdateInfo) async throws {
        let fromVersion = current
        let destinationApp = resolveWritableAppDestination()

        let (tgzData, response) = try await URLSession.shared.data(from: info.tarballURL)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              tgzData.count > 1024,
              tgzData.count <= 50_000_000 else {
            throw NSError(
                domain: "Voxly.Updater",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to download update package."]
            )
        }

        guard verifyIntegrity(data: tgzData, integrity: info.integrity, shasum: info.shasum) else {
            throw NSError(
                domain: "Voxly.Updater",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Downloaded update failed integrity verification."]
            )
        }

        let installedURL: URL = try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let workDir = fm.temporaryDirectory.appendingPathComponent("voxly-update-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: workDir) }

            let npmTgzURL = workDir.appendingPathComponent("pkg.tgz")
            try tgzData.write(to: npmTgzURL)

            let pkgList = try runTool("/usr/bin/tar", ["-tzf", npmTgzURL.path])
            guard isSafeTarListing(pkgList, allowedRootPrefix: "package") else {
                throw NSError(
                    domain: "Voxly.Updater",
                    code: -3,
                    userInfo: [NSLocalizedDescriptionKey: "Unsafe archive paths in update package."]
                )
            }

            _ = try runTool("/usr/bin/tar", ["-xzf", npmTgzURL.path, "-C", workDir.path])

            let prebuiltDir = workDir.appendingPathComponent("package/prebuilt", isDirectory: true)
            let appTarURL = prebuiltDir.appendingPathComponent("Voxly.app.tar.gz")
            let manifestURL = prebuiltDir.appendingPathComponent("manifest.json")

            guard fm.fileExists(atPath: appTarURL.path) else {
                throw NSError(
                    domain: "Voxly.Updater",
                    code: -4,
                    userInfo: [NSLocalizedDescriptionKey: "Update package did not contain Voxly.app."]
                )
            }

            if let manifestData = try? Data(contentsOf: manifestURL),
               let manifest = try? JSONDecoder().decode(ManifestPayload.self, from: manifestData),
               let expectedSha256 = manifest.tarballSha256 {
                let appTarData = try Data(contentsOf: appTarURL)
                let actualSha256 = SHA256.hash(data: appTarData)
                    .map { String(format: "%02x", $0) }
                    .joined()
                guard actualSha256.lowercased() == expectedSha256.lowercased() else {
                    throw NSError(
                        domain: "Voxly.Updater",
                        code: -5,
                        userInfo: [NSLocalizedDescriptionKey: "App bundle SHA-256 verification failed."]
                    )
                }
            }

            let appList = try runTool("/usr/bin/tar", ["-tzf", appTarURL.path])
            guard isSafeTarListing(appList, allowedRootPrefix: "Voxly.app") else {
                throw NSError(
                    domain: "Voxly.Updater",
                    code: -6,
                    userInfo: [NSLocalizedDescriptionKey: "Unsafe archive paths in Voxly.app bundle."]
                )
            }

            let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            _ = try runTool("/usr/bin/tar", ["-xzf", appTarURL.path, "-C", extractDir.path])

            let stagedApp = extractDir.appendingPathComponent("Voxly.app", isDirectory: true)
            guard fm.fileExists(atPath: stagedApp.path) else {
                throw NSError(
                    domain: "Voxly.Updater",
                    code: -7,
                    userInfo: [NSLocalizedDescriptionKey: "Extracted bundle missing Voxly.app."]
                )
            }

            _ = try runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", stagedApp.path])

            let parentDir = destinationApp.deletingLastPathComponent()
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

            let backupURL = parentDir.appendingPathComponent(".Voxly.app.backup-\(UUID().uuidString)")
            if fm.fileExists(atPath: destinationApp.path) {
                try fm.moveItem(at: destinationApp, to: backupURL)
            }
            do {
                try fm.moveItem(at: stagedApp, to: destinationApp)
                try? fm.removeItem(at: backupURL)
            } catch {
                if fm.fileExists(atPath: backupURL.path) {
                    try? fm.moveItem(at: backupURL, to: destinationApp)
                }
                throw error
            }

            return destinationApp
        }.value

        Analytics.capture("app_updated", properties: [
            "from_version": fromVersion,
            "to_version": info.version
        ])

        await MainActor.run {
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: installedURL, configuration: config) { _, _ in
                Task { @MainActor in
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private struct ManifestPayload: Decodable {
        let tarballSha256: String?
    }

    private static func resolveWritableAppDestination() -> URL {
        let fm = FileManager.default
        let currentURL = Bundle.main.bundleURL
        if currentURL.pathExtension == "app" &&
            fm.isWritableFile(atPath: currentURL.deletingLastPathComponent().path) {
            return currentURL
        }
        let sysApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if fm.isWritableFile(atPath: sysApps.path) {
            return sysApps.appendingPathComponent("Voxly.app", isDirectory: true)
        }
        let userApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        return userApps.appendingPathComponent("Voxly.app", isDirectory: true)
    }

    @discardableResult
    private static func runTool(_ launchPath: String, _ arguments: [String]) throws -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        try proc.run()
        proc.waitUntilExit()

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

        guard proc.terminationStatus == 0 else {
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Exit \(proc.terminationStatus)"
            throw NSError(
                domain: "Voxly.Updater",
                code: Int(proc.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: errText.isEmpty ? "Tool failed (\(proc.terminationStatus))" : errText]
            )
        }

        return String(data: outData, encoding: .utf8) ?? ""
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
