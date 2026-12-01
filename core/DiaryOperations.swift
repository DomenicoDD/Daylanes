import Foundation

enum DiaryOperations {
    static let all = [
        EngineOperation(name: "get_diary_work", summary: "Get the diary brief and workday window.", effect: .read) { json, db, _ in
            let params = Params(json)
            let project = try project(db, params)
            guard let routine = try DiaryStore.routine(db, project: project) else {
                throw EngineError.notFound("Save a project routine in Daylanes first.")
            }
            let day = try params.string("work_date").map(Day.parse)
            let work = try DiaryStore.work(db, project: project, routine: routine, day: day)
            let record = try Store.project(db, project)
            let projectInfo = JSON.object([
                ("name", .string(project)), ("client", record["client"].json), ("kind", record["kind"].json),
                ("folders", .array(try db.query("SELECT path FROM folders WHERE project = ? ORDER BY path", [project]).map { $0[0].json })),
                ("github_repository", try db.first("SELECT repo FROM github_projects WHERE project = ?", [project])?[0].json ?? .null),
            ])
            var draft: JSON = .null
            if let entry = work?.draft {
                draft = .object([
                    ("entry", try jsonValue(entry.content)), ("user_edits", try jsonValue(entry.edits)),
                    ("through", .int(Int64(entry.through))), ("early", .bool(entry.early)),
                ])
            }
            let details: JSON
            if let work {
                let formatter = ISO8601DateFormatter()
                formatter.timeZone = TimeZone(identifier: work.window.timezone)
                details = .object([
                    ("work_date", .string(work.day.iso)), ("window", try jsonValue(work.window)),
                    ("start_inclusive", .string(formatter.string(from: DiaryClock.date(work.window.start)))),
                    ("end_exclusive", .string(formatter.string(from: DiaryClock.date(work.window.end)))),
                    ("evidence_before", .string(ISO8601DateFormatter.string(from: DiaryClock.date(work.through),
                        timeZone: formatter.timeZone, formatOptions: [.withInternetDateTime, .withFractionalSeconds]))),
                    ("through", .int(Int64(work.through))), ("revision", .int(Int64(work.draft?.revision ?? 0))),
                    ("early", .bool(work.through < work.window.end)), ("draft", draft),
                ])
            } else {
                details = .null
            }
            // Nothing due on the schedule: name the workday to write if the person asked for an entry now.
            let latest: JSON = work == nil && day == nil ? .string(try DiaryStore.latestDay(db).iso) : .null
            return .object([("project", projectInfo), ("brief", .string(routine.brief)), ("work", details),
                            ("latest_work_date", latest)])
        },
        EngineOperation(name: "submit_diary_entry", summary: "Save a draft for this diary project and date.", effect: .reversible) { json, db, _ in
            let params = Params(json)
            let project = try project(db, params)
            guard let routine = try DiaryStore.routine(db, project: project) else {
                throw EngineError.notFound("Save a project routine in Daylanes first.")
            }
            let day = try Day.parse(params.required("work_date"))
            guard let work = try DiaryStore.work(db, project: project, routine: routine, day: day),
                  let through = try params.int("through"), let revision = try params.int("revision") else {
                throw EngineError.invalid("Fetch the work date and copy the returned through and revision.")
            }
            let window: DiaryWindow = try payload(json["window"], name: "window")
            guard window == work.window else {
                throw EngineError.conflict("The workday window changed. Fetch the work date again.")
            }
            let content: DiaryContent = try payload(json["entry"], name: "entry")
            let changed = try DiaryStore.submit(db, project: project, work: work, through: through,
                                                revision: revision, content: content)
            let saved = try DiaryStore.entry(db, project: project, day: day.iso)
            return .object([
                ("project", .string(project)), ("work_date", .string(day.iso)), ("changed", .bool(changed)),
                ("early", .bool(saved?.early ?? true)), ("revision", .int(Int64(saved?.revision ?? 0))),
            ])
        },
        EngineOperation(name: "get_diary_retro_work", summary: "Get the next Diary retrospective to write.", effect: .read) { json, db, _ in
            let params = Params(json)
            let scope = try retroScope(db, params)
            let clock = try DiaryStore.clock(db)
            let today = clock.workday(.now)
            let period = try params.string("period").map(DiaryPeriod.parse) ?? DiaryRetroStore.nextWork(db, project: scope)
            var work: JSON = .null
            if let period {
                guard period.first <= today else { throw EngineError.invalid("This period has not started yet.") }
                let draft = try DiaryRetroStore.retro(db, project: scope, period: period)
                work = .object([
                    ("period", .string(period.key)), ("kind", .string(period.kind.rawValue)), ("label", .string(period.label)),
                    ("from", .string(period.first.iso)), ("to_exclusive", .string(period.end.iso)),
                    ("in_progress", .bool(!DiaryRetroStore.ended(period, clock: clock, now: .now))),
                    ("revision", .int(Int64(draft?.revision ?? 0))),
                    ("draft", try draft.map { saved -> JSON in
                        .object([("entry", try jsonValue(saved.content)), ("user_edits", try jsonValue(saved.edits))])
                    } ?? .null),
                    ("stats", try DiaryRetroStore.stats(db, project: scope, period: period)),
                    ("inputs", try DiaryRetroStore.inputs(db, project: scope, period: period)),
                ])
            }
            let current = DiaryPeriod.Kind.allCases.map { JSON.string(DiaryPeriod($0, containing: today).key) }
            return .object([("scope", try scopeJSON(db, scope)), ("brief", .string(try DiaryRetroStore.brief(db, project: scope))),
                            ("work", work), ("current_periods", period == nil ? .array(current) : .null)])
        },
        EngineOperation(name: "submit_diary_retro", summary: "Save a Diary retrospective.", effect: .reversible) { json, db, _ in
            let params = Params(json)
            let scope = try retroScope(db, params)
            let period = try DiaryPeriod.parse(params.required("period"))
            guard let revision = try params.int("revision") else {
                throw EngineError.invalid("Copy the revision returned by get_diary_retro_work.")
            }
            let content: DiaryRetroContent = try payload(json["entry"], name: "entry")
            let changed = try DiaryRetroStore.submit(db, project: scope, period: period, revision: revision, content: content)
            let saved = try DiaryRetroStore.retro(db, project: scope, period: period)
            return .object([("scope", try scopeJSON(db, scope)), ("period", .string(period.key)), ("changed", .bool(changed)),
                            ("in_progress", .bool(!(saved?.complete ?? false))), ("revision", .int(Int64(saved?.revision ?? 0)))])
        },
        EngineOperation(name: "get_diary_tasks", summary: "List the Diary work that is due for every project.", effect: .read) { _, db, _ in
            var tasks: [JSON] = []
            let routines = try db.query("SELECT project, id FROM diary_routines ORDER BY project COLLATE NOCASE, project")
            for row in routines {
                guard let project = row["project"].string, let id = row["id"].string,
                      let routine = try DiaryStore.routine(db, project: project),
                      let work = try DiaryStore.work(db, project: project, routine: routine) else { continue }
                tasks.append(.object([("type", .string("daily")), ("routine_id", .string(id.lowercased())),
                                      ("project", .string(project)), ("work_date", .string(work.day.iso))]))
            }
            // Projects' retrospectives first, so the one for all projects can build on them.
            let scopes: [String?] = routines.map { row -> String? in row["project"].string } + [nil]
            for scope in scopes {
                let requested = try DiaryRetroStore.requests(db, project: scope)
                let due = try DiaryRetroStore.due(db, project: scope).filter { !requested.contains($0) }
                for period in requested + due {
                    tasks.append(.object([("type", .string("retro")), ("project", .optional(scope)),
                                          ("period", .string(period.key)), ("requested", .bool(requested.contains(period)))]))
                }
            }
            return .object([("tasks", .array(tasks)), ("diaries", try DiaryCLI.list(db))])
        },
    ]

