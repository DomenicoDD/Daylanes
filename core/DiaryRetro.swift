import Foundation

/// A month, quarter or year of the Diary, keyed like "2026-11", "2026-Q4" or "2026".
struct DiaryPeriod: Hashable, Comparable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case month, quarter, year

        var order: Int { self == .month ? 0 : self == .quarter ? 1 : 2 }
    }

    let kind: Kind
    let year: Int
    /// The month (1–12) or quarter (1–4); 0 for a year.
    let index: Int

    init(kind: Kind, year: Int, index: Int) {
        self.kind = kind
        self.year = year
        self.index = kind == .year ? 0 : index
    }

    /// The period of this kind that contains `day`.
    init(_ kind: Kind, containing day: Day) {
        switch kind {
        case .month: self.init(kind: .month, year: day.year, index: day.month)
        case .quarter: self.init(kind: .quarter, year: day.year, index: (day.month - 1) / 3 + 1)
        case .year: self.init(kind: .year, year: day.year, index: 0)
        }
    }

    static func parse(_ text: String) throws -> DiaryPeriod {
        let failure = EngineError.invalid("Use a period such as 2026-11, 2026-Q4 or 2026.")
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let first = parts.first, first.count == 4, let year = Int(first), year >= 1 else { throw failure }
        if parts.count == 1 { return DiaryPeriod(kind: .year, year: year, index: 0) }
        guard parts.count == 2 else { throw failure }
        let rest = parts[1]
        if rest.hasPrefix("Q"), rest.count == 2, let quarter = Int(rest.dropFirst()), (1...4).contains(quarter) {
            return DiaryPeriod(kind: .quarter, year: year, index: quarter)
        }
        guard rest.count == 2, let month = Int(rest), (1...12).contains(month) else { throw failure }
        return DiaryPeriod(kind: .month, year: year, index: month)
    }

    var key: String {
        switch kind {
        case .month: String(format: "%04d-%02d", year, index)
        case .quarter: String(format: "%04d-Q%d", year, index)
        case .year: String(format: "%04d", year)
        }
    }

    var label: String {
        switch kind {
        case .month: "\(Self.monthNames[index - 1]) \(year)"
        case .quarter: "Q\(index) \(year)"
        case .year: String(year)
        }
    }

    private static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// The first day of the period.
    var first: Day {
        switch kind {
        case .month: Day(year: year, month: index, day: 1)
        case .quarter: Day(year: year, month: (index - 1) * 3 + 1, day: 1)
        case .year: Day(year: year, month: 1, day: 1)
        }
    }

    /// The day after the period (exclusive end).
    var end: Day { next.first }

    var next: DiaryPeriod {
        switch kind {
        case .month: index == 12 ? DiaryPeriod(kind: .month, year: year + 1, index: 1) : DiaryPeriod(kind: .month, year: year, index: index + 1)
        case .quarter: index == 4 ? DiaryPeriod(kind: .quarter, year: year + 1, index: 1) : DiaryPeriod(kind: .quarter, year: year, index: index + 1)
        case .year: DiaryPeriod(kind: .year, year: year + 1, index: 0)
        }
    }

    /// The months of a quarter or the quarters of a year; a month has none.
    var parts: [DiaryPeriod] {
        switch kind {
        case .month: []
        case .quarter: (0..<3).map { DiaryPeriod(kind: .month, year: year, index: (index - 1) * 3 + 1 + $0) }
        case .year: (1...4).map { DiaryPeriod(kind: .quarter, year: year, index: $0) }
        }
    }

    func contains(_ day: Day) -> Bool { first <= day && day < end }

    /// Earlier periods end first; a month comes before the quarter and year that end with it.
    static func < (lhs: DiaryPeriod, rhs: DiaryPeriod) -> Bool {
        lhs.end == rhs.end ? lhs.kind.order < rhs.kind.order : lhs.end < rhs.end
    }
}

struct DiaryRetroContent: Codable, Equatable, Sendable {
    var headline: String
    var summary: String
    var highlights: String?
    var shipped: String?
    var stillOpen: String?
    var lookingAhead: String?
    var sections: [DiarySection]?
    var sources: [DiarySource]?

    enum CodingKeys: String, CodingKey {
        case headline, summary, highlights, shipped, sections, sources
        case stillOpen = "still_open"
        case lookingAhead = "looking_ahead"
    }

