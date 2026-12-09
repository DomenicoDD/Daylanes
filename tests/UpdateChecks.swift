import Foundation

@main
struct UpdateChecks {
    static func main() throws {
        precondition(UpdateFeed.isNewer("0.5.0", than: "0.4.1"))
        precondition(UpdateFeed.isNewer("0.10.0", than: "0.9.9"))
        precondition(UpdateFeed.isNewer("1.0.1", than: "1.0"))
        precondition(!UpdateFeed.isNewer("1.0", than: "1.0.0"))
        precondition(!UpdateFeed.isNewer("0.4.1", than: "0.4.1"))
        precondition(!UpdateFeed.isNewer("0.4.0", than: "0.4.1"))
        precondition(!UpdateFeed.isNewer("0.4.1-beta", than: "0.4.1"))
        precondition(UpdateFeed.isNewer("v0.5", than: "0.4.9"))

        let json = #"""
        {"version": "0.5.0", "released": "2026-12-01", "notes": "Faster timeline.",
         "page": "https://daylanes.app/download",
         "downloads": {"arm64": "https://downloads.daylanes.app/Daylanes-0.5.0-arm64.dmg"}}
        """#
        let feed = try JSONDecoder().decode(UpdateFeed.self, from: Data(json.utf8))
        precondition(feed.version == "0.5.0" && feed.notes == "Faster timeline.")
        precondition(feed.download(for: "arm64")?.lastPathComponent == "Daylanes-0.5.0-arm64.dmg")
        precondition(feed.download(for: "x86_64")?.absoluteString == "https://daylanes.app/download")

        let minimal = try JSONDecoder().decode(UpdateFeed.self, from: Data(#"{"version": "0.4.1"}"#.utf8))
        precondition(minimal.download(for: "arm64") == nil)

        // The in-app install only uses a DMG, never the web page, and checks the checksum when listed.
        precondition(feed.installer(for: "arm64")?.lastPathComponent == "Daylanes-0.5.0-arm64.dmg")
        precondition(feed.installer(for: "x86_64") == nil)
        let sum = String(repeating: "aB", count: 32)
        let summed = try JSONDecoder().decode(UpdateFeed.self, from: Data(
            #"{"version": "0.5.0", "sha256": {"arm64": "\#(sum)", "x86_64": "not-a-hash"}}"#.utf8))
        precondition(summed.checksum(for: "arm64") == sum.lowercased())
        precondition(summed.checksum(for: "x86_64") == nil)
        precondition(feed.checksum(for: "arm64") == nil)
        precondition(UpdateInstaller.safeName("0.5.0") == "0.5.0")
        precondition(UpdateInstaller.safeName("../../x") == "....x")
        precondition(UpdateInstaller.safeName("/") == "next")

        try checkSwapScript()
        print("UpdateChecks passed")
    }

    /// The swap script waits for the old app to quit, swaps in a verified new app, keeps the old one as
    /// Previous.app, and never leaves the installed app missing or broken when something fails.
    static func checkSwapScript() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "daylanes-swap-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let target = root.appending(path: "Apps folder/Daylanes.app")
        let staged = root.appending(path: "Updates/0.5.0/Daylanes.app")
        let previous = root.appending(path: "Updates/0.5.0/Previous.app")
        let log = root.appending(path: "Logs/update.log")
        let script = root.appending(path: "swap.sh")
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try UpdateInstaller.swapScript.write(to: script, atomically: true, encoding: .utf8)

        func version(_ app: URL) -> String? {
            NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
        }
        func reset() throws {
            for url in [target.deletingLastPathComponent(), staged.deletingLastPathComponent()] {
                try? files.removeItem(at: url)
            }
            try makeApp(at: target, version: "0.4.10")
            try makeApp(at: staged, version: "0.5.0")
        }
        func leftovers() -> [String] {
            ((try? files.contentsOfDirectory(atPath: target.deletingLastPathComponent().path)) ?? [])
                .filter { $0 != "Daylanes.app" }
        }

        // 1. A normal update: waits for the old process, installs the new app, keeps the old one.
        try reset()
        let pid = try backgroundPid()
        let status = try runSwap(script, [pid, staged.path, target.path, "0", "0.5.0", log.path])
        precondition(kill(Int32(pid)!, 0) != 0, "the swap ran before the old app quit")
        precondition(status == 0)
        precondition(version(target) == "0.5.0")
        precondition(version(previous) == "0.4.10")
        precondition(files.fileExists(atPath: staged.path), "the staged copy stays for a retry")
        precondition(leftovers().isEmpty, "no temporary bundles left in the apps folder: \(leftovers())")
        let written = try String(contentsOf: log, encoding: .utf8)
        precondition(written.contains("finished: installed 0.5.0"), written)

        // 2. An incomplete download (the 0.5.1 failure): the installed app is never touched.
        try reset()
        try files.removeItem(at: staged.appending(path: "Contents/MacOS"))
        let code1 = try runSwap(script, ["1", staged.path, target.path, "0", "0.5.0", log.path])
        precondition(code1 == 1)
        precondition(version(target) == "0.4.10")
        precondition(leftovers().isEmpty)

        // 3. The wrong version staged: the installed app is never touched.
        try reset()
        let code2 = try runSwap(script, ["1", staged.path, target.path, "0", "0.6.0", log.path])
        precondition(code2 == 1)
        precondition(version(target) == "0.4.10")

        // 4. A staged app whose signature no longer matches its contents: rejected before the swap.
        try reset()
        try "tampered".write(to: staged.appending(path: "Contents/Resources/extra.txt"), atomically: true, encoding: .utf8)
        let code3 = try runSwap(script, ["1", staged.path, target.path, "0", "0.5.0", log.path])
        precondition(code3 == 1)
        precondition(version(target) == "0.4.10")
        precondition(leftovers().isEmpty)

        // 5. The apps folder can't be written: the installed app stays where it is.
        try reset()
        let folder = target.deletingLastPathComponent()
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let locked = try runSwap(script, ["1", staged.path, target.path, "0", "0.5.0", log.path])
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        precondition(locked == 1)
        precondition(version(target) == "0.4.10")
        precondition(leftovers().isEmpty)

        // 6. Two copies started at once (a double click while quitting, the 0.5.1 failure): exactly one
        // installs, the app is intact, and no temporary bundles are left.
        try reset()
        let waitFor = try backgroundPid()
        let first = Process(), second = Process()
        for swap in [first, second] {
            swap.executableURL = URL(fileURLWithPath: "/bin/sh")
            swap.arguments = [script.path, waitFor, staged.path, target.path, "0", "0.5.0", log.path]
            try swap.run()
        }
        first.waitUntilExit()
        second.waitUntilExit()
        precondition(first.terminationStatus == 0 && second.terminationStatus == 0)
        precondition(version(target) == "0.5.0")
        precondition(version(previous) == "0.4.10")
        precondition(leftovers().isEmpty, "leftovers after a double start: \(leftovers())")
        precondition(!files.fileExists(atPath: staged.deletingLastPathComponent().appending(path: "swap.lock").path))

        // 7. A stale lock from a swap that died doesn't block the next one.
        try reset()
        let stale = staged.deletingLastPathComponent().appending(path: "swap.lock")
        try files.createDirectory(at: stale, withIntermediateDirectories: true)
        try "99999999".write(to: stale.appending(path: "pid"), atomically: true, encoding: .utf8)
        let code4 = try runSwap(script, ["1", staged.path, target.path, "0", "0.5.0", log.path])
        precondition(code4 == 0)
        precondition(version(target) == "0.5.0")

        // 8. Nothing installed yet: the new app is simply put in place.
        try reset()
        try files.removeItem(at: target)
        let code5 = try runSwap(script, ["1", staged.path, target.path, "0", "0.5.0", log.path])
        precondition(code5 == 0)
        precondition(version(target) == "0.5.0")
    }

    /// A small signed app bundle (ad hoc) with the given version.
    static func makeApp(at app: URL, version: String) throws {
        let files = FileManager.default
        let contents = app.appending(path: "Contents")
        try files.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try files.createDirectory(at: contents.appending(path: "Resources"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleExecutable": "Daylanes", "CFBundleIdentifier": "com.example.daylanes-swap-test",
                                  "CFBundleShortVersionString": version, "CFBundleVersion": "1",
                                  "CFBundlePackageType": "APPL"]
        info.write(to: contents.appending(path: "Info.plist"), atomically: true)
        try files.copyItem(atPath: "/usr/bin/true", toPath: contents.appending(path: "MacOS/Daylanes").path)
        try "v\(version)".write(to: contents.appending(path: "Resources/version.txt"), atomically: true, encoding: .utf8)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", app.path]
        sign.standardOutput = FileHandle.nullDevice
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        precondition(sign.terminationStatus == 0, "couldn't ad hoc sign the test app")
    }

    /// A stand-in for the old app that isn't our child, so it is reaped (not left a zombie) on exit.
    static func backgroundPid() throws -> String {
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = ["-c", "sleep 0.5 >/dev/null 2>&1 & echo $!"]
        let output = Pipe()
        launcher.standardOutput = output
        try launcher.run()
        launcher.waitUntilExit()
        let pid = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(Int32(pid) != nil)
        return pid
    }

    static func runSwap(_ script: URL, _ arguments: [String]) throws -> Int32 {
        let swap = Process()
        swap.executableURL = URL(fileURLWithPath: "/bin/sh")
        swap.arguments = [script.path] + arguments
        try swap.run()
        swap.waitUntilExit()
        return swap.terminationStatus
    }
}