    /// The retrospective's project: the connection's own, the one asked for, or nil for all projects.
    private static func retroScope(_ db: Database, _ params: Params) throws -> String? {
        if params.has("routine_id") { return try project(db, params) }
        guard let name = try params.string("project") else { return nil }
        guard try db.first("SELECT 1 FROM projects WHERE name = ?", [name]) != nil else {
            throw EngineError.notFound("No project named \(name).")
        }
        return name
    }

    private static func scopeJSON(_ db: Database, _ project: String?) throws -> JSON {
        guard let project else { return .object([("project", .null), ("name", .string("All projects"))]) }
        return .object([("project", .string(project)), ("name", .string(project)),
                        ("client", try Store.project(db, project)["client"].json)])
    }

    private static func project(_ db: Database, _ params: Params) throws -> String {
        guard let id = UUID(uuidString: try params.required("routine_id")) else {
            throw EngineError.invalid("A valid Diary routine ID is required.")
        }
        return try DiaryStore.project(db, routine: id)
    }

    private static func jsonValue<T: Encodable>(_ value: T) throws -> JSON {
        try JSON.parse(DiaryStore.encode(value))
    }

    private static func payload<T: Decodable>(_ json: JSON, name: String) throws -> T {
        do {
            return try DiaryStore.decode(T.self, json.pythonText(indent: nil))
        } catch {
            throw EngineError.invalid("Invalid \(name): \(error.localizedDescription)")
        }
    }