    static let fields: [(key: String, title: String, value: KeyPath<Self, String?>)] = [
        ("highlights", "Highlights", \.highlights), ("shipped", "Shipped", \.shipped),
        ("still_open", "Still open", \.stillOpen), ("looking_ahead", "Looking ahead", \.lookingAhead),
    ]

    var allSources: [DiarySource] {
        var seen = Set<DiarySource>()
        return ((sources ?? []) + (sections ?? []).flatMap { $0.sources ?? [] }).filter { seen.insert($0).inserted }
    }

    func validate() throws {
        let sections = sections ?? []
        guard !headline.pythonStripped.isEmpty, headline.count <= 250, !summary.pythonStripped.isEmpty,
              ([summary] + Self.fields.map { self[keyPath: $0.value] }).compactMap({ $0 }).allSatisfy({ $0.count <= 20_000 }),
              sections.count <= 20, Set(sections.map(\.title)).count == sections.count,
              sections.allSatisfy({ !$0.title.pythonStripped.isEmpty && $0.title.count <= 100 && $0.text.count <= 20_000 }),
              (sources ?? []).count + sections.reduce(0, { $0 + ($1.sources ?? []).count }) <= 200,
              allSources.allSatisfy(\.isValid) else {
            throw EngineError.invalid("Provide a headline, a summary, distinct section titles, and valid HTTP or HTTPS source links.")
        }
    }
}

struct DiaryRetro: Identifiable, Sendable {
    /// The project, or nil for all projects combined.
    let project: String?
    let period: DiaryPeriod
    let revision: Int
    let content: DiaryRetroContent
    let edits: [String: String]
    let writtenAt: Int
    /// Written after the period ended. A retro written during its period is in progress and comes due again.
    let complete: Bool

    var id: String { (project ?? "") + "/" + period.key }
    var headline: String { edits["headline"] ?? content.headline }
    var summary: String { edits["summary"] ?? content.summary }

    var details: [DiarySection] {
        let standard = DiaryRetroContent.fields.compactMap { field -> DiarySection? in
            guard let text = edits[field.key] ?? content[keyPath: field.value], !text.isEmpty else { return nil }
            return DiarySection(title: field.title, text: text)
        }
        let custom = (content.sections ?? []).map {
            DiarySection(title: $0.title, text: edits["section/" + $0.title] ?? $0.text, sources: $0.sources)
        }
        return standard + custom.filter { !$0.text.isEmpty || !($0.sources ?? []).isEmpty }
    }
}

/// Monthly, quarterly and yearly retrospectives, per project and for all projects combined. An agent writes
/// them from the daily entries (and shorter retrospectives) already in the Diary, with stats Daylanes adds.
enum DiaryRetroStore {
    static let briefTemplate = """
    Retrospective. Look back over this period using the diary entries, the shorter retrospectives and the \
    stats provided. Lead the headline with the one or two outcomes that defined the period. In the summary, \
    tell how the period unfolded in three to five sentences: where it started, what changed, and where it ended.

    Highlights: up to six outcomes, each with why it mattered. Shipped: what was released or merged, linked to \
    the sources the entries cite. Still open: work that carried over, and what or whom it waits on. Looking \
    ahead: up to three priorities for the next period, each grounded in the evidence.

    Use only the material provided and the sources it cites. When a stretch has no entries, say so rather than \
    guessing. For all projects combined, group the story by project or client where that helps, and keep \
    each project short.
    """

    /// The brief for a scope: the project's own retrospective brief, or the one for all projects.
    static func brief(_ db: Database, project: String?) throws -> String {
        if let project, let custom = try DiaryStore.routine(db, project: project)?.retroBrief,
           !custom.pythonStripped.isEmpty { return custom }
        if project == nil, let custom = try Store.setting(db, "diary_retro_brief"), !custom.pythonStripped.isEmpty { return custom }
        return briefTemplate
    }

    static func retro(_ db: Database, project: String?, period: DiaryPeriod) throws -> DiaryRetro? {
        try db.first("SELECT * FROM diary_retros WHERE project IS ? AND period = ?", [project, period.key]).map(decodeRetro)
    }

    /// Saved retrospectives of a kind, newest first. `project` nil with `combined` false lists every project's.
    static func retros(_ db: Database, kind: DiaryPeriod.Kind, project: String?, combined: Bool = true) throws -> [DiaryRetro] {
        let rows: [Row]
        if let project {
            rows = try db.query("SELECT * FROM diary_retros WHERE project = ?", [project])
        } else if combined {
            rows = try db.query("SELECT * FROM diary_retros WHERE project IS NULL")
        } else {
            rows = try db.query("SELECT * FROM diary_retros WHERE project IS NOT NULL")
        }
        return try rows.map(decodeRetro).filter { $0.period.kind == kind }.sorted { $0.period > $1.period }
    }

