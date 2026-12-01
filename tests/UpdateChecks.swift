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

    /// The swap script waits for the old process, replaces the app and leaves no backup behind.
    static func checkSwapScript() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "daylanes-swap-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let target = root.appending(path: "Apps folder/Daylanes.app")
        let staged = root.appending(path: "Updates/0.5.0/Daylanes.app")
        for (app, text) in [(target, "old"), (staged, "new")] {
            try files.createDirectory(at: app, withIntermediateDirectories: true)
            try text.write(to: app.appending(path: "version"), atomically: true, encoding: .utf8)
        }
        let script = root.appending(path: "swap.sh")
        try UpdateInstaller.swapScript.write(to: script, atomically: true, encoding: .utf8)

        // A stand-in for the old app that isn't our child, so it is reaped (not left a zombie) on exit.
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
        let swap = Process()
        swap.executableURL = URL(fileURLWithPath: "/bin/sh")
        swap.arguments = [script.path, pid, staged.path, target.path, "0"]
        try swap.run()
        swap.waitUntilExit()
        precondition(kill(Int32(pid)!, 0) != 0, "the swap ran before the old app quit")
        precondition(swap.terminationStatus == 0)
        let installed = try String(contentsOf: target.appending(path: "version"), encoding: .utf8)
        precondition(installed == "new")
        precondition(!files.fileExists(atPath: staged.path))
        precondition(!files.fileExists(atPath: root.appending(path: "Updates/0.5.0/Previous.app").path))
    }
}
