import AppKit
import SwiftUI

/// Looks for a newer Daylanes on daylanes.app: shortly after launch, then every hour while the app
/// runs, right after the Mac wakes, and whenever someone chooses Check for Updates… in the app menu. The request carries no
/// install ID or licence key. A newer version shows a small notice at the bottom of the sidebar.
///
/// Official builds then download and check the new version in the background (UpdateInstaller). Once
/// it is ready, the notice reads Restart to Update: one click quits Daylanes, swaps in the new app and
/// reopens it.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum InstallState: Equatable {
        case idle
        case downloading(Double)
        case preparing
        case ready(URL)
        case failed(String)
    }

    /// The newer version, when there is one.
    @Published private(set) var available: UpdateFeed?
    @Published private(set) var checking = false
    @Published private(set) var install: InstallState = .idle

    private var started = false
    /// The request under way, shared so a manual check during a background one still gets an answer.
    private var inFlight: Task<UpdateFeed?, Error>?
    private var preparing: Task<Void, Never>?
    /// Set by Install and Restart in the update alert: restart as soon as the download is checked.
    private var restartWhenReady = false
    private var readyVersion: String?
    /// Set once the swap has been started, so it is never started twice.
    private var restarting = false
    private let interval: TimeInterval = 3600
    /// When the last background check started, so waking the Mac doesn't check again straight away.
    private var lastCheck: Date?
    private var activeObserver: NSObjectProtocol?

    var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Why this copy can't update itself (a build from source, or not in Applications), or nil.
    var installProblem: String? {
        #if TRACKER_PAYMENTS
        UpdateInstaller.replacementProblem()
        #else
        "Builds from source update from source."
        #endif
    }

    func start() {
        guard !started else { return }
        started = true
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                // Give the network a moment to come back after sleep.
                try? await Task.sleep(for: .seconds(30))
                UpdateChecker.shared.checkInBackground(ifOlderThan: 15 * 60)
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(10))
            while true {
                checkInBackground(ifOlderThan: interval - 60)
                // Short naps, so a Mac that slept through the hour still checks soon after it wakes.
                try? await Task.sleep(for: .seconds(10 * 60))
            }
        }
    }

    /// A quiet check: a newer version only shows the sidebar notice and starts downloading.
    private func checkInBackground(ifOlderThan age: TimeInterval) {
        if let lastCheck, Date().timeIntervalSince(lastCheck) < age { return }
        lastCheck = Date()
        Task { _ = try? await fetch() }
    }

    /// Check for Updates…: always answers, even when nothing is new or the check fails.
    func checkNow() {
        Task {
            let alert = NSAlert()
            do {
                if let feed = try await fetch() {
                    show(feed)
                    return
                }
                alert.messageText = "Daylanes is up to date"
                alert.informativeText = "You have the newest version, \(installedVersion)."
            } catch {
                alert.alertStyle = .warning
                alert.messageText = "Daylanes couldn't check for updates"
                alert.informativeText = "\(error.localizedDescription) Check your internet connection and try again."
            }
            NSApp.activate()
            alert.runModal()
        }
    }

    /// The sidebar notice. Restarts straight away once the update is ready; otherwise explains what's
    /// new and offers to install it (or to download it, for a copy that can't update itself).
    func noticeClicked(_ feed: UpdateFeed) {
        if isReady { restartToUpdate() } else { show(feed) }
    }

    /// The last version whose dialog was shown, so the automatic prompt doesn't repeat one already seen.
    private static let offeredKey = "UpdateOfferedVersion"

    func show(_ feed: UpdateFeed) {
        UserDefaults.standard.set(feed.version, forKey: Self.offeredKey)
        let alert = NSAlert()
        alert.messageText = "Daylanes \(feed.version) is available"
        var text = "You have \(installedVersion)."
        if let notes = feed.notes, !notes.isEmpty { text += "\n\n" + notes }
        let problem = installProblem
        if problem == nil, feed.installer(for: UpdateFeed.currentArchitecture) != nil {
            if case .failed(let reason) = install { text += "\n\nThe last attempt failed: \(reason)" }
            text += "\n\nDaylanes will quit, update itself and open again. Your data and licence stay as they are."
            alert.informativeText = text
            alert.addButton(withTitle: isReady ? "Restart to Update" : "Install and Restart")
            alert.addButton(withTitle: "Later")
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if isReady {
                restartToUpdate()
            } else {
                restartWhenReady = true
                prepare(feed)
            }
            return
        }
        #if TRACKER_PAYMENTS
        if let problem { text += "\n\n" + problem }
        #endif
        text += "\n\nDownload it, open the installer and drag Daylanes into Applications to replace this copy. Your data and licence stay as they are."
        alert.informativeText = text
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { download(feed) }
    }

    func download(_ feed: UpdateFeed) {
        #if TRACKER_PAYMENTS
        let link = feed.download(for: UpdateFeed.currentArchitecture)
        #else
        // A build from source updates from source; the official installer would ask for a licence.
        let link = URL(string: "https://github.com/DomenicoDD/Daylanes")
        #endif
        if let link { NSWorkspace.shared.open(link) }
    }

    /// True only when the checked download is the version the feed currently offers.
    private var isReady: Bool {
        if case .ready = install, readyVersion == available?.version { return true }
        return false
    }

    /// Downloads and checks `feed` in the background, unless that is already done or under way. A
    /// failed attempt is tried again at the next check, or when someone picks Install and Restart.
    private func prepare(_ feed: UpdateFeed) {
        guard installProblem == nil, feed.installer(for: UpdateFeed.currentArchitecture) != nil else { return }
        if isReady, readyVersion == feed.version {
            if restartWhenReady { restartToUpdate() }
            return
        }
        guard preparing == nil else { return }
        install = .downloading(0)
        preparing = Task {
            do {
                let app = try await UpdateInstaller.prepare(feed) { fraction in
                    Task { @MainActor in
                        guard case .downloading = UpdateChecker.shared.install else { return }
                        UpdateChecker.shared.install = fraction >= 1 ? .preparing : .downloading(fraction)
                    }
                }
                preparing = nil
                // A newer version may have appeared while this one downloaded: get that one instead.
                if let latest = available, latest.version != feed.version {
                    install = .idle
                    prepare(latest)
                    return
                }
                install = .ready(app)
                readyVersion = feed.version
                if restartWhenReady { restartToUpdate() } else { offerOnce(feed) }
            } catch {
                install = .failed(error.localizedDescription)
                preparing = nil
                if restartWhenReady {
                    restartWhenReady = false
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "Daylanes couldn't update itself"
                    alert.informativeText = "\(error.localizedDescription)\n\nYou can download the new version and install it by hand instead."
                    alert.addButton(withTitle: "Download")
                    alert.addButton(withTitle: "Cancel")
                    NSApp.activate()
                    if alert.runModal() == .alertFirstButtonReturn { download(feed) }
                }
            }
        }
    }

    /// Once a background download is ready, asks once per version whether to restart now. Waits until
    /// Daylanes is in front, so the question never pops up over another app. The sidebar notice stays.
    private func offerOnce(_ feed: UpdateFeed) {
        guard UserDefaults.standard.string(forKey: Self.offeredKey) != feed.version else { return }
        guard NSApp.isActive else {
            guard activeObserver == nil else { return }
            activeObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { _ in
                Task { @MainActor in
                    let updates = UpdateChecker.shared
                    if let observer = updates.activeObserver { NotificationCenter.default.removeObserver(observer) }
                    updates.activeObserver = nil
                    if updates.isReady, let latest = updates.available { updates.offerOnce(latest) }
                }
            }
            return
        }
        show(feed)
    }

    /// Quits Daylanes; a helper swaps in the new version and opens it again.
    /// Runs once: quitting can take a moment while the recorder saves, and a second click on the notice
    /// in that time must not start a second swap (that is how the 0.5.1 update lost the app).
    func restartToUpdate() {
        guard !restarting, isReady, case .ready(let app) = install else { return }
        restartWhenReady = false
        restarting = true
        do {
            try UpdateInstaller.scheduleSwap(of: app, version: readyVersion)
            // Quit from the run loop, never from inside this call: it often runs in a main-actor task
            // (after a download, or from the update dialog), and while that task is still running no
            // other main-actor work can, so the recorder's final save would never answer AppKit's quit
            // request. 0.5.3 hung that way and the update never installed.
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
        } catch {
            restarting = false
            install = .failed(error.localizedDescription)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Daylanes couldn't update itself"
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
    }

    /// Downloads the feed and returns it when it names a newer version than this one. A call made
    /// while a request is under way waits for that request instead of starting another.
    @discardableResult
    private func fetch() async throws -> UpdateFeed? {
        if let inFlight { return try await inFlight.value }
        let task = Task { try await loadFeed() }
        inFlight = task
        checking = true
        defer {
            inFlight = nil
            checking = false
        }
        return try await task.value
    }

    private func loadFeed() async throws -> UpdateFeed? {
        var request = URLRequest(url: UpdateFeed.address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Daylanes/\(installedVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let feed = try JSONDecoder().decode(UpdateFeed.self, from: data)
        available = UpdateFeed.isNewer(feed.version, than: installedVersion) ? feed : nil
        if let available { prepare(available) }
        return available
    }
}

/// About Daylanes (with who makes it and how to reach them) and Check for Updates… in the app menu.
struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Daylanes") { AboutPanel.show() }
            Button("Check for Updates…") { UpdateChecker.shared.checkNow() }
        }
    }
}