    private static func object(_ properties: [(String, JSON)], required: [String]) -> JSON {
        .object([("type", .string("object")), ("properties", .object(properties)),
                 ("required", JSON.strings(required)), ("additionalProperties", .bool(false))])
    }

    private static func array(_ items: JSON) -> JSON {
        .object([("type", .string("array")), ("items", items)])
    }

    private static let sources = array(object([
        ("title", MCPTools.string("A short source label.")),
        ("url", MCPTools.string("A direct HTTP or HTTPS source link.", format: "uri")),
    ], required: ["title", "url"]))

    static let tools = [
        MCPTool(name: "get_diary_work", title: "Get the current Diary brief",
                description: "Read this connection’s project, current brief and oldest due weekday (missed weekdays included), including any saved draft. Omit work_date for scheduled runs. If work is null, nothing is due on the schedule; when the person asked for an entry now, call again with work_date set to the returned latest_work_date.",
                properties: [("work_date", MCPTools.string("Supply a specific date only for a requested backfill or refresh.", format: "date"))],
                operation: "get_diary_work", toolset: "diary"),
        MCPTool(name: "submit_diary_entry", title: "Save a Diary draft",
                description: "Update the same project and work date. Copy the work date, window, through and revision exactly from get_diary_work. User edits are retained.",
                properties: [
                    ("work_date", MCPTools.string("The returned work date.", format: "date")),
                    ("window", object([
                        ("start", MCPTools.integer("Inclusive start in Unix milliseconds.")),
                        ("end", MCPTools.integer("Exclusive end in Unix milliseconds.")),
                        ("timezone", MCPTools.string("The workday timezone.")),
                    ], required: ["start", "end", "timezone"])),
                    ("through", MCPTools.integer("The returned exclusive evidence cutoff in Unix milliseconds.")),
                    ("revision", MCPTools.integer("The returned writer revision, or zero for a new draft.")),
                    ("entry", object([
                        ("headline", MCPTools.string("One short headline, plain text.")),
                        ("summary", MCPTools.string("A readable account of the workday, in one or two sentences of light Markdown (bold, code, links).")),
                        ("standup", MCPTools.string("A short spoken update in plain text, no Markdown. Omit when the brief does not request one.")),
                        ("outcomes", MCPTools.string("Outcomes, in Markdown: one `- ` bullet per item, **bold** for the key outcome.")),
                        ("decisions", MCPTools.string("Decisions that were made, as Markdown bullets.")),
                        ("blockers", MCPTools.string("What is currently blocked or waiting, as Markdown bullets.")),
                        ("next_steps", MCPTools.string("Suggested next steps, as Markdown bullets.")),
                        ("sections", array(object([
                            ("title", MCPTools.string("A section title requested in the brief. Reuse the same title on refresh.")),
                            ("text", MCPTools.string("The section’s text in light Markdown: short paragraphs or `- ` bullets, bold, code and links; no headings or tables.")),
                            ("sources", sources),
                        ], required: ["title", "text"]))),
                        ("sources", sources),
                    ], required: ["headline", "summary"])),
                ], required: ["work_date", "window", "through", "revision", "entry"],
                operation: "submit_diary_entry", toolset: "diary"),
    ]

