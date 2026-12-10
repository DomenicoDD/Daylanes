import Foundation

// xcrun swiftc -parse-as-library core/*.swift tests/DiaryChecks.swift -o /tmp/diary-check && /tmp/diary-check
@main
struct DiaryChecks {
    static func check(_ condition: @autoclosure () throws -> Bool, _ message: String, line: Int = #line) throws {
        if try !condition() { throw EngineError.invalid("Line \(line): \(message)") }
    }

    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("diary-checks-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("ledger.sqlite3").path
        let db = try Schema.open(path)
        let rome = TimeZone(identifier: "Europe/Rome")!
        let clock = DiaryClock(zone: rome, cutoff: 300)
        try DiaryStore.saveClock(db, clock)
        let tuesday = try Day.parse("2025-11-25")
        let wednesday = tuesday.adding(days: 1)
        let thursday = tuesday.adding(days: 2)
        let early = clock.instant(wednesday, at: 195)
        let cutoff = clock.instant(wednesday, at: 300)

        try check(clock.workday(early) == tuesday && clock.workday(cutoff) == wednesday, "overnight boundary")
        let spring = clock.window(try Day.parse("2026-03-28"))
        let autumn = clock.window(try Day.parse("2026-10-24"))
        try check(spring.end - spring.start == 23 * 3_600_000 && autumn.end - autumn.start == 25 * 3_600_000,
                  "daylight saving uses wall clock cutoffs")
        let changeover = try Day.parse("2026-10-25")
        let ambiguous = DiaryClock(zone: rome, cutoff: 150).window(changeover)
        let first = try Day.parse("2026-03-29")
        let skipped = DiaryClock(zone: rome, cutoff: 150).window(first)
        try check(ambiguous.start == clock.window(changeover).start - 210 * 60_000
                  && skipped.start == clock.window(first).start - 2 * 3_600_000,
                  "ambiguous cutoff uses its first occurrence and skipped cutoff uses next valid wall time")

        let evening = DiaryClock(zone: rome, cutoff: 23 * 60)
        let lateWindow = evening.window(wednesday)
        try check(evening.namesByEnd && lateWindow.start == DiaryClock.millis(evening.instant(tuesday, at: 1380))
                  && lateWindow.end == DiaryClock.millis(evening.instant(wednesday, at: 1380))
                  && evening.workday(evening.instant(wednesday, at: 600)) == wednesday
                  && evening.workday(evening.instant(wednesday, at: 1380)) == thursday,
                  "a late cutoff names the workday after the day it ends on")
        try check(DiaryGuide.workday(evening).contains("Monday 23:00 to Tuesday 23:00")
                  && DiaryGuide.dailyRun(evening) == "23:05" && DiaryGuide.dailyRun(clock) == "05:05",
                  "the guide explains the naming and suggests a run just after the cutoff")

        let project = "Orchard"
        let peer = "Seedlings"
        let other = "Beacon"
        for (project, client) in [(project, "Example Gardens"), (peer, "Example Gardens"), (other, "Example Studio")] {
            try Store.createProject(db, name: project, client: client, kind: "billable", folder: nil)
        }
        var routine = DiaryRoutine(brief: "Lead with decisions.", runMinute: 180, firstDay: tuesday.iso)
        let peerRoutine = DiaryRoutine(firstDay: tuesday.iso)
        let otherRoutine = DiaryRoutine(brief: "Review the illustrations.", firstDay: tuesday.iso)
        try DiaryStore.saveRoutine(db, project: project, routine)
        try DiaryStore.saveRoutine(db, project: peer, peerRoutine)
        try DiaryStore.saveRoutine(db, project: other, otherRoutine)

        func due(_ time: Date, for profile: DiaryRoutine = routine) throws -> DiaryStore.Work? {
            try DiaryStore.work(db, project: project, routine: profile, now: time)
        }
        try check(try due(clock.instant(wednesday, at: 179)) == nil, "set time has not arrived")
        try check(try due(early)?.day == tuesday && due(early)?.through == DiaryClock.millis(early), "03:00 run has an early window")
        try check(try due(early, for: peerRoutine) == nil && due(cutoff, for: peerRoutine)?.day == tuesday,
                  "morning waits for the cutoff")
        let lateRoutine = DiaryRoutine(brief: "Write at eight.", runMinute: 480, firstDay: tuesday.iso)
        try check(try due(cutoff, for: lateRoutine) == nil && due(clock.instant(wednesday, at: 480), for: lateRoutine)?.day == tuesday,
                  "a run time after cutoff waits for the chosen time")

        let source = DiarySource(title: "Synthetic rehearsal notes", url: URL(string: "https://example.com/orchard/rehearsal")!)
        let initial = DiaryContent(headline: "Rehearsal completed", summary: "Two fixtures were checked.",
                                   standup: "I checked the draft fixtures.", sources: [source])
        guard let earlyWork = try due(early) else { throw EngineError.invalid("Missing early work") }
        _ = try db.transaction {
            try DiaryStore.submit(db, project: project, work: earlyWork, through: earlyWork.through, revision: 0, content: initial)
        }
        try check(try due(early) == nil, "an early draft waits for cutoff")
        guard let wake = try due(clock.instant(thursday, at: 615)), let earlyEntry = wake.draft else {
            throw EngineError.invalid("Missed final draft did not catch up")
        }
        try check(wake.day == tuesday && wake.through == earlyWork.window.end && earlyEntry.early,
                  "wake or sign-in offers the oldest unfinished day as a full refresh")
        try DiaryStore.saveEdits(db, entry: earlyEntry, edits: ["standup": "I rehearsed the fixtures with the team.",
                                                               "section/Discussion": "Ask about the spare fixture."])

        func session(_ profile: DiaryRoutine?, access: MCP.Access = .write) -> MCP.Session {
            var session = MCP.Session(options: .init(databasePath: path, access: access, diaryRoutine: profile?.id, lockReason: { nil }))
            let request = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\"}"
            _ = MCP.answer(request, session: &session)
            return session
        }
        func call(_ name: String, _ arguments: JSON = .object([]), using session: inout MCP.Session) throws -> JSON {
            let request = JSON.object([("jsonrpc", .string("2.0")), ("id", .int(2)), ("method", .string("tools/call")),
                                       ("params", .object([("name", .string(name)), ("arguments", arguments)]))])
            let reply = MCP.answer(request.pythonText(indent: nil), session: &session) ?? "{}"
            return try JSON.parse(reply)
        }

        var writer = session(routine)
        try check(writer.tools.map(\.name) == ["get_diary_work", "submit_diary_entry", "get_diary_retro_work", "submit_diary_retro"],
                  "diary writer exposes the daily and retrospective tools only")
        try check(session(routine, access: .read).tools.map(\.name) == ["get_diary_work", "get_diary_retro_work"], "read-only writer scope")
        try check(!session(nil).tools.contains { $0.toolset == "diary" }, "ordinary setup access cannot read prompts or write drafts")
        try check(try call("set_up_project", using: &writer)["error"]["code"].intValue == -32602, "diary cannot mutate the ledger")
        let requested: JSON = .object([("work_date", .string(tuesday.iso))])
        var defaultWriter = session(peerRoutine)
        let defaultBrief = try call("get_diary_work", requested, using: &defaultWriter)["result"]["structuredContent"]["data"]["brief"].stringValue
        try check(defaultBrief == DiaryRoutine.briefTemplate && defaultBrief?.contains("80–110 words") == true
                  && defaultBrief?.contains("notes, transcripts, or documented follow-ups") == true
                  && defaultBrief?.contains("Check that each blocker is still open") == true,
                  "a newly saved diary guides the writer on evidence, blockers and standup length")
        let instruction = DiarySchedule.instruction()
        try check(instruction.contains(DiarySchedule.server) && instruction.contains("get_diary_work({})")
                  && instruction.contains("submit_diary_entry") && instruction.contains("work_date, window, through and revision")
                  && instruction.contains("data.brief"), "the standing instruction points to the scoped tools and the live brief")
        let badProject: JSON = .object([("project", .string(other))])
        try check(try call("get_diary_work", badProject, using: &writer)["result"]["isError"].boolValue == true,
                  "the writer cannot supply another project")
        routine.brief = "Keep the spoken update to one sentence."
        try DiaryStore.saveRoutine(db, project: project, routine)
        let context = try call("get_diary_work", requested, using: &writer)["result"]["structuredContent"]["data"]
        let work = context["work"]
        try check(context["project"]["name"].stringValue == project && context["brief"].stringValue == routine.brief,
                  "an existing session fetches the updated brief")
        try check(work["start_inclusive"].stringValue == "2025-11-25T05:00:00+01:00"
                  && work["end_exclusive"].stringValue == "2025-11-26T05:00:00+01:00"
                  && work["draft"]["early"].boolValue == true, "MCP returns the exact interval and saved draft")

        let refreshed: JSON = try JSON.parse("""
            {"headline":"Rehearsal signed off","summary":"The workshop approved the test fixtures.",
             "standup":"Agent wording","outcomes":"Fixtures approved.","decisions":"Keep the sample short.",
             "blockers":"Waiting on the spare part.","next_steps":"Rehearse the handoff.",
             "sections":[{"title":"Discussion","text":"Review all fixtures.","sources":[{"title":"Synthetic rehearsal notes",
             "url":"https://example.com/orchard/rehearsal"}]}]}
            """)
        var submitted: JSON = .object([
            ("work_date", work["work_date"]), ("window", work["window"]), ("through", work["through"]),
            ("revision", work["revision"]), ("entry", refreshed),
        ])
        let result = try call("submit_diary_entry", submitted, using: &writer)["result"]["structuredContent"]["data"]
        try check(result["changed"].boolValue == true && result["early"].boolValue == false, "late draft refreshes the existing date")
        let retry = try call("submit_diary_entry", submitted, using: &writer)["result"]["structuredContent"]["data"]
        try check(retry["changed"].boolValue == false && retry["revision"] == result["revision"], "duplicate retry is a no-op")
        var stale = refreshed
        stale.set("summary", .string("An older writer tried to overwrite the final draft."))
        submitted.set("entry", stale)
        try check(try call("submit_diary_entry", submitted, using: &writer)["result"]["isError"].boolValue == true,
                  "concurrent stale writer cannot overwrite a newer draft")
        let next = try due(clock.instant(thursday, at: 615))
        try check(next?.day == wednesday, "catch-up continues to the next missed day")
        guard let final = try DiaryStore.entry(db, project: project, day: tuesday.iso) else {
            throw EngineError.invalid("Missing final diary")
        }
        try check(final.content.summary == "The workshop approved the test fixtures."
                  && final.standup == "I rehearsed the fixtures with the team."
                  && final.customSections.first?.text == "Ask about the spare fixture.", "agent refresh preserves user edits")

        for (profile, text) in [(peerRoutine, "I wrote workshop notes."), (otherRoutine, "I reviewed the cover artwork.")] {
            var writer = session(profile)
            let work = try call("get_diary_work", requested, using: &writer)["result"]["structuredContent"]["data"]["work"]
            let entry = try JSON.parse(DiaryStore.encode(DiaryContent(headline: "Synthetic outcome", summary: text, standup: text,
                sources: [.init(title: "Synthetic reference", url: URL(string: "https://example.com/\(profile.id)")!)])))
            let args = JSON.object([("work_date", work["work_date"]), ("window", work["window"]), ("through", work["through"]),
                                    ("revision", work["revision"]), ("entry", entry)])
            try check(try call("submit_diary_entry", args, using: &writer)["result"]["isError"].boolValue == false, "seed another diary over MCP")
        }
        let entries = try DiaryStore.entries(db, day: tuesday.iso)
        let byClient = DiaryPageData(entries, client: "Example Gardens", project: nil)
        let selected = DiaryPageData(entries, client: "Example Gardens", project: project)
        try check(entries.count == 3 && byClient.entries.count == 2 && !byClient.standup.contains("artwork"), "client scopes all entries")
        try check(selected.standup == final.standup && selected.entries.flatMap { $0.content.allSources } == [source]
                  && selected.entries.flatMap(\.details).map(\.title).contains("Suggested next"), "project scopes copy, details and sources")

        let ranged = try DiaryStore.entries(db, from: tuesday.adding(days: -3).iso, through: thursday.iso)
        let rows = DiaryTimeline.rows(ranged, from: tuesday.adding(days: -3), through: thursday)
        try check(ranged.count == entries.count && rows.map(\.id) == ["quiet/" + thursday.iso, "quiet/" + wednesday.iso,
                  tuesday.iso, "quiet/" + tuesday.adding(days: -3).iso], "timeline keeps today apart and folds quiet days")
        if case let .quiet(from, to) = rows[3] {
            try check(from == tuesday.adding(days: -3).iso && to == tuesday.adding(days: -1).iso, "quiet stretch spans its days")
        }

        let fake = root.appendingPathComponent("fake-agent")
        let marker = root.appendingPathComponent("receipt")
        try "#!/bin/sh\nprintf '%s\\n' \"$@\" > receipt\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        let runner = DiarySchedule.Runner(agent: .codex, executable: fake.path, directory: root.path)
        let cli = "/path/to/TrackerCLI"
        try DiarySchedule.run(database: path, id: routine.id, runner: runner, cli: cli, now: cutoff)
        try check(!FileManager.default.fileExists(atPath: marker.path), "scheduler is idle when nothing is due")
        try DiarySchedule.run(database: path, id: routine.id, runner: runner, cli: cli, now: clock.instant(thursday, at: 615))
        let receipt = try String(contentsOf: marker, encoding: .utf8)
        try check(receipt.hasPrefix("exec\n") && !receipt.contains("resume\n")
                  && receipt.contains("mcp_servers.daylanes_diary.command=\"/path/to/TrackerCLI\"")
                  && receipt.contains("\"--diary-project=\(routine.id.uuidString)\"")
                  && receipt.contains("get_diary_work({})"), "due work starts a fresh run with the Diary server inline")
        try check(try DiarySchedule.status(db, routine: routine.id)?.contains("without saving") == true, "failed handoff remains visible and pending")
        try check(try DiarySchedule.lastAttempt(db, routine: routine.id)?.running != true, "a finished run is no longer marked running")
        try FileManager.default.removeItem(at: marker)
        try DiarySchedule.run(database: path, id: routine.id, runner: runner, cli: cli, now: clock.instant(thursday, at: 616))
        try check(!FileManager.default.fileExists(atPath: marker.path), "a failed run pauses the schedule for 15 minutes")
        try DiarySchedule.run(database: path, id: routine.id, runner: runner, cli: cli, force: true,
                              now: clock.instant(thursday, at: 616))
        try check(FileManager.default.fileExists(atPath: marker.path), "Run now skips the pause")
        try FileManager.default.removeItem(at: marker)
        try DiaryRetroStore.request(db, project: project, period: try DiaryPeriod.parse("2025-11"))
        try DiarySchedule.run(database: path, id: routine.id, runner: runner, cli: cli, force: true, now: cutoff)
        try check(FileManager.default.fileExists(atPath: marker.path)
                  && (try String(contentsOf: marker, encoding: .utf8)).contains("get_diary_retro_work"),
                  "Write now on a retrospective starts a run even when no workday is due")
        try db.execute("DELETE FROM diary_requests")

        let claude = DiarySchedule.Runner(agent: .claude, executable: fake.path, directory: root.path)
            .arguments(cli: cli, database: path, routine: routine.id)
        let mcpConfig = try JSON.parse(claude[2])
        try check(claude.first == "--print" && claude.contains("--allowedTools") && !claude.contains("--resume")
                  && mcpConfig["mcpServers"]["daylanes_diary"]["command"].stringValue == cli,
                  "Claude Code runs get the Diary server through --mcp-config")
        let config = DiarySchedule.configuration(routine.id, database: path, cli: cli, runner: runner)
        try check((config["ProgramArguments"] as? [String])?.count == 7, "the schedule needs no conversation ID")
        try check(claude.contains { $0.contains("Bash(gh pr view:*)") && $0.contains("Bash(git log:*)") }
                  && !claude.contains { $0.contains("Bash(gh api") },
                  "scheduled Claude Code runs may read Git and GitHub, but not write through gh api")
        let prompt = DiaryGuide.prompt(project: project, routine: routine.id, cli: "/Apps/Day lanes/TrackerCLI", database: path)
        try check(prompt.contains("'/Apps/Day lanes/TrackerCLI' --db '\(path)' diary guide \(routine.id.uuidString.lowercased())"),
                  "the copied prompt runs the guide for this ledger and routine")
        let (guideStatus, guide) = DiaryCLI.run(["guide", routine.id.uuidString], database: path, cli: "/bin/TrackerCLI") { Data() }
        try check(guideStatus == 0 && guide.contains(routine.brief) && guide.contains("diary work \(routine.id.uuidString.lowercased())")
                  && guide.contains("diary submit") && guide.contains("evidence_before"),
                  "the guide explains the steps, shows the brief and the commands")
        let (workStatus, workText) = DiaryCLI.run(["work", routine.id.uuidString, "--date", tuesday.iso], database: path,
                                                  cli: "/bin/TrackerCLI") { Data() }
        let cliWork = try JSON.parse(workText)["work"]
        try check(workStatus == 0 && cliWork["work_date"].stringValue == tuesday.iso, "diary work returns the requested workday")
        let cliEntry = try JSON.parse(DiaryStore.encode(DiaryContent(headline: "Fixtures shipped", summary: "Written from a shell.")))
        let cliSubmission = JSON.object([("work_date", cliWork["work_date"]), ("window", cliWork["window"]),
                                         ("through", cliWork["through"]), ("revision", cliWork["revision"]), ("entry", cliEntry)])
        let (submitStatus, submitText) = DiaryCLI.run(["submit", routine.id.uuidString], database: path, cli: "/bin/TrackerCLI") {
            Data(cliSubmission.pythonText(indent: nil).utf8)
        }
        try check(submitStatus == 0 && (try JSON.parse(submitText))["changed"].boolValue == true
                  && (try DiaryStore.entry(db, project: project, day: tuesday.iso))?.content.headline == "Fixtures shipped",
                  "diary submit saves the piped entry")
        try check(DiaryCLI.run(["publish", routine.id.uuidString], database: path, cli: "x") { Data() }.0 == 2, "unknown diary commands show usage")
        let (listStatus, listText) = DiaryCLI.run(["list"], database: path, cli: "/bin/TrackerCLI") { Data() }
        try check(listStatus == 0 && listText.contains("\"routine_id\": \"\(routine.id.uuidString.lowercased())\"")
                  && listText.contains("\"project\": \"\(other)\"") && listText.contains("\"client\": \"Example Gardens\""),
                  "diary list names every saved diary with its routine ID and client")
        var greeted = MCP.Session(options: .init(databasePath: path, access: .write, diaryRoutine: routine.id, lockReason: { nil }))
        let hello = try JSON.parse(MCP.answer("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\"}", session: &greeted) ?? "{}")
        try check(hello["result"]["instructions"].stringValue?.contains(routine.brief) == true
                  && hello["result"]["instructions"].stringValue?.contains("submit_diary_entry") == true,
                  "a Diary MCP connection introduces itself with the guide and brief")
        try check(guide.contains("## Running it every day") && guide.contains("`gh`") && guide.contains("05:05"),
                  "the guide explains scheduling and the access an unattended run needs")

        try check(try DiaryStore.latestDay(db, now: clock.instant(wednesday, at: 360)) == tuesday
                  && DiaryStore.latestDay(db, now: clock.instant(wednesday, at: 900)) == wednesday,
                  "an entry asked for now covers the workday in progress, or the one that just ended")
        try check(DiarySchedule.instruction(server: "x", manual: true).contains("latest_work_date")
                  && !DiarySchedule.instruction().contains("latest_work_date"),
                  "only a manual connection writes the latest workday when nothing is due")

        // Entries saved under a late cutoff before workdays were named by their end move to that day.
        let lateProject = "Lanterns"
        try Store.createProject(db, name: lateProject, client: "Example Studio", kind: "billable", folder: nil)
        for day in [tuesday, wednesday] {
            try db.execute("INSERT INTO diary_entries (project, work_date, window, through, revision, content) VALUES (?, ?, ?, ?, 1, ?)",
                           [lateProject, day.iso, try DiaryStore.encode(DiaryWindow(
                               start: DiaryClock.millis(evening.instant(day, at: 1380)),
                               end: DiaryClock.millis(evening.instant(day.adding(days: 1), at: 1380)), timezone: rome.identifier)),
                            0, try DiaryStore.encode(DiaryContent(headline: day.iso, summary: "Late."))])
        }
        try DiaryStore.renameLateWorkdays(db)
        try DiaryStore.renameLateWorkdays(db)
        try check(try DiaryStore.entry(db, project: lateProject, day: thursday.iso)?.content.headline == wednesday.iso
                  && DiaryStore.entry(db, project: lateProject, day: wednesday.iso)?.content.headline == tuesday.iso
                  && DiaryStore.entry(db, project: lateProject, day: tuesday.iso) == nil
                  && DiaryStore.entry(db, project: project, day: tuesday.iso) != nil,
                  "late-cutoff entries move once to the day they end on, early ones stay")

        try workdayWindows(db, path: path, rome: rome)
        try retrospectives(root: root, rome: rome)
        try presence(root: root)
        print("Diary checks passed")
    }