    private static func decodeRetro(_ row: Row) throws -> DiaryRetro {
        DiaryRetro(project: row["project"].string, period: try DiaryPeriod.parse(row["period"].string ?? ""),
                   revision: row["revision"].int ?? 0,
                   content: try DiaryStore.decode(DiaryRetroContent.self, row["content"].string),
                   edits: try DiaryStore.decode([String: String].self, row["edits"].string),
                   writtenAt: row["written_at"].int ?? 0, complete: row["complete"].int == 1)
    }

    static func saveEdits(_ db: Database, retro: DiaryRetro, edits: [String: String]) throws {
        try db.execute("UPDATE diary_retros SET edits = ? WHERE project IS ? AND period = ?",
                       [try DiaryStore.encode(edits), retro.project, retro.period.key])
    }

    /// Whether the period has ended for the Diary: the workday after it has begun.
    static func ended(_ period: DiaryPeriod, clock: DiaryClock, now: Date) -> Bool {
        clock.workday(now) > period.end
    }

    /// Diary entries for the scope within a period, oldest first.
    static func entries(_ db: Database, project: String?, period: DiaryPeriod) throws -> [DiaryEntry] {
        let last = period.end.adding(days: -1).iso
        return try DiaryStore.entries(db, from: period.first.iso, through: last)
            .filter { project == nil || $0.project == project }.reversed().map { $0 }
    }

    /// Asks for a retrospective; a connected agent picks it up the next time it checks for work.
    static func request(_ db: Database, project: String?, period: DiaryPeriod, now: Date = .now) throws {
        try db.execute("DELETE FROM diary_requests WHERE project IS ? AND target = ?", [project, period.key])
        try db.execute("INSERT INTO diary_requests (project, target, requested_at) VALUES (?, ?, ?)",
                       [project, period.key, DiaryClock.millis(now)])
    }

    static func requests(_ db: Database, project: String?) throws -> [DiaryPeriod] {
        let rows = try db.query("SELECT target FROM diary_requests WHERE project IS ? ORDER BY requested_at, target", [project])
        return rows.compactMap { row -> DiaryPeriod? in row[0].string.flatMap { text in try? DiaryPeriod.parse(text) } }
    }

    /// Ended periods with entries and no finished retrospective, oldest first (months before the quarter and
    /// year they close). Looks back at most three years.
    static func due(_ db: Database, project: String?, now: Date = .now) throws -> [DiaryPeriod] {
        let clock = try DiaryStore.clock(db)
        let today = clock.workday(now)
        let sql = project == nil
            ? "SELECT MIN(work_date) FROM diary_entries"
            : "SELECT MIN(work_date) FROM diary_entries WHERE project = ?"
        let scope: [SQLBindable] = project.map { [$0] } ?? []
        guard let oldestText = try db.first(sql, scope)?[0].string,
              let oldest = try? Day.parse(oldestText) else { return [] }
        let start = max(oldest, Day(year: today.year - 3, month: 1, day: 1))
        let dayRows = try db.query(project == nil
            ? "SELECT DISTINCT work_date FROM diary_entries WHERE work_date >= ?"
            : "SELECT DISTINCT work_date FROM diary_entries WHERE work_date >= ? AND project = ?",
            [start.iso] + scope)
        let days = Set(dayRows.compactMap { row -> Day? in row[0].string.flatMap { text in try? Day.parse(text) } })
        // A finished retrospective comes due again when what it was written from changed: a late daily entry,
        // a refreshed one, or a shorter retrospective written after it.
        var finished: [String: String] = [:]
        for row in try db.query("SELECT period, inputs FROM diary_retros WHERE project IS ? AND complete = 1", [project]) {
            if let key = row["period"].string { finished[key] = row["inputs"].string ?? "" }
        }
        var due: [DiaryPeriod] = []
        for kind in DiaryPeriod.Kind.allCases {
            var period = DiaryPeriod(kind, containing: start)
            while ended(period, clock: clock, now: now) {
                if days.contains(where: period.contains),
                   try finished[period.key].map({ $0 != (try fingerprint(db, project: project, period: period)) }) ?? true {
                    due.append(period)
                }
                period = period.next
            }
        }
        return due.sorted()
    }

