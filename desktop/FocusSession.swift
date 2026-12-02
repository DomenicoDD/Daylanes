import Foundation

struct ForegroundApp: Equatable {
    let id: String
    let name: String

    var displayName: String { Self.displayName(name, bundleID: id) }

    static func displayName(_ name: String, bundleID: String?) -> String {
        bundleID == "com.openai.codex" ? "Codex" : name
    }
}

struct FocusObservation {
    let at: Date
    let uptime: TimeInterval
    var app: ForegroundApp?
    let idle: TimeInterval
    var match: FocusRule? = nil
    var github: GitHubPage? = nil
    var client: String? = nil
    /// The Slack workspace on screen, in the desktop app or a browser tab.
    var slack: SlackWorkspace? = nil
    /// The Chrome profile of the tab on screen, when its window title identified it.
    var chromeProfileID: String? = nil
    /// The window title and page address, when Settings keeps them.
    var detail: ActivityDetail? = nil
}

/// A window title and page address (origin and path only) the person spent time on.
struct ActivityDetail: Hashable, Encodable {
    let title: String
    let address: String

    /// What decides that the person moved on: the page in a browser, otherwise the window title without
    /// the unread counts and markers apps put in front of it ("(3) Inbox", "• Draft").
    var place: String {
        if !address.isEmpty { return address }
        var text = Substring(title)
        while true {
            let trimmed = text.drop { $0 == " " || $0 == "•" || $0 == "*" }
            if trimmed.first == "(", let close = trimmed.firstIndex(of: ")"),
               trimmed[trimmed.index(after: trimmed.startIndex)..<close].allSatisfy(\.isNumber) {
                text = trimmed[trimmed.index(after: close)...]
            } else {
                text = trimmed
                break
            }
        }
        return String(text)
    }
}

struct FocusBlock: Encodable, Identifiable {
    let id = UUID()
    let app: ForegroundApp
    let start: Date
    let match: FocusRule?
    let github: GitHubPage?
    let client: String?
    var slack: SlackWorkspace? = nil
    var chromeProfileID: String? = nil
    var end: Date
    var closed = false
    /// Time on each title and address during the block, sent only when Settings keeps them.
    var details: [ActivityDetail: TimeInterval] = [:]

    enum CodingKeys: String, CodingKey {
        case id, appID = "app_id", appName = "app_name"
        case start = "started_at", end = "ended_at", closed, match, github, client, ignored, details
        case slackWorkspaceID = "slack_workspace_id", slackWorkspace = "slack_workspace"
        case chromeProfileID = "chrome_profile_id"
    }

    private struct DetailTime: Encodable {
        let title: String, address: String, millis: Int64
    }

    func encode(to encoder: Encoder) throws {
        var output = encoder.container(keyedBy: CodingKeys.self)
        try output.encode(id.uuidString.lowercased(), forKey: .id)
        try output.encode(app.id, forKey: .appID)
        try output.encode(app.name, forKey: .appName)
        try output.encode(Int64(start.timeIntervalSince1970 * 1000), forKey: .start)
        try output.encode(Int64(end.timeIntervalSince1970 * 1000), forKey: .end)
        try output.encode(closed, forKey: .closed)
        if match?.isIgnored == true {
            try output.encode(true, forKey: .ignored)
        } else {
            try output.encodeIfPresent(match, forKey: .match)
            try output.encodeIfPresent(github, forKey: .github)
            try output.encodeIfPresent(client, forKey: .client)
            try output.encodeIfPresent(slack?.id, forKey: .slackWorkspaceID)
            try output.encodeIfPresent(slack?.name, forKey: .slackWorkspace)
            try output.encodeIfPresent(chromeProfileID, forKey: .chromeProfileID)
            if !details.isEmpty {
                let top = details.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.title < $1.key.title }.prefix(20)
                try output.encode(top.map { DetailTime(title: $0.key.title, address: $0.key.address,
                                                       millis: Int64(($0.value * 1000).rounded())) }, forKey: .details)
            }
        }
    }
}

struct FocusSession {
    static let idleLimit: TimeInterval = 120
    private let maxSampleGap: TimeInterval = 6
    private var previous: FocusObservation?
    private(set) var activeBlock: FocusBlock?

    mutating func observe(_ next: FocusObservation) -> [FocusBlock] {
        defer { previous = next }
        guard let last = previous else { return [] }
        let elapsed = next.uptime - last.uptime
        let wallElapsed = next.at.timeIntervalSince(last.at)
        guard elapsed >= 0, elapsed <= maxSampleGap, wallElapsed >= 0,
              abs(elapsed - wallElapsed) < 2 else {
            return finish()
        }

        var completed: [FocusBlock] = []
        let idleAt = last.at.addingTimeInterval(Self.idleLimit - last.idle)
        let latestInput = next.at.addingTimeInterval(-next.idle)
        let inputContinued = next.idle < Self.idleLimit && latestInput > last.at && latestInput <= idleAt
        if let app = last.app, last.idle < Self.idleLimit {
            accrue(app: app, observation: last, from: last.at, to: inputContinued ? next.at : min(next.at, idleAt))
        }

        // With titles kept, a new window title or page starts a new block, so each part can go to its own project.
        let movedOn = next.detail != nil && last.detail != nil && next.detail?.place != last.detail?.place
        if next.app != last.app || next.match != last.match || next.github != last.github || next.client != last.client
            || next.slack != last.slack || next.chromeProfileID != last.chromeProfileID
            || movedOn || next.at >= idleAt && !inputContinued {
            completed += finish()
        }
        if let app = next.app, next.app == last.app, next.idle < Self.idleLimit,
           latestInput > max(last.at, idleAt), latestInput < next.at {
            // Input after an idle gap begins a new interval. The gap stays uncovered.
            accrue(app: app, observation: next, from: latestInput, to: next.at)
        }
        return completed
    }

    mutating func stop() -> [FocusBlock] {
        previous = nil
        return finish()
    }

    private mutating func accrue(app: ForegroundApp, observation: FocusObservation, from start: Date, to end: Date) {
        guard end.timeIntervalSince(start) >= 0.001 else { return }
        if activeBlock == nil {
            activeBlock = FocusBlock(app: app, start: start, match: observation.match, github: observation.github,
                                     client: observation.client, slack: observation.slack,
                                     chromeProfileID: observation.chromeProfileID, end: end)
        } else {
            activeBlock?.end = end
        }
        if let detail = observation.detail {
            activeBlock?.details[detail, default: 0] += end.timeIntervalSince(start)
        }
    }

    private mutating func finish() -> [FocusBlock] {
        guard var block = activeBlock else { return [] }
        activeBlock = nil
        block.closed = true
        return [block]
    }
}
