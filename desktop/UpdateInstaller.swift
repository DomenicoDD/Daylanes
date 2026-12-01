import Foundation
import CryptoKit
import Security

/// Downloads a newer Daylanes, checks it, and swaps it in for this copy (docs/UPDATES.md).
///
/// The new app is accepted only when it is signed by the same Apple team as this copy, carries the same
/// bundle ID, passes Gatekeeper (so it is notarized), is exactly the version the feed names and that
/// version is newer than this one. When the feed lists a SHA-256 for the disk image, that must match too.
///
/// Installing happens after Daylanes quits: a small shell script waits for this process to exit, moves
/// the old app aside, moves the new one into its place and opens it. If the move fails, the old app is
/// put back. Data, settings and the licence live outside the app bundle, so they are untouched.
enum UpdateInstaller {
    enum Failure: LocalizedError {
        case download(String)
        case checksum
        case image(String)
        case signature(String)
        case version(String)
        case install(String)

        var errorDescription: String? {
            switch self {
            case .download(let detail): "The download failed. \(detail)"
            case .checksum: "The downloaded installer doesn't match the published checksum."
            case .image(let detail): "The installer couldn't be opened. \(detail)"
            case .signature(let detail): "The new version didn't pass the security check. \(detail)"
            case .version(let detail): detail
            case .install(let detail): "The update couldn't be installed. \(detail)"
            }
        }
    }

    // MARK: Can this copy update itself?

