import AppKit
import Foundation

struct AppVersion: Comparable, Equatable, Sendable {
    let components: [Int]

    init?(parsing raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Extract the first dot-separated numeric version token (e.g. "v1.2.3" -> "1.2.3").
        guard let range = trimmed.range(of: #"\d+(?:\.\d+)*"#, options: .regularExpression) else {
            return nil
        }
        let parsed = trimmed[range]
            .split(separator: ".")
            .compactMap { Int($0) }
        guard !parsed.isEmpty else { return nil }
        self.components = parsed
    }

    var displayString: String {
        components.map(String.init).joined(separator: ".")
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let l = index < lhs.components.count ? lhs.components[index] : 0
            let r = index < rhs.components.count ? rhs.components[index] : 0
            if l != r { return false }
        }
        return true
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let l = index < lhs.components.count ? lhs.components[index] : 0
            let r = index < rhs.components.count ? rhs.components[index] : 0
            if l != r { return l < r }
        }
        return false
    }
}

struct GitHubReleaseAsset: Codable, Equatable, Sendable {
    let name: String
    let browserDownloadURL: URL
    let size: Int64

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}

struct GitHubReleaseInfo: Codable, Equatable, Sendable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let prerelease: Bool
    let draft: Bool
    let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case prerelease
        case draft
        case assets
    }
}

struct ReleaseUpdateInfo: Equatable, Sendable {
    let version: AppVersion
    let tagName: String
    let releaseNotes: String
    let releasePageURL: URL
    let downloadURL: URL
    let assetName: String
    let assetSize: Int64
}

struct UpdateInstallLocations: Equatable, Sendable {
    /// Final `.app` destination where the updated app will live (replaces any existing bundle here).
    let targetAppURL: URL
    /// Secondary old `.app` path to remove after installing when running from a relocated location (e.g. Downloads).
    let extraOldAppToRemoveURL: URL?
}

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case available(ReleaseUpdateInfo)
    case downloading(progress: Double, version: String)
    case preparing(stage: String)
    case installing(version: String)
    case failed(String)

    var availableUpdate: ReleaseUpdateInfo? {
        if case let .available(info) = self {
            return info
        }
        return nil
    }

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .preparing, .installing:
            return true
        case .idle, .upToDate, .available, .failed:
            return false
        }
    }
}

enum UpdateError: LocalizedError {
    case invalidResponse
    case networkFailure(String)
    case rateLimitedOrNoReleases
    case unsupportedBundleLocation
    case missingAppInArchive
    case invalidAppBundle(String)
    case commandFailed(String)
    case permissionDenied(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Could not read release metadata from GitHub."
        case let .networkFailure(message):
            return message
        case .rateLimitedOrNoReleases:
            return "No published GitHub releases were found or GitHub API rate limit was reached."
        case .unsupportedBundleLocation:
            return "Could not determine DropItHere.app installation location."
        case .missingAppInArchive:
            return "The downloaded release archive did not contain DropItHere.app."
        case let .invalidAppBundle(reason):
            return "Downloaded app failed verification: \(reason)"
        case let .commandFailed(detail):
            return "Update installation failed: \(detail)"
        case let .permissionDenied(detail):
            return "Could not write to the Applications folder: \(detail)"
        }
    }
}

@Observable
@MainActor
final class UpdateManager {
    static let shared = UpdateManager()

    nonisolated static let githubOwner = "chintaning"
    nonisolated static let githubRepo = "DropItHere"
    nonisolated static let expectedBundleIdentifier = "com.dropithere.app"

    var status: UpdateStatus = .idle
    private(set) var isPreparingUpdateRelaunch = false

    private let settings: AppSettings
    private let session: URLSession
    private var scheduledCheckStarted = false

    init(settings: AppSettings = .shared, session: URLSession = .shared) {
        self.settings = settings
        self.session = session
    }