    static func mcp(_ path: String, routine: UUID? = nil, workspace: Bool = false, access: MCP.Access = .write) -> MCP.Session {
        var options = MCP.Options(databasePath: path, access: access, diaryRoutine: routine, lockReason: { nil })
        options.diaryWorkspace = workspace
        var session = MCP.Session(options: options)
        let hello = """
            {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"claude-code","version":"9.9"}}}
            """
        _ = MCP.answer(hello, session: &session)
        return session
    }

    static func tool(_ name: String, _ arguments: JSON = .object([]), using session: inout MCP.Session) throws -> JSON {
        let request = JSON.object([("jsonrpc", .string("2.0")), ("id", .int(2)), ("method", .string("tools/call")),
                                   ("params", .object([("name", .string(name)), ("arguments", arguments)]))])
        return try JSON.parse(MCP.answer(request.pythonText(indent: nil), session: &session) ?? "{}")["result"]
    }

    /// Monthly, quarterly and yearly retrospectives: periods, what is due, what the writer reads, saving.
    static func retrospectives(root: URL, rome: TimeZone) throws {
        let november = try DiaryPeriod.parse("2025-11")
        let fourth = try DiaryPeriod.parse("2025-Q4")
        let year = try DiaryPeriod.parse("2025")
        try check(november.label == "Nov 2025" && fourth.label == "Q4 2025" && year.key == "2025"
                  && november.end == (try Day.parse("2025-12-01")) && fourth.first == (try Day.parse("2025-10-01"))
                  && year.end == (try Day.parse("2026-01-01")) && fourth.parts.map(\.key) == ["2025-10", "2025-11", "2025-12"]
                  && year.parts.count == 4 && DiaryPeriod(.quarter, containing: try Day.parse("2025-11-30")) == fourth
                  && november < fourth && fourth < year && (try? DiaryPeriod.parse("2025-13")) == nil
                  && (try? DiaryPeriod.parse("2025-Q5")) == nil, "periods parse, label, nest and order")

        let path = root.appendingPathComponent("retros.sqlite3").path
        let db = try Schema.open(path)
        let clock = DiaryClock(zone: rome, cutoff: 0)
        try DiaryStore.saveClock(db, clock)
        let orchard = "Orchard"
        let beacon = "Beacon"
        try Store.createProject(db, name: orchard, client: "Example Gardens", kind: "billable", folder: nil)
        try Store.createProject(db, name: beacon, client: "Example Studio", kind: "billable", folder: nil)
        let routine = DiaryRoutine(firstDay: "2025-10-01")
        try DiaryStore.saveRoutine(db, project: orchard, routine)
        try DiaryStore.saveRoutine(db, project: beacon, DiaryRoutine(firstDay: "2025-10-01"))
        let days = [(orchard, "2025-10-06"), (orchard, "2025-10-07"), (orchard, "2025-11-03"), (beacon, "2025-11-04")]
        for (project, text) in days {
            let day = try Day.parse(text)
            try db.execute("INSERT INTO diary_entries (project, work_date, window, through, revision, content) VALUES (?, ?, ?, ?, 1, ?)",
                           [project, text, try DiaryStore.encode(clock.window(day)), clock.window(day).end,
                            try DiaryStore.encode(DiaryContent(headline: "\(project) on \(text)", summary: "Work."))])
        }
        let october = DiaryClock.millis(clock.instant(try Day.parse("2025-10-06"), at: 600))
        try db.execute("""
            INSERT INTO focus_blocks (id, app_id, app_name, started_at, ended_at, closed, project)
            VALUES ('b1', 'app', 'App', ?, ?, 1, ?)
            """, [october, october + 7_200_000, orchard])
        try db.execute("INSERT INTO entries (id, kind, at, millis, project) VALUES ('r1', 'runtime', ?, ?, ?)",
                       [october, 5_400_000, orchard])

        let december = clock.instant(try Day.parse("2025-12-02"), at: 600)
        try check(try DiaryRetroStore.due(db, project: orchard, now: december).map(\.key) == ["2025-10", "2025-11"]
                  && DiaryRetroStore.due(db, project: beacon, now: december).map(\.key) == ["2025-11"]
                  && DiaryRetroStore.due(db, project: nil, now: december).map(\.key) == ["2025-10", "2025-11"]
                  && DiaryRetroStore.due(db, project: orchard, now: clock.instant(try Day.parse("2025-12-01"), at: 600)).map(\.key) == ["2025-10"],
                  "a month is due once the day after it has passed, only where it has entries")
        try check(try DiaryRetroStore.due(db, project: nil, now: clock.instant(try Day.parse("2026-01-05"), at: 600)).map(\.key)
                  == ["2025-10", "2025-11", "2025-Q4", "2025"], "months come before the quarter and year they close")

        // A retrospective written during its month is in progress and comes due again once the month ends.
        let mid = clock.instant(try Day.parse("2025-11-15"), at: 600)
        let draft = DiaryRetroContent(headline: "Halfway", summary: "Half a month.")
        _ = try db.transaction { try DiaryRetroStore.submit(db, project: orchard, period: november, revision: 0, content: draft, now: mid) }
        try check(try DiaryRetroStore.retro(db, project: orchard, period: november)?.complete == false
                  && DiaryRetroStore.due(db, project: orchard, now: december).map(\.key) == ["2025-10", "2025-11"],
                  "an in-progress retrospective is written again after its period")
        let stats = try DiaryRetroStore.stats(db, project: orchard, period: try DiaryPeriod.parse("2025-10"))
        try check(stats["active_days"].intValue == 2 && stats["your_hours"] == .double(2) && stats["agent_hours"] == .double(1.5),
                  "stats count active days, your hours and agent run time")

        // Over MCP: a project's Diary connection writes that project's retrospectives.
        var writer = mcp(path, routine: routine.id)
        try check(mcp(path, routine: routine.id, access: .read).tools.map(\.name) == ["get_diary_work", "get_diary_retro_work"],
                  "a read-only Diary connection cannot save retrospectives")
        let work = try tool("get_diary_retro_work", using: &writer)["structuredContent"]["data"]
        try check(work["work"]["period"].stringValue == "2025-10" && work["scope"]["project"].stringValue == orchard
                  && work["brief"].stringValue == DiaryRetroStore.briefTemplate
                  && work["work"]["inputs"]["entries"].arrayValue?.count == 2
                  && work["work"]["inputs"]["entries"].arrayValue?.first?["details"].arrayValue != nil
                  && work["work"]["stats"]["entries"].intValue == 2 && work["work"]["in_progress"].boolValue == false,
                  "the writer gets the oldest due month with its entries, stats and brief")
        let entry: JSON = try JSON.parse("""
            {"headline": "Orchard fixtures shipped", "summary": "October closed the fixture work.",
             "highlights": "- **Fixtures** shipped", "sources": [{"title": "PR", "url": "https://example.com/pr/1"}]}
            """)
        let saved = try tool("submit_diary_retro", .object([("period", .string("2025-10")), ("revision", .int(0)), ("entry", entry)]),
                             using: &writer)["structuredContent"]["data"]
        try check(saved["changed"].boolValue == true && saved["in_progress"].boolValue == false && saved["revision"].intValue == 1,
                  "a finished month is saved as complete")
        let stale = try tool("submit_diary_retro", .object([("period", .string("2025-10")), ("revision", .int(0)),
                                                             ("entry", .object([("headline", .string("Other")), ("summary", .string("Other."))]))]),
                             using: &writer)
        try check(stale["isError"].boolValue == true && stale["structuredContent"]["error"]["code"].stringValue == "conflict",
                  "a stale revision is refused")
        try check(try tool("get_diary_retro_work", .object([("project", .string(beacon))]), using: &writer)["isError"].boolValue == true,
                  "a project's connection cannot reach another project")
        try check(try tool("get_diary_retro_work", using: &writer)["structuredContent"]["data"]["work"]["period"].stringValue == "2025-11",
                  "the next due month follows")
        let late = try Day.parse("2025-10-08")
        try db.execute("INSERT INTO diary_entries (project, work_date, window, through, revision, content) VALUES (?, ?, ?, ?, 1, ?)",
                       [orchard, late.iso, try DiaryStore.encode(clock.window(late)), clock.window(late).end,
                        try DiaryStore.encode(DiaryContent(headline: "Late entry", summary: "Backfilled."))])
        try check(try DiaryRetroStore.due(db, project: orchard).first?.key == "2025-10",
                  "a finished retrospective comes due again when a daily entry is added to its period")
        try db.execute("DELETE FROM diary_entries WHERE project = ? AND work_date = ?", [orchard, late.iso])
        try check(try DiaryRetroStore.due(db, project: orchard).first?.key == "2025-11", "and settles once its inputs match again")

        // The connection for every project lists the work, and writes all projects combined.
        var workspace = mcp(path, workspace: true)
        try check(workspace.tools.map(\.name) == ["get_diary_tasks", "get_diary_work", "submit_diary_entry",
                                                   "get_diary_retro_work", "submit_diary_retro"]
                  && mcp(path, workspace: true, access: .read).tools.map(\.name) == ["get_diary_tasks", "get_diary_work", "get_diary_retro_work"],
                  "the all-projects connection offers the task list and both kinds of tools")
        let tasks = try tool("get_diary_tasks", using: &workspace)["structuredContent"]["data"]["tasks"].arrayValue ?? []
        let retros = tasks.filter { $0["type"].stringValue == "retro" }
        try check(retros.contains { $0["project"].isNull && $0["period"].stringValue == "2025-10" }
                  && retros.contains { $0["project"].stringValue == beacon && $0["period"].stringValue == "2025-11" }
                  && !retros.contains { $0["project"].stringValue == orchard && $0["period"].stringValue == "2025-10" }
                  && retros.last?["project"].isNull == true,
                  "tasks list each project's retrospectives, then all projects")
        let combined = try tool("get_diary_retro_work", .object([("period", .string("2025-10"))]), using: &workspace)["structuredContent"]["data"]
        try check(combined["work"]["inputs"]["project_retros"].arrayValue?.first?["sources"].arrayValue?.count == 1,
                  "shorter retrospectives keep their source links")
        try check(combined["scope"]["project"].isNull && combined["work"]["inputs"]["project_retros"].arrayValue?.first?["headline"].stringValue == "Orchard fixtures shipped"
                  && combined["work"]["stats"]["by_project"].arrayValue?.count == 1,
                  "all projects build on each project's retrospective")
        let daily = try tool("get_diary_work", .object([("routine_id", .string(routine.id.uuidString)), ("work_date", .string("2025-10-06"))]),
                             using: &workspace)["structuredContent"]["data"]
        try check(daily["project"]["name"].stringValue == orchard && daily["brief"].stringValue == routine.brief,
                  "the all-projects connection reads each project's daily brief")
        try DiaryRetroStore.request(db, project: nil, period: november)
        try check(try DiaryRetroStore.nextWork(db, project: nil, now: december) == november, "a request goes first")
        _ = try tool("submit_diary_retro", .object([("period", .string("2025-11")), ("revision", .int(0)),
                                                    ("entry", .object([("headline", .string("November")), ("summary", .string("All of it."))]))]),
                     using: &workspace)
        try check(try DiaryRetroStore.requests(db, project: nil).isEmpty
                  && DiaryRetroStore.retro(db, project: nil, period: november)?.headline == "November",
                  "saving answers the request")
        try check(DiaryGuide.workspace(clock).contains("get_diary_tasks") && DiaryGuide.text(project: orchard, client: nil, brief: "B",
                  channel: .mcp).contains("get_diary_retro_work")
                  && DiarySchedule.workspaceInstruction().contains("get_diary_tasks({})"), "the guides explain retrospectives")
    }

