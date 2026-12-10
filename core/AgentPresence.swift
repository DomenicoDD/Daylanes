import Foundation

/// Which agents are connected to Daylanes right now. Each MCP server process (one per agent session) records
/// itself when the agent initializes it, refreshes `seen_at` every 30 seconds while the session is open, and
/// marks itself closed when the agent closes the connection. A process that stops without closing (a crash,
/// a sleeping Mac) goes stale after 90 seconds. `worked_at` is the last time the agent asked for Diary work,
/// which tells a scheduled agent that comes and goes apart from one that never checks in.
enum AgentPresence {
    enum Kind: String, Sendable {
        /// The regular Daylanes connection.
        case general
        /// One project's Diary connection.
        case diary
        /// The Diary connection for every project.
        case workspace
    }

    struct Connection: Equatable, Sendable {
        let id: String
        let kind: Kind
        let project: String?
        let client: String?
        let clientVersion: String?
        let startedAt: Int
        let seenAt: Int
        let workedAt: Int?
        let closedAt: Int?

        func live(at now: Int) -> Bool { closedAt == nil && now - seenAt < AgentPresence.staleAfter }

        /// The agent's name as its client introduced itself, such as "claude-code".
        var clientName: String { client.flatMap { $0.isEmpty ? nil : $0 } ?? "An agent" }
    }

    /// How often a connected server says it is still there.
    static let interval: TimeInterval = 30
    /// A server not seen for this long (milliseconds) is gone.
    static let staleAfter = 90_000

    static func register(_ db: Database, id: String, kind: Kind, project: String?, client: String?,
                         version: String?, now: Date = .now) throws {
        let stamp = DiaryClock.millis(now)
        try db.execute("""
            INSERT INTO agent_connections (id, kind, project, client, client_version, pid, started_at, seen_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET client = excluded.client, client_version = excluded.client_version,
                seen_at = excluded.seen_at, closed_at = NULL
            """, [id, kind.rawValue, project, client, version, Int(ProcessInfo.processInfo.processIdentifier), stamp, stamp])
        // Keep a month of history; close what went stale without saying goodbye.
        try db.execute("DELETE FROM agent_connections WHERE seen_at < ?", [stamp - 30 * 86_400_000])
        try db.execute("UPDATE agent_connections SET closed_at = seen_at WHERE closed_at IS NULL AND seen_at < ?",
                       [stamp - staleAfter])
    }

    /// Marks the connection as still there; `worked` also records that the agent asked for Diary work.
    static func touch(_ db: Database, id: String, worked: Bool = false, now: Date = .now) throws {
        let stamp = DiaryClock.millis(now)
        if worked {
            try db.execute("UPDATE agent_connections SET seen_at = ?, worked_at = ?, closed_at = NULL WHERE id = ?", [stamp, stamp, id])
        } else {
            try db.execute("UPDATE agent_connections SET seen_at = ?, closed_at = NULL WHERE id = ?", [stamp, id])
        }
    }

    static func close(_ db: Database, id: String, now: Date = .now) throws {
        let stamp = DiaryClock.millis(now)
        try db.execute("UPDATE agent_connections SET seen_at = ?, closed_at = ? WHERE id = ?", [stamp, stamp, id])
    }

    /// The connections that can write a view's Diary: for a project, its own Diary connections and the ones for
    /// every project; for all projects, only those. Newest activity first.
    static func connections(_ db: Database, project: String?) throws -> [Connection] {
        let rows = try project == nil
            ? db.query("SELECT * FROM agent_connections WHERE kind = 'workspace' ORDER BY seen_at DESC")
            : db.query("""
                SELECT * FROM agent_connections WHERE kind = 'workspace' OR (kind = 'diary' AND project = ?)
                ORDER BY seen_at DESC
                """, [project])
        return rows.map { row in
            Connection(id: row["id"].string ?? "", kind: Kind(rawValue: row["kind"].string ?? "") ?? .general,
                       project: row["project"].string, client: row["client"].string,
                       clientVersion: row["client_version"].string, startedAt: row["started_at"].int ?? 0,
                       seenAt: row["seen_at"].int ?? 0, workedAt: row["worked_at"].int, closedAt: row["closed_at"].int)
        }
    }

    /// What the Diary shows about its agent.
    enum Status: Equatable, Sendable {
        /// An agent session with the Diary tools is open now.
        case connected(Connection)
        /// No session is open, but an agent checked in for work before (a scheduled run that comes and goes).
        case away(lastWork: Int, Connection)
        /// No agent has ever checked in for this view.
        case never
    }

    static func status(_ db: Database, project: String?, now: Date = .now) throws -> Status {
        let stamp = DiaryClock.millis(now)
        let all = try connections(db, project: project)
        if let live = all.first(where: { $0.live(at: stamp) }) { return .connected(live) }
        if let last = all.filter({ $0.workedAt != nil }).max(by: { ($0.workedAt ?? 0) < ($1.workedAt ?? 0) }),
           let worked = last.workedAt {
            return .away(lastWork: worked, last)
        }
        return .never
    }

    /// What the Diary's agent badge says, from the open connections and a "Daylanes runs it" schedule.
    /// A scheduled run only connects while it writes, so a project with a schedule is never "not connected".
    enum Badge: Equatable, Sendable {
        /// An agent session with the Diary tools is open now.
        case connected(Connection)
        /// Daylanes started the agent and it hasn't finished yet.
        case running(DiaryAgent)
        /// The last scheduled run didn't save the diary.
        case failed(DiaryAgent, message: String)
        /// Daylanes starts the agent on its own; `lastRun` is when it last wrote (milliseconds), if ever.
        case scheduled(DiaryAgent, lastRun: Int?)
        case away(lastWork: Int, Connection)
        case never
    }

    static func badge(_ status: Status, schedule: DiarySchedule.Summary?, now: Date = .now) -> Badge {
        if case let .connected(connection) = status { return .connected(connection) }
        guard let schedule else {
            if case let .away(worked, connection) = status { return .away(lastWork: worked, connection) }
            return .never
        }
        let lastWork: Int? = if case let .away(worked, _) = status { worked } else { nil }
        if let attempt = schedule.attempt {
            // The same hour run() waits before it treats a run as stuck.
            if attempt.running == true, now.timeIntervalSince1970 - attempt.at < 60 * 60 { return .running(schedule.agent) }
            if !attempt.message.isEmpty, attempt.running != true { return .failed(schedule.agent, message: attempt.message) }
            if attempt.running != true {
                let finished = Int(attempt.at * 1000)
                return .scheduled(schedule.agent, lastRun: max(finished, lastWork ?? 0))
            }
        }
        return .scheduled(schedule.agent, lastRun: lastWork)
    }

    /// Keeps one server's connection fresh from a background queue while it serves on the main thread.
    final class Heartbeat {
        private let timer: DispatchSourceTimer
        private let queue = DispatchQueue(label: "com.domenicodidonna.tracker.presence")
        private var db: Database?
        private let path: String
        private let id: String

        init(path: String, id: String, interval: TimeInterval = AgentPresence.interval) {
            self.path = path
            self.id = id
            timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(2))
            timer.setEventHandler { [weak self] in self?.beat() }
            timer.resume()
        }

        private func beat() {
            if db == nil { db = try? Database(path: path, timeout: 2) }
            if let db { try? AgentPresence.touch(db, id: id) }
        }

        /// Stops beating and marks the connection closed.
        func stop() {
            timer.cancel()
            queue.sync {
                if db == nil { db = try? Database(path: path, timeout: 2) }
                if let db { try? AgentPresence.close(db, id: id) }
                db = nil
            }
        }
    }
}