    var currentVersionString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.2"
    }

    var currentBuildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
    }

    var currentVersionDisplay: String {
        "v\(currentVersionString) (\(currentBuildNumber))"
    }

    /// Runs a quiet background check once after launch if automatic checks are enabled and >24h elapsed.
    func performScheduledCheckIfNeeded() {
        guard !scheduledCheckStarted, settings.automaticallyCheckForUpdates else { return }
        scheduledCheckStarted = true

        if let lastCheck = settings.lastUpdateCheckDate,
           Date().timeIntervalSince(lastCheck) < 24 * 60 * 60 {
            return
        }

        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            await self?.checkForUpdates(userInitiated: false)
        }
    }

    func checkForUpdates(userInitiated: Bool = true) async {
        guard !status.isBusy else { return }

        if userInitiated {
            status = .checking
        }

        guard let apiURL = URL(
            string: "https://api.github.com/repos/\(Self.githubOwner)/\(Self.githubRepo)/releases/latest"
        ) else {
            if userInitiated { status = .failed("Invalid GitHub release URL.") }
            return
        }

        var request = URLRequest(url: apiURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("DropItHere/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw UpdateError.invalidResponse
            }
            if http.statusCode == 404 || http.statusCode == 403 {
                throw UpdateError.rateLimitedOrNoReleases
            }
            guard (200..<300).contains(http.statusCode) else {
                throw UpdateError.networkFailure("GitHub returned status \(http.statusCode).")
            }

            settings.lastUpdateCheckDate = Date()

            if let update = try Self.parseLatestRelease(
                from: data,
                currentVersionString: currentVersionString
            ) {
                status = .available(update)
            } else if userInitiated || status.availableUpdate != nil {
                status = .upToDate(currentVersion: currentVersionString)
            }
        } catch {
            if userInitiated {
                status = .failed(error.localizedDescription)
            }
        }
    }

    func installAvailableUpdate() async {
        guard let update = status.availableUpdate else { return }
        let versionLabel = update.version.displayString
        let stagingRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DropItHere-Update-\(UUID().uuidString)", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

            let currentBundleURL = Bundle.main.bundleURL.standardizedFileURL
            guard currentBundleURL.pathExtension == "app" else {
                throw UpdateError.unsupportedBundleLocation
            }
            let locations = Self.resolveInstallLocations(currentBundleURL: currentBundleURL)

            status = .downloading(progress: 0.0, version: versionLabel)
            let downloadedFileURL = try await downloadAsset(
                from: update.downloadURL,
                suggestedFilename: update.assetName,
                into: stagingRoot,
                expectedSize: update.assetSize,
                version: versionLabel
            )

            status = .preparing(stage: "Extracting DropItHere v\(versionLabel)…")
            let stagedAppURL = try await extractAndValidateApp(
                archiveURL: downloadedFileURL,
                stagingRoot: stagingRoot
            )

            status = .installing(version: versionLabel)
            try await performInPlaceInstallAndRelaunch(
                stagedAppURL: stagedAppURL,
                locations: locations,
                stagingRoot: stagingRoot,
                targetVersion: versionLabel
            )
        } catch {
            isPreparingUpdateRelaunch = false
            try? FileManager.default.removeItem(at: stagingRoot)
            status = .failed(error.localizedDescription)
        }
    }

    // MARK: - Download & Extraction

    private func downloadAsset(
        from remoteURL: URL,
        suggestedFilename: String,
        into directory: URL,
        expectedSize: Int64,
        version: String
    ) async throws -> URL {
        let destination = directory.appendingPathComponent(suggestedFilename)
        let delegate = UpdateDownloadDelegate(expectedSize: expectedSize) { [weak self] progress in
            Task { @MainActor [weak self] in
                self?.status = .downloading(progress: progress, version: version)
            }
        }
        let ephemeralSession = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { ephemeralSession.finishTasksAndInvalidate() }

        var request = URLRequest(url: remoteURL)
        request.setValue("DropItHere/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 300

        let tempLocalURL = try await delegate.download(request: request, using: ephemeralSession)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: tempLocalURL, to: destination)
        return destination
    }

    private func extractAndValidateApp(archiveURL: URL, stagingRoot: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            let stagedAppURL = stagingRoot.appendingPathComponent("DropItHere.app", isDirectory: true)
            let ext = archiveURL.pathExtension.lowercased()

            if ext == "dmg" {
                let mountPoint = stagingRoot.appendingPathComponent("Mount", isDirectory: true)
                try fileManager.createDirectory(at: mountPoint, withIntermediateDirectories: true)

                try Self.runTool(
                    executable: "/usr/bin/hdiutil",
                    arguments: [
                        "attach", archiveURL.path,
                        "-nobrowse",
                        "-readonly",
                        "-mountpoint", mountPoint.path
                    ]
                )

                defer {
                    _ = try? Self.runTool(
                        executable: "/usr/bin/hdiutil",
                        arguments: ["detach", mountPoint.path, "-force"]
                    )
                }

                guard let mountedApp = Self.findAppBundle(in: mountPoint) else {
                    throw UpdateError.missingAppInArchive
                }
                try Self.runTool(
                    executable: "/usr/bin/ditto",
                    arguments: [mountedApp.path, stagedAppURL.path]
                )
            } else if ext == "zip" {
                let unpackDir = stagingRoot.appendingPathComponent("Unpacked", isDirectory: true)
                try fileManager.createDirectory(at: unpackDir, withIntermediateDirectories: true)
                try Self.runTool(
                    executable: "/usr/bin/ditto",
                    arguments: ["-x", "-k", archiveURL.path, unpackDir.path]
                )
                guard let unpackedApp = Self.findAppBundle(in: unpackDir) else {
                    throw UpdateError.missingAppInArchive
                }
                try fileManager.moveItem(at: unpackedApp, to: stagedAppURL)
            } else {
                throw UpdateError.invalidAppBundle("Unsupported archive format .\(ext)")
            }

            // Strip quarantine attributes so ad-hoc signed releases launch seamlessly after swap.
            _ = try? Self.runTool(
                executable: "/usr/bin/xattr",
                arguments: ["-cr", stagedAppURL.path]
            )

            try Self.validateAppBundle(at: stagedAppURL)
            return stagedAppURL
        }.value
    }

    private nonisolated static func findAppBundle(in directory: URL) -> URL? {
        let fileManager = FileManager.default
        if let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            if let exact = contents.first(where: { $0.lastPathComponent == "DropItHere.app" }) {
                return exact
            }
            if let anyApp = contents.first(where: { $0.pathExtension.lowercased() == "app" }) {
                return anyApp
            }
            // Also check one subdirectory level deep (e.g. if zipped inside a folder).
            for child in contents {
                var isDir: ObjCBool = false
                if fileManager.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue,
                   let nested = try? fileManager.contentsOfDirectory(
                       at: child,
                       includingPropertiesForKeys: nil,
                       options: [.skipsHiddenFiles]
                   ),
                   let found = nested.first(where: {
                       $0.lastPathComponent == "DropItHere.app" || $0.pathExtension.lowercased() == "app"
                   }) {
                    return found
                }
            }
        }
        return nil
    }

    private nonisolated static func validateAppBundle(at appURL: URL) throws {
        let infoPlistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw UpdateError.invalidAppBundle("Missing Info.plist.")
        }

        let bundleID = plist["CFBundleIdentifier"] as? String
        guard bundleID == Self.expectedBundleIdentifier else {
            throw UpdateError.invalidAppBundle("Unexpected bundle identifier (\(bundleID ?? "unknown")).")
        }

        guard let executableName = plist["CFBundleExecutable"] as? String else {
            throw UpdateError.invalidAppBundle("Missing executable entry.")
        }
        let executableURL = appURL
            .appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent(executableName)
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw UpdateError.invalidAppBundle("Missing executable binary.")
        }
    }

    // MARK: - Install & Relaunch

    private func performInPlaceInstallAndRelaunch(
        stagedAppURL: URL,
        locations: UpdateInstallLocations,
        stagingRoot: URL,
        targetVersion: String
    ) async throws {
        let fileManager = FileManager.default
        let targetParent = locations.targetAppURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: targetParent.path) {
            try fileManager.createDirectory(at: targetParent, withIntermediateDirectories: true)
        }

        let backupAppURL = stagingRoot.appendingPathComponent("DropItHere-Old.app", isDirectory: true)
        let scriptURL = stagingRoot.appendingPathComponent("apply_update.sh")
        let scriptContent = Self.generateInstallerShellScript()
        try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let pid = String(ProcessInfo.processInfo.processIdentifier)
        let extraOldPath = locations.extraOldAppToRemoveURL?.path ?? ""

        // Verify write access to target directory (and extra old app if removable).
        let needsAdminPrivileges = !fileManager.isWritableFile(atPath: targetParent.path)
            || (fileManager.fileExists(atPath: locations.targetAppURL.path)
                && !fileManager.isWritableFile(atPath: locations.targetAppURL.path))

        // Persist staged shelf snapshot before terminating and keep TempStorage intact across relaunch.
        let snapshot = ShelfManager.shared.snapshotForUpdate(targetVersion: targetVersion)
        try Self.savePendingShelfSnapshot(snapshot)
        isPreparingUpdateRelaunch = true

        if needsAdminPrivileges {
            let quotedArgs = [
                scriptURL.path,
                pid,
                stagedAppURL.path,
                locations.targetAppURL.path,
                extraOldPath,
                stagingRoot.path,
                backupAppURL.path
            ]
            .map(Self.shellSingleQuote)
            .joined(separator: " ")

            let command = "/bin/sh \(quotedArgs) </dev/null >/dev/null 2>&1 &"
            let appleScriptSource = "do shell script \(Self.appleScriptStringLiteral(command)) with administrator privileges"
            var errorDict: NSDictionary?
            let script = NSAppleScript(source: appleScriptSource)
            script?.executeAndReturnError(&errorDict)
            if let errorDict {
                isPreparingUpdateRelaunch = false
                let message = (errorDict[NSAppleScript.errorMessage] as? String)
                    ?? "Administrator authorization cancelled."
                throw UpdateError.permissionDenied(message)
            }
        } else {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [
                scriptURL.path,
                pid,
                stagedAppURL.path,
                locations.targetAppURL.path,
                extraOldPath,
                stagingRoot.path,
                backupAppURL.path
            ]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        }

        // Exit immediately so the detached helper swaps the bundle, deletes the old app, and relaunches.
        NSApp.terminate(nil)
    }

    // MARK: - Testable Pure Helpers

    static func parseLatestRelease(
        from data: Data,
        currentVersionString: String
    ) throws -> ReleaseUpdateInfo? {
        let decoder = JSONDecoder()
        let release = try decoder.decode(GitHubReleaseInfo.self, from: data)
        guard !release.draft, !release.prerelease else {
            return nil
        }

        guard let remoteVersion = AppVersion(parsing: release.tagName)
            ?? release.name.flatMap(AppVersion.init(parsing:)),
            let currentVersion = AppVersion(parsing: currentVersionString) else {
            throw UpdateError.invalidResponse
        }

        guard remoteVersion > currentVersion else {
            return nil
        }

        guard let asset = selectDownloadAsset(from: release.assets) else {
            return nil
        }

        return ReleaseUpdateInfo(
            version: remoteVersion,
            tagName: release.tagName,
            releaseNotes: release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            releasePageURL: release.htmlURL,
            downloadURL: asset.browserDownloadURL,
            assetName: asset.name,
            assetSize: asset.size
        )
    }

    static func selectDownloadAsset(from assets: [GitHubReleaseAsset]) -> GitHubReleaseAsset? {
        let lowercasedMatches: [(GitHubReleaseAsset, Int)] = assets.compactMap { asset in
            let lower = asset.name.lowercased()
            if lower.hasSuffix(".zip") {
                return (asset, lower.contains("dropithere") ? 0 : 1)
            }
            if lower.hasSuffix(".dmg") {
                return (asset, lower.contains("dropithere") ? 2 : 3)
            }
            return nil
        }
        return lowercasedMatches.min(by: { $0.1 < $1.1 })?.0
    }

    static func resolveInstallLocations(
        currentBundleURL: URL,
        applicationsDirectory: URL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    ) -> UpdateInstallLocations {
        let standardized = currentBundleURL.standardizedFileURL
        let path = standardized.path
        let isMountedVolume = path.hasPrefix("/Volumes/")
        let isTranslocated = path.contains("/AppTranslocation/")

        if isMountedVolume || isTranslocated {
            let target = applicationsDirectory
                .appendingPathComponent("DropItHere.app", isDirectory: true)
                .standardizedFileURL
            return UpdateInstallLocations(
                targetAppURL: target,
                extraOldAppToRemoveURL: isMountedVolume ? nil : standardized
            )
        }

        return UpdateInstallLocations(
            targetAppURL: standardized,
            extraOldAppToRemoveURL: nil
        )
    }

    static func generateInstallerShellScript() -> String {
        """
        #!/bin/sh
        PID="$1"
        STAGED_APP="$2"
        TARGET_APP="$3"
        EXTRA_OLD_APP="$4"
        STAGING_ROOT="$5"
        BACKUP_APP="$6"
        OPEN_CMD="${OPEN_APP_CMD:-/usr/bin/open}"

        # Wait until the old process has exited completely.
        i=0
        while [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null && [ $i -lt 120 ]; do
            sleep 0.15
            i=$((i + 1))
        done

        # Move existing app bundle aside so we can roll back if copy/move fails.
        if [ -e "$TARGET_APP" ]; then
            rm -rf "$BACKUP_APP"
            if ! mv "$TARGET_APP" "$BACKUP_APP"; then
                exit 1
            fi
        fi

        # Install the validated new version into target destination.
        if ! /usr/bin/ditto "$STAGED_APP" "$TARGET_APP" || [ ! -f "$TARGET_APP/Contents/Info.plist" ]; then
            rm -rf "$TARGET_APP"
            if [ -e "$BACKUP_APP" ]; then
                mv "$BACKUP_APP" "$TARGET_APP"
            fi
            if [ "$OPEN_CMD" = "/usr/bin/open" ]; then
                /usr/bin/open -n "$TARGET_APP" >/dev/null 2>&1 || true
            fi
            exit 1
        fi

        # Update succeeded: remove old bundle copies while leaving UserDefaults/AppSupport intact.
        rm -rf "$BACKUP_APP"
        if [ -n "$EXTRA_OLD_APP" ] && [ "$EXTRA_OLD_APP" != "$TARGET_APP" ] && [ -e "$EXTRA_OLD_APP" ]; then
            rm -rf "$EXTRA_OLD_APP" 2>/dev/null || true
        fi

        /usr/bin/xattr -cr "$TARGET_APP" >/dev/null 2>&1 || true

        if [ "$OPEN_CMD" = "/usr/bin/open" ]; then
            /usr/bin/open -n "$TARGET_APP" >/dev/null 2>&1 || true
        fi

        rm -rf "$STAGING_ROOT" >/dev/null 2>&1 || true
        exit 0
        """
    }

    // MARK: - Snapshot Persistence

    static var defaultAppSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("DropItHere", isDirectory: true)
    }

    static func savePendingShelfSnapshot(
        _ snapshot: ShelfUpdateSnapshot,
        in directory: URL = defaultAppSupportDirectory
    ) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("pending-update-shelf.json")
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
    }

    static func consumePendingShelfSnapshot(
        from directory: URL = defaultAppSupportDirectory
    ) -> ShelfUpdateSnapshot? {
        let fileURL = directory.appendingPathComponent("pending-update-shelf.json")
        guard let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        try? FileManager.default.removeItem(at: fileURL)
        return try? JSONDecoder().decode(ShelfUpdateSnapshot.self, from: data)
    }

    // MARK: - Process & Escaping Helpers

    @discardableResult
    private nonisolated static func runTool(executable: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        process.waitUntilExit()

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: outData, encoding: .utf8) ?? ""
        let errorOutput = String(data: errData, encoding: .utf8) ?? ""

        guard process.terminationStatus == 0 else {
            let detail = errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            throw UpdateError.commandFailed(detail.isEmpty ? "Exit code \(process.terminationStatus)" : detail)
        }
        return output
    }

    private nonisolated static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private nonisolated static func appleScriptStringLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let expectedSize: Int64
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?

    init(expectedSize: Int64, onProgress: @escaping @Sendable (Double) -> Void) {
        self.expectedSize = expectedSize
        self.onProgress = onProgress
    }

    func download(request: URLRequest, using session: URLSession) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                self.continuation = continuation
            }
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let denominator = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedSize
        guard denominator > 0 else { return }
        let ratio = min(max(Double(totalBytesWritten) / Double(denominator), 0.0), 1.0)
        onProgress(ratio)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let stableTemp = FileManager.default.temporaryDirectory
            .appendingPathComponent("DropItHere-Download-\(UUID().uuidString)-\(location.lastPathComponent)")
        do {
            try FileManager.default.moveItem(at: location, to: stableTemp)
            resumeOnce(with: .success(stableTemp))
        } catch {
            resumeOnce(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            resumeOnce(with: .failure(error))
        }
    }

    private func resumeOnce(with result: Result<URL, Error>) {
        let cont = lock.withLock { () -> CheckedContinuation<URL, Error>? in
            let current = continuation
            continuation = nil
            return current
        }
        cont?.resume(with: result)
    }
}