    /// The period to write next for the scope: a request first, then the oldest due one.
    static func nextWork(_ db: Database, project: String?, now: Date = .now) throws -> DiaryPeriod? {
        try requests(db, project: project).first ?? due(db, project: project, now: now).first
    }

    /// Saves a retrospective (called inside a write transaction). Returns whether anything changed.
    static func submit(_ db: Database, project: String?, period: DiaryPeriod, revision: Int,
                       content: DiaryRetroContent, now: Date = .now) throws -> Bool {
        try content.validate()
        let clock = try DiaryStore.clock(db)
        guard period.first <= clock.workday(now) else {
            throw EngineError.invalid("This period has not started yet.")
        }
        let complete = ended(period, clock: clock, now: now)
        let old = try retro(db, project: project, period: period)
        let inputs = try fingerprint(db, project: project, period: period)
        try db.execute("DELETE FROM diary_requests WHERE project IS ? AND target = ?", [project, period.key])
        let sameInputs = try db.first("SELECT inputs FROM diary_retros WHERE project IS ? AND period = ?",
                                      [project, period.key])?["inputs"].string == inputs
        if let old, old.content == content, old.complete == complete, sameInputs { return false }
        guard revision == (old?.revision ?? 0) else {
            throw EngineError.conflict("The retrospective changed. Fetch it again before submitting.")
        }
        let stamp = DiaryClock.millis(now)
        if old == nil {
            try db.execute("""
                INSERT INTO diary_retros (project, period, revision, content, written_at, complete, inputs)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """, [project, period.key, revision + 1, try DiaryStore.encode(content), stamp, complete, inputs])
        } else {
            try db.execute("""
                UPDATE diary_retros SET revision = ?, content = ?, written_at = ?, complete = ?, inputs = ?
                WHERE project IS ? AND period = ?
                """, [revision + 1, try DiaryStore.encode(content), stamp, complete, inputs, project, period.key])
        }
        return true
    }

    /// What a retrospective is written from, in a form that changes whenever its inputs do: the period's daily
    /// entries and their revisions, its shorter retrospectives, and for all projects each project's own.
    static func fingerprint(_ db: Database, project: String?, period: DiaryPeriod) throws -> String {
        let last = period.end.adding(days: -1).iso
        var range: [SQLBindable] = [period.first.iso, last]
        var sql = "SELECT COUNT(*), COALESCE(SUM(revision), 0) FROM diary_entries WHERE work_date BETWEEN ? AND ?"
        if let project { sql += " AND project = ?"; range.append(project) }
        var parts: [String] = []
        if let row = try db.first(sql, range) { parts.append("\(row[0].int ?? 0)/\(row[1].int ?? 0)") }
        let keys = period.parts.map(\.key)
        if !keys.isEmpty {
            let marks = Array(repeating: "?", count: keys.count).joined(separator: ", ")
            let params: [SQLBindable] = [project] + keys.map { $0 as SQLBindable }
            let row = try db.first("SELECT COUNT(*), COALESCE(SUM(revision), 0) FROM diary_retros WHERE project IS ? AND period IN (\(marks))",
                                   params)
            parts.append("\(row?[0].int ?? 0)/\(row?[1].int ?? 0)")
        }
        if project == nil {
            let row = try db.first("SELECT COUNT(*), COALESCE(SUM(revision), 0) FROM diary_retros WHERE project IS NOT NULL AND period = ?",
                                   [period.key])
            parts.append("\(row?[0].int ?? 0)/\(row?[1].int ?? 0)")
        }
        return parts.joined(separator: " ")
    }

    // MARK: - What the writer reads

    private static func entryJSON(_ entry: DiaryEntry, full: Bool) -> JSON {
        var pairs: [(String, JSON)] = [("work_date", .string(entry.day)), ("project", .string(entry.project)),
                                       ("headline", .string(entry.headline)), ("summary", .string(entry.summary))]
        if full {
            pairs.append(("details", .array(entry.details.map {
                .object([("title", .string($0.title)), ("text", .string($0.text))])
            })))
            pairs.append(("sources", .array(entry.content.allSources.map {
                .object([("title", .string($0.title)), ("url", .string($0.url.absoluteString))])
            })))
        }
        return .object(pairs)
    }

