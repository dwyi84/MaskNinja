import AppKit
import Foundation

struct ReleaseInfo: Equatable {
    let version: String
    let htmlURL: URL
    let assetURL: URL?
}

/// GitHub Releases updater modeled after CopyNinja:
/// check → confirmation popup → download release zip → swap .app → relaunch.
@MainActor
final class UpdateChecker: ObservableObject {
    enum UpdateState: Equatable {
        case idle
        case checking
        case downloading
        case upToDate
        case available(release: ReleaseInfo)
        case failed
    }

    private enum FetchResult {
        case found(ReleaseInfo)
        case none
        case failed
    }

    static let repoOwner = "dwyi84"
    static let repoName = "MaskNinja"
    static let currentVersion =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"

    @Published private(set) var updateState: UpdateState = .idle

    private static let apiURL = URL(
        string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases?per_page=50"
    )!

    var isBusy: Bool { updateState == .checking || updateState == .downloading }

    func checkForUpdates() {
        guard !isBusy else { return }
        updateState = .checking
        Task { [weak self] in
            guard let self else { return }
            switch await Self.fetchLatestRelease() {
            case .found(let release) where Self.isNewer(release.version) && release.assetURL != nil:
                updateState = .available(release: release)
            case .found, .none:
                updateState = .upToDate
                scheduleIdleReset()
            case .failed:
                updateState = .failed
                scheduleIdleReset()
            }
        }
    }

    func checkForUpdatesPresentingAlert() {
        guard !isBusy else { return }
        updateState = .checking
        Task { [weak self] in
            guard let self else { return }
            switch await Self.fetchLatestRelease() {
            case .found(let release) where Self.isNewer(release.version) && release.assetURL != nil:
                updateState = .available(release: release)
                presentUpdateConfirmation()
            case .found, .none:
                updateState = .upToDate
                scheduleIdleReset()
                Self.presentUpToDateAlert()
            case .failed:
                updateState = .failed
                scheduleIdleReset()
                Self.presentFailedAlert()
            }
        }
    }

    func presentUpdateConfirmation() {
        guard case .available(let release) = updateState else { return }
        let alert = NSAlert()
        alert.messageText = "Update to v\(release.version)?"
        alert.informativeText =
            "A new version (v\(release.version)) is available — you're on v\(Self.currentVersion). "
            + "It will download and install automatically, then MaskNinja relaunches."
        alert.addButton(withTitle: "Update Now")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn {
            downloadAndInstall()
        }
    }

    private func downloadAndInstall() {
        guard case .available(let release) = updateState, let assetURL = release.assetURL else {
            updateState = .failed
            scheduleIdleReset()
            return
        }
        updateState = .downloading
        Task { [weak self] in
            guard let self else { return }
            do {
                let zipURL = try await Self.downloadAsset(from: assetURL)
                Self.installAndRelaunch(zipURL: zipURL)
            } catch {
                NSLog("MaskNinja: update download failed — \(error.localizedDescription)")
                updateState = .failed
                scheduleIdleReset()
            }
        }
    }

    private func scheduleIdleReset() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self else { return }
            if updateState == .upToDate || updateState == .failed {
                updateState = .idle
            }
        }
    }

    private static func fetchLatestRelease() async -> FetchResult {
        var request = URLRequest(url: apiURL)
        request.setValue("MaskNinja/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return .failed
            }
            guard let releases = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return .failed
            }

            var best: ReleaseInfo?
            for json in releases {
                guard let candidate = parseMacOSRelease(from: json) else { continue }
                if let currentBest = best {
                    if candidate.version.compare(currentBest.version, options: .numeric) == .orderedDescending {
                        best = candidate
                    }
                } else {
                    best = candidate
                }
            }
            return best.map { .found($0) } ?? .none
        } catch {
            return .failed
        }
    }

    private static func parseMacOSRelease(from json: [String: Any]) -> ReleaseInfo? {
        if (json["draft"] as? Bool) == true || (json["prerelease"] as? Bool) == true {
            return nil
        }
        guard let rawTag = json["tag_name"] as? String,
              let html = json["html_url"] as? String,
              let url = URL(string: html) else {
            return nil
        }

        var version = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if version.lowercased().hasPrefix("macos-") {
            version = String(version.dropFirst("macos-".count))
        }
        if version.hasPrefix("v") || version.hasPrefix("V") {
            version = String(version.dropFirst())
        }
        guard !version.isEmpty else { return nil }

        let assetURL = (json["assets"] as? [[String: Any]])?
            .compactMap { asset -> URL? in
                guard let urlString = asset["browser_download_url"] as? String,
                      let candidateURL = URL(string: urlString) else {
                    return nil
                }
                let name = ((asset["name"] as? String) ?? candidateURL.lastPathComponent).lowercased()
                guard name.hasSuffix(".zip"), name.hasPrefix("maskninja") else {
                    return nil
                }
                return candidateURL
            }
            .first

        guard let assetURL else { return nil }
        return ReleaseInfo(version: version, htmlURL: url, assetURL: assetURL)
    }

    static func isNewer(_ version: String) -> Bool {
        let cleaned = version.hasPrefix("v") ? String(version.dropFirst()) : version
        return cleaned.compare(currentVersion, options: .numeric) == .orderedDescending
    }

    private static func downloadAsset(from url: URL) async throws -> URL {
        var request = URLRequest(url: url)
        request.setValue("MaskNinja/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 120
        let (tempURL, response) = try await URLSession.shared.download(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw URLError(.badServerResponse)
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("zip")
        try FileManager.default.moveItem(at: tempURL, to: destination)
        return destination
    }

    private static func installAndRelaunch(zipURL: URL) {
        let bundleURL = Bundle.main.bundleURL
        let appPath = bundleURL.path
        let appDir = bundleURL.deletingLastPathComponent().path
        let scriptPath = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("maskninja-update.sh")

        let script = """
        #!/bin/bash
        sleep 1
        pkill -x MaskNinja 2>/dev/null || true
        sleep 0.5
        rm -rf "\(appPath)"
        ditto -x -k "\(zipURL.path)" "\(appDir)"
        chmod +x "\(appPath)/Contents/MacOS/MaskNinja" 2>/dev/null || true
        open "\(appPath)"
        rm -f "\(zipURL.path)" "\(scriptPath)"
        exit 0
        """

        try? script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptPath]
        try? process.run()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApp.terminate(nil)
        }
    }

    private static func presentUpToDateAlert() {
        let alert = NSAlert()
        alert.messageText = "You're Up to Date"
        alert.informativeText = "MaskNinja v\(currentVersion) is the latest version."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private static func presentFailedAlert() {
        let alert = NSAlert()
        alert.messageText = "Update Check Failed"
        alert.informativeText = "Could not reach GitHub Releases. Check your connection and try again."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