    private static let periodArgument = MCPTools.string("A period such as 2026-11, 2026-Q4 or 2026. Omit it to get the oldest one due.")

    static let retroTools = [
        MCPTool(name: "get_diary_retro_work", title: "Get the next Diary retrospective",
                description: "Read the oldest monthly, quarterly or yearly retrospective that is due (or one the person asked for), with the period's diary entries or shorter retrospectives, stats Daylanes computed, the brief and any saved draft. If work is null, none is due.",
                properties: [("period", periodArgument)],
                operation: "get_diary_retro_work", toolset: "diary"),
        MCPTool(name: "submit_diary_retro", title: "Save a Diary retrospective",
                description: "Save the retrospective for the period. Copy period and revision from get_diary_retro_work. User edits are retained.",
                properties: [
                    ("period", MCPTools.string("The returned period.")),
                    ("revision", MCPTools.integer("The returned revision, or zero for a new retrospective.")),
                    ("entry", object([
                        ("headline", MCPTools.string("The one or two outcomes that defined the period, plain text.")),
                        ("summary", MCPTools.string("How the period unfolded, in three to five sentences of light Markdown.")),
                        ("highlights", MCPTools.string("Key outcomes and why they mattered, as Markdown bullets.")),
                        ("shipped", MCPTools.string("What was released or merged, as Markdown bullets with links.")),
                        ("still_open", MCPTools.string("Work that carried over and what it waits on, as Markdown bullets.")),
                        ("looking_ahead", MCPTools.string("Up to three priorities for the next period, as Markdown bullets.")),
                        ("sections", array(object([
                            ("title", MCPTools.string("A section title the brief asks for.")),
                            ("text", MCPTools.string("The section's text in light Markdown.")),
                            ("sources", sources),
                        ], required: ["title", "text"]))),
                        ("sources", sources),
                    ], required: ["headline", "summary"])),
                ], required: ["period", "revision", "entry"],
                operation: "submit_diary_retro", toolset: "diary"),
    ]

    /// The tools of the Diary connection for every project: a task list, then the daily and retrospective
    /// tools with the project named on each call.
    static var workspaceTools: [MCPTool] {
        let routine = ("routine_id", MCPTools.string("The diary's routine_id from get_diary_tasks."))
        let project = ("project", MCPTools.string("The project's name from get_diary_tasks. Omit it for all projects combined."))
        let tasks = MCPTool(name: "get_diary_tasks", title: "List the Diary work due",
                            description: "List what is due for every project: daily entries (each with its routine_id) and retrospectives (per project, then all projects combined, with project null), plus every diary with its folders. Work through them in order.",
                            operation: "get_diary_tasks", toolset: "diary")
        let daily = tools.map { tool -> MCPTool in
            var tool = tool
            tool.properties.insert(routine, at: 0)
            tool.required.insert("routine_id", at: 0)
            return tool
        }
        let retros = retroTools.map { tool -> MCPTool in
            var tool = tool
            tool.properties.insert(project, at: 0)
            return tool
        }
        return [tasks] + daily + retros
    }
}