/// The standard About window, plus the maker, website and support address under the version. The
/// copyright line comes from NSHumanReadableCopyright in Info.plist.
@MainActor
enum AboutPanel {
    static func show() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style,
        ]
        let credits = NSMutableAttributedString(string: "Made by Domenico Marco Di Donna\n", attributes: base)
        func link(_ title: String, _ url: String) -> NSAttributedString {
            var attributes = base
            attributes[.link] = URL(string: url)
            return NSAttributedString(string: title, attributes: attributes)
        }
        credits.append(link("daylanes.app", "https://daylanes.app"))
        credits.append(NSAttributedString(string: "  ·  ", attributes: base))
        credits.append(link("support@daylanes.app", "mailto:support@daylanes.app"))
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}

/// A small pill for the bottom of the sidebar, shown only when a newer version exists. While the new
/// version downloads it shows the progress; once it is checked it reads Restart to Update.
struct UpdateAvailableNotice: View {
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        if let feed = updates.available {
            Button {
                updates.noticeClicked(feed)
            } label: {
                HStack(spacing: 7) {
                    icon
                    Text(title)
                        .foregroundStyle(Color.white.opacity(0.9))
                    Spacer(minLength: 4)
                    Text(feed.version)
                        .foregroundStyle(Color.white.opacity(0.55))
                        .monospacedDigit()
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Theme.sidebarSelected, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(help(feed))
            .accessibilityLabel("\(title): Daylanes \(feed.version)")
        }
    }

    private var title: String {
        switch updates.install {
        case .ready: "Restart to Update"
        case .downloading(let fraction) where fraction > 0: "Downloading \(Int(fraction * 100))%"
        case .downloading, .preparing: "Getting update…"
        case .idle, .failed: "Update available"
        }
    }

    @ViewBuilder private var icon: some View {
        switch updates.install {
        case .downloading(let fraction) where fraction > 0:
            ProgressView(value: fraction)
                .progressViewStyle(.circular)
                .controlSize(.mini)
                .tint(Theme.accent)
        case .downloading, .preparing:
            ProgressView().controlSize(.mini)
        case .ready:
            Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(Theme.accent)
        case .idle, .failed:
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.accent)
        }
    }

    private func help(_ feed: UpdateFeed) -> String {
        switch updates.install {
        case .ready: "Daylanes \(feed.version) is ready. Click to quit, update and reopen Daylanes."
        case .downloading, .preparing: "Downloading Daylanes \(feed.version). Click to see what's new."
        case .idle, .failed: "Daylanes \(feed.version) is available. Click to see what's new and install it."
        }
    }
}