    static func retroJSON(_ retro: DiaryRetro) -> JSON {
        .object([
            ("project", .optional(retro.project)), ("period", .string(retro.period.key)), ("label", .string(retro.period.label)),
            ("in_progress", .bool(!retro.complete)), ("headline", .string(retro.headline)), ("summary", .string(retro.summary)),
            ("details", .array(retro.details.map { .object([("title", .string($0.title)), ("text", .string($0.text))]) })),
            ("sources", .array(retro.content.allSources.map {
                .object([("title", .string($0.title)), ("url", .string($0.url.absoluteString))])
            })),
        ])
    }

    /// The material for a period: its entries (for a month) or its shorter retrospectives, falling back to the
    /// entries' headlines where one is missing. All projects also get each project's retrospective.
    static func inputs(_ db: Database, project: String?, period: DiaryPeriod) throws -> JSON {
        var pairs: [(String, JSON)] = []
        if period.kind == .month {
            // One project's month reads its entries in full; all projects read headlines and summaries.
            pairs.append(("entries", .array(try entries(db, project: project, period: period).map { entryJSON($0, full: project != nil) })))
        } else {
            pairs.append(("parts", .array(try period.parts.map { try partJSON(db, project: project, period: $0) })))
        }
        if project == nil {
            let perProject = try db.query("SELECT * FROM diary_retros WHERE project IS NOT NULL AND period = ? ORDER BY project",
                                          [period.key]).map(decodeRetro)
            pairs.append(("project_retros", .array(perProject.map(retroJSON))))
        }
        return .object(pairs)
    }

    private static func partJSON(_ db: Database, project: String?, period: DiaryPeriod) throws -> JSON {
        if let saved = try retro(db, project: project, period: period) { return retroJSON(saved) }
        var pairs: [(String, JSON)] = [("period", .string(period.key)), ("label", .string(period.label)), ("retro", .null)]
        if period.kind == .month {
            pairs.append(("entries", .array(try entries(db, project: project, period: period).map { entryJSON($0, full: false) })))
        } else {
            pairs.append(("parts", .array(try period.parts.map { try partJSON(db, project: project, period: $0) })))
        }
        return .object(pairs)
    }

    /// Counts Daylanes adds so the writer doesn't have to: active days, entries, your tracked hours and
    /// agent run time, and for all projects the same per project.
    static func stats(_ db: Database, project: String?, period: DiaryPeriod) throws -> JSON {
        let clock = try DiaryStore.clock(db)
        let start = period.first.midnight(clock.zone)
        let end = period.end.midnight(clock.zone)
        let last = period.end.adding(days: -1).iso

        func totals(_ name: String?) throws -> [(String, JSON)] {
            let filter = name == nil ? "" : " AND project = ?"
            let base: [SQLBindable] = name.map { [$0] } ?? []
            let days: [SQLBindable] = [period.first.iso, last]
            let diary = try db.first("SELECT COUNT(DISTINCT work_date), COUNT(*) FROM diary_entries WHERE work_date BETWEEN ? AND ?"
                                     + filter, days + base)
            let bounds: [SQLBindable] = [end, start, end, start]
            let range: [SQLBindable] = [start, end]
            let focus = try db.first("""
                SELECT COALESCE(SUM(MIN(ended_at, ?) - MAX(started_at, ?)), 0) FROM focus_blocks
                WHERE ignored = 0 AND project IS NOT NULL AND started_at < ? AND ended_at > ?
                """ + filter, bounds + base)
            let agents = try db.first("SELECT COALESCE(SUM(millis), 0) FROM entries WHERE kind = 'runtime' AND project IS NOT NULL "
                                      + "AND at >= ? AND at < ?" + filter, range + base)
            func hours(_ millis: Int?) -> JSON { .double(((Double(millis ?? 0) / 3_600_000) * 10).rounded() / 10) }
            return [("active_days", .int(Int64(diary?[0].int ?? 0))), ("entries", .int(Int64(diary?[1].int ?? 0))),
                    ("your_hours", hours(focus?[0].int)), ("agent_hours", hours(agents?[0].int))]
        }

        var pairs: [(String, JSON)] = [("from", .string(period.first.iso)), ("to_exclusive", .string(period.end.iso))]
        pairs += try totals(project)
        if project == nil {
            let names = try db.query("""
                SELECT DISTINCT project FROM diary_entries WHERE work_date BETWEEN ? AND ? ORDER BY project
                """, [period.first.iso, last]).compactMap { $0[0].string }
            pairs.append(("by_project", .array(try names.map { name in
                .object([("project", .string(name)), ("client", .optional(try? Store.project(db, name)["client"].string))]
                        + (try totals(name)))
            })))
        }
        return .object(pairs)
    }
}