    /// Connected, away and gone: what the Diary shows about its agent.
    static func presence(root: URL) throws {
        let path = root.appendingPathComponent("presence.sqlite3").path
        let db = try Schema.open(path)
        try Store.createProject(db, name: "Orchard", client: "Example Gardens", kind: "billable", folder: nil)
        let routine = DiaryRoutine(firstDay: "2025-10-01")
        try DiaryStore.saveRoutine(db, project: "Orchard", routine)
        try check(try AgentPresence.status(db, project: "Orchard") == .never, "nothing has connected yet")

        var session = mcp(path, routine: routine.id)
        let mine = try AgentPresence.connections(db, project: "Orchard")
        try check(mine.count == 1 && mine[0].client == "claude-code" && mine[0].kind == .diary && mine[0].project == "Orchard",
                  "initialize records the agent and its project")
        guard case .connected = try AgentPresence.status(db, project: "Orchard") else {
            throw EngineError.invalid("A fresh connection is connected")
        }
        try check(try AgentPresence.status(db, project: nil) == .never, "a project's connection doesn't count for all projects")
        let later = Date().addingTimeInterval(120)
        try check(try AgentPresence.status(db, project: "Orchard", now: later) == .never, "a silent connection goes stale")
        _ = try tool("get_diary_work", using: &session)
        guard case let .away(worked, _) = try AgentPresence.status(db, project: "Orchard", now: later), worked > 0 else {
            throw EngineError.invalid("An agent that checked in for work shows when it last did")
        }
        try AgentPresence.close(db, id: session.connectionID)
        guard case .away = try AgentPresence.status(db, project: "Orchard") else {
            throw EngineError.invalid("A closed connection is no longer connected")
        }
        _ = mcp(path, workspace: true)
        guard case let .connected(all) = try AgentPresence.status(db, project: nil), all.kind == .workspace,
              case .connected = try AgentPresence.status(db, project: "Orchard") else {
            throw EngineError.invalid("The all-projects connection counts everywhere")
        }
        let heartbeat = AgentPresence.Heartbeat(path: path, id: session.connectionID, interval: 0.05)
        Thread.sleep(forTimeInterval: 0.3)
        heartbeat.stop()
        let closed = try AgentPresence.connections(db, project: "Orchard").first { $0.id == session.connectionID }
        try check(closed?.closedAt != nil, "the heartbeat closes the connection when the agent leaves")
        try scheduleBadge()
    }