    /// The Apple team that signed this copy, or nil for ad hoc and unsigned builds, which never update
    /// themselves because there is nothing to match the new version's signature against.
    static let currentTeam: String? = {
        var me: SecCode?
        var code: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &code) == errSecSuccess, let code else { return nil }
        return teamIdentifier(of: code)
    }()

    static var currentBundle: URL { Bundle.main.bundleURL }

    static var bundleIdentifier: String { Bundle.main.bundleIdentifier ?? "com.domenicodidonna.tracker" }

    /// Why this copy can't replace itself, in a sentence for the update alert, or nil when it can.
    static func replacementProblem(for bundle: URL = currentBundle) -> String? {
        if currentTeam == nil {
            return "This copy isn't signed for automatic updates."
        }
        // A copy opened straight from the disk image or from Downloads runs from a read-only location.
        let readOnly = (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
        if readOnly || bundle.path.contains("/AppTranslocation/") {
            return "Daylanes is running from the installer or a read-only location. Drag it into Applications first, then it can update itself."
        }
        let files = FileManager.default
        guard files.isWritableFile(atPath: bundle.deletingLastPathComponent().path),
              files.isWritableFile(atPath: bundle.path) else {
            return "Daylanes can't replace itself in \(bundle.deletingLastPathComponent().path) because that folder isn't writable for your account."
        }
        return nil
    }

    // MARK: Download and check

    /// Where downloads and the checked new app wait until the restart.
    static var stagingRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: bundleIdentifier, directoryHint: .isDirectory)
            .appending(path: "Updates", directoryHint: .isDirectory)
    }

    /// Downloads the installer for `feed`, checks it and returns the new app, ready to swap in. A copy
    /// already downloaded for the same version is checked again and reused.
    static func prepare(_ feed: UpdateFeed, architecture: String = UpdateFeed.currentArchitecture,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let installer = feed.installer(for: architecture) else {
            throw Failure.download("There's no installer for this Mac in the update feed.")
        }
        let files = FileManager.default
        let folder = stagingRoot.appending(path: safeName(feed.version), directoryHint: .isDirectory)
        let staged = folder.appending(path: currentBundle.lastPathComponent, directoryHint: .isDirectory)
        if files.fileExists(atPath: staged.path) {
            if (try? await check(staged, version: feed.version)) != nil {
                progress(1)
                return staged
            }
        }
        // Earlier versions and half-finished attempts are no longer needed.
        try? files.removeItem(at: stagingRoot)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)

        let image = try await download(installer, to: folder.appending(path: "Update.dmg"), progress: progress)
        if let expected = feed.checksum(for: architecture) {
            guard try sha256(of: image) == expected.lowercased() else { throw Failure.checksum }
        }
        try await Task.detached { try copyApp(from: image, to: staged) }.value
        try? files.removeItem(at: image)
        try await check(staged, version: feed.version)
        return staged
    }

    private static func download(_ url: URL, to destination: URL,
                                 progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("Daylanes/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")",
                         forHTTPHeaderField: "User-Agent")
        let observer = ProgressObserver()
        return try await withCheckedThrowingContinuation { continuation in
            let task = URLSession.shared.downloadTask(with: request) { location, response, error in
                observer.stop()
                if let error {
                    continuation.resume(throwing: Failure.download(error.localizedDescription))
                    return
                }
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), let location else {
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    continuation.resume(throwing: Failure.download("The server answered \(status)."))
                    return
                }
                // The temporary file disappears when this handler returns, so move it first.
                do {
                    try? FileManager.default.removeItem(at: destination)
                    try FileManager.default.moveItem(at: location, to: destination)
                    continuation.resume(returning: destination)
                } catch {
                    continuation.resume(throwing: Failure.download(error.localizedDescription))
                }
            }
            observer.watch(task.progress, report: progress)
            task.resume()
        }
    }

    /// Mounts the disk image privately, copies the app out of it and unmounts it again.
    private static func copyApp(from image: URL, to staged: URL) throws {
        let files = FileManager.default
        let mount = image.deletingLastPathComponent().appending(path: "mount", directoryHint: .isDirectory)
        try? files.removeItem(at: mount)
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        do {
            try run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen",
                                         "-mountpoint", mount.path])
        } catch {
            throw Failure.image(error.localizedDescription)
        }
        defer {
            _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
            try? files.removeItem(at: mount)
        }
        let apps = (try? files.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)) ?? []
        guard let app = apps.first(where: {
            $0.pathExtension == "app" && Bundle(url: $0)?.bundleIdentifier == bundleIdentifier
        }) else {
            throw Failure.image("It doesn't contain Daylanes.")
        }
        try? files.removeItem(at: staged)
        do {
            try run("/usr/bin/ditto", [app.path, staged.path])
        } catch {
            throw Failure.image(error.localizedDescription)
        }
    }

    /// The checks every new app must pass before it may replace this one.
    @discardableResult
    static func check(_ app: URL, version expected: String) async throws -> URL {
        guard let team = currentTeam else { throw Failure.signature("This copy isn't signed.") }
        try await Task.detached {
            try verifySignature(of: app, team: team)
            do {
                try run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path])
            } catch {
                throw Failure.signature("Gatekeeper rejected it: \(error.localizedDescription)")
            }
        }.value
        let info = Bundle(url: app)?.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        guard version == expected else {
            throw Failure.version("The download contains version \(version), not \(expected).")
        }
        guard UpdateFeed.isNewer(version, than: installed) else {
            throw Failure.version("Version \(version) isn't newer than \(installed).")
        }
        return app
    }

    /// Signed by Apple's Developer ID chain, for this team, with this bundle ID, and intact.
    static func verifySignature(of app: URL, team: String) throws {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            throw Failure.signature("It isn't signed.")
        }
        let rule = "anchor apple generic and identifier \"\(bundleIdentifier)\" and certificate leaf[subject.OU] = \"\(team)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement else {
            throw Failure.signature("The signing rule couldn't be built.")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        let status = SecStaticCodeCheckValidity(code, flags, requirement)
        guard status == errSecSuccess else {
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            throw Failure.signature(reason)
        }
    }

    static func teamIdentifier(of code: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    static func sha256(of file: URL) throws -> String {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Swap and relaunch

    /// Waits for `pid` to exit, then replaces `target` with `new` and opens it. Arguments, never
    /// interpolated: $1 pid, $2 new app, $3 app to replace, $4 1 to reopen.
    static let swapScript = #"""
    #!/bin/sh
    pid=$1 new=$2 target=$3 reopen=$4
    waited=0
    while kill -0 "$pid" 2>/dev/null; do
      waited=$((waited + 1))
      [ "$waited" -gt 1200 ] && exit 1
      sleep 0.1
    done
    backup="$(dirname "$new")/Previous.app"
    rm -rf "$backup"
    if mv "$target" "$backup"; then
      if mv "$new" "$target" || /usr/bin/ditto "$new" "$target"; then
        rm -rf "$backup"
      else
        rm -rf "$target"
        mv "$backup" "$target"
      fi
    fi
    [ "$reopen" = 1 ] && /usr/bin/open "$target"
    exit 0
    """#

    /// Starts the script that swaps in `staged` once this process has quit. The caller then quits.
    static func scheduleSwap(of staged: URL, replacing target: URL = currentBundle, reopen: Bool = true) throws {
        let script = staged.deletingLastPathComponent().appending(path: "swap.sh")
        try swapScript.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier),
                             staged.path, target.path, reopen ? "1" : "0"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw Failure.install(error.localizedDescription)
        }
    }

    // MARK: Helpers

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "Daylanes.Update", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: text.isEmpty ? "\(tool) failed." : text])
        }
        return text
    }

    /// Keeps a version string safe to use as a folder name.
    static func safeName(_ version: String) -> String {
        let kept = version.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
        return kept.isEmpty ? "next" : kept
    }
}

/// Reports a download's progress until the download ends.
private final class ProgressObserver: @unchecked Sendable {
    private let lock = NSLock()
    private var observation: NSKeyValueObservation?

    func watch(_ progress: Progress, report: @escaping @Sendable (Double) -> Void) {
        let observation = progress.observe(\.fractionCompleted, options: [.new]) { progress, _ in
            report(progress.fractionCompleted)
        }
        lock.lock()
        self.observation = observation
        lock.unlock()
    }

    func stop() {
        lock.lock()
        observation?.invalidate()
        observation = nil
        lock.unlock()
    }
}