    /// "Daylanes runs it" connects only while it writes, so between runs the badge says the schedule is on.
    static func scheduleBadge() throws {
        let now = Date()
        let at = now.timeIntervalSince1970
        let never = AgentPresence.Status.never
        try check(AgentPresence.badge(never, schedule: nil) == .never, "no agent and no schedule is not connected")
        try check(AgentPresence.badge(never, schedule: .init(agent: .claude, attempt: nil), now: now)
                  == .scheduled(.claude, lastRun: nil), "a schedule that hasn't run yet is still on schedule")
        let done = DiarySchedule.Attempt(message: "", at: at - 600)
        try check(AgentPresence.badge(never, schedule: .init(agent: .claude, attempt: done), now: now)
                  == .scheduled(.claude, lastRun: Int((at - 600) * 1000)), "a schedule that ran shows when it wrote")
        let running = DiarySchedule.Attempt(message: "", at: at - 60, running: true)
        try check(AgentPresence.badge(never, schedule: .init(agent: .codex, attempt: running), now: now) == .running(.codex),
                  "a run in progress shows as writing")
        let stuck = DiarySchedule.Attempt(message: "", at: at - 2 * 3600, running: true)
        try check(AgentPresence.badge(never, schedule: .init(agent: .codex, attempt: stuck), now: now)
                  == .scheduled(.codex, lastRun: nil), "a run stuck for hours doesn't show as writing")
        let failed = DiarySchedule.Attempt(message: "Claude Code stopped with exit status 1.", at: at - 60)
        try check(AgentPresence.badge(never, schedule: .init(agent: .claude, attempt: failed), now: now)
                  == .failed(.claude, message: failed.message), "a failed run says so")
    }

    /// A date always maps to its own window, writing one date leaves the others alone, and gaps are due.
    static func workdayWindows(_ db: Database, path: String, rome: TimeZone) throws {
        let midnight = DiaryClock(zone: rome, cutoff: 0)
        try DiaryStore.saveClock(db, midnight)
        let project = "Workbench"
        try Store.createProject(db, name: project, client: "Example Studio", kind: "billable", folder: nil)
        let routine = DiaryRoutine(firstDay: "2026-11-24")
        try DiaryStore.saveRoutine(db, project: project, routine)
        let now = midnight.instant(try Day.parse("2026-12-01"), at: 9 * 60 + 30)
        let nov17 = try Day.parse("2026-11-17")
        let nov18 = nov17.adding(days: 1)
        let nov19 = nov17.adding(days: 2)
        let nov20 = nov17.adding(days: 3)
        let nov23 = nov17.adding(days: 6)
        let nov24 = nov17.adding(days: 7)

        func ask(_ day: Day) throws -> DiaryStore.Work {
            guard let work = try DiaryStore.work(db, project: project, routine: routine, day: day, now: now) else {
                throw EngineError.invalid("No work for \(day.iso)")
            }
            return work
        }
        func write(_ day: Day) throws {
            let work = try ask(day)
            _ = try db.transaction {
                try DiaryStore.submit(db, project: project, work: work, through: work.through,
                                      revision: work.draft?.revision ?? 0,
                                      content: DiaryContent(headline: day.iso, summary: "Work on \(day.iso)."))
            }
        }

        // 1. Each date starts at its own midnight in Rome (UTC+1 in November).
        let first17 = try ask(nov17).window
        let first18 = try ask(nov18).window
        let first24 = try ask(nov24).window
        try check(first17 == DiaryWindow(start: 1_794_870_000_000, end: 1_794_956_400_000, timezone: "Europe/Rome")
                  && first18.start == 1_794_956_400_000 && first18.end == 1_795_042_800_000
                  && first24.start == 1_795_474_800_000 && first24.end == 1_795_561_200_000,
                  "a work date's window runs from its own midnight to the next")

        // 2. Writing 17 Nov keeps the draft on 17 Nov, even after the ledger is opened again.
        try write(nov17)
        _ = try Schema.open(path)
        let again17 = try ask(nov17)
        let again18 = try ask(nov18)
        try check(again17.draft?.content.headline == nov17.iso && again17.window == first17
                  && again18.draft == nil && again18.window == first18,
                  "writing one date leaves its window and the next date's window alone")

        // 3. Daylight saving days are 23 and 25 hours long.
        let spring = midnight.window(try Day.parse("2026-03-29"))
        let autumn = midnight.window(try Day.parse("2026-10-25"))
        try check(spring.end - spring.start == 23 * 3_600_000 && autumn.end - autumn.start == 25 * 3_600_000
                  && Day.local(spring.start, rome).iso == "2026-03-29" && Day.local(autumn.end - 1, rome).iso == "2026-10-25",
                  "daylight saving days keep their midnights")

        // 4. A missing weekday before the routine's first day is due once later days are written; weekends are not.
        try write(nov19)
        try check(try DiaryStore.work(db, project: project, routine: routine, now: now)?.day == nov18,
                  "the default query returns the oldest weekday gap")
        try write(nov18)
        try write(nov20)
        try check(try DiaryStore.work(db, project: project, routine: routine, now: now)?.day == nov23,
                  "the default query skips the weekend")

        // An entry an older build saved with the window of the next day stays on the date it was saved under.
        let evening = DiaryClock(zone: rome, cutoff: 23 * 60)
        let legacy = "Legacy"
        try Store.createProject(db, name: legacy, client: "Example Studio", kind: "billable", folder: nil)
        try db.execute("INSERT INTO diary_entries (project, work_date, window, through, revision, content) VALUES (?, ?, ?, ?, 1, ?)",
                       [legacy, nov19.iso, try DiaryStore.encode(DiaryWindow(
                           start: DiaryClock.millis(evening.instant(nov19, at: 1380)),
                           end: DiaryClock.millis(evening.instant(nov20, at: 1380)), timezone: rome.identifier)),
                        0, try DiaryStore.encode(DiaryContent(headline: "Old build", summary: "Saved by an older build."))])
        _ = try Schema.open(path)
        _ = try Schema.open(path)
        try check(try DiaryStore.entry(db, project: legacy, day: nov19.iso) != nil
                  && DiaryStore.entry(db, project: legacy, day: nov20.iso) == nil,
                  "opening the ledger no longer moves saved entries to another date")

        // An MCP server whose executable was replaced by an update asks to be restarted instead of answering.
        let binary = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("TrackerCLI")
        try Data("old".utf8).write(to: binary)
        let watch = MCP.ExecutableStamp.watcher(path: binary.path)
        try check(watch() == nil, "an unchanged executable answers")
        try FileManager.default.removeItem(at: binary)
        try Data("new build".utf8).write(to: binary)
        try check(watch() == MCP.ExecutableStamp.restartMessage, "a replaced executable asks for a restart")
        var options = MCP.Options(databasePath: path, access: .write, diaryRoutine: routine.id, lockReason: { nil })
        options.restartReason = watch
        var session = MCP.Session(options: options)
        _ = MCP.answer("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\"}", session: &session)
        let reply = try JSON.parse(MCP.answer("""
            {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_diary_work","arguments":{}}}
            """, session: &session) ?? "{}")
        try check(reply["result"]["isError"].boolValue == true
                  && reply["result"]["structuredContent"]["error"]["code"].stringValue == "restart_required",
                  "a stale Diary server refuses to read or write")
    }
}
