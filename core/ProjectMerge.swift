import Foundation

/// Merges one project into another: all its time, usage, folders, rules, links and diary move to the
/// target, then the project is removed. Where both have a single-valued setting (billing terms, rates,
/// colour, GitHub link, diary routine, a retrospective), the target's is kept.
enum ProjectMerge {
    static func merge(_ db: Database, source: String, into target: String) throws -> JSON {
        if source == target { throw EngineError.invalid("Choose another project to merge into") }
        try Store.project(db, source)
        try Store.project(db, target)
        // A merge can't be undone in the app, so keep a copy of the ledger next to it first.
        var backup: String?
        if db.path.hasPrefix("/") {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd-HHmmss"
            let stamp = format.string(from: Date())
            let path = (db.path as NSString).deletingLastPathComponent + "/ledger.backup-before-merge-\(stamp).sqlite3"
            try db.backup(to: path)
            backup = path
        }
        return try db.transaction {
            var moved: [(String, JSON)] = []
            func move(_ table: String) throws {
                let count = try db.execute("UPDATE \(table) SET project = ? WHERE project = ?", [target, source])
                moved.append((table, .int(Int64(count))))
            }
            for table in ["entries", "focus_blocks", "focus_rules", "toggl_time", "folders", "repo_projects",
                          "diary_requests", "agent_connections"] {
                try move(table)
            }

            // GitHub: the target keeps its own link; the merged project's repository then becomes a
            // repository rule, so its work keeps going to the target.
            if let link = try db.first("SELECT repo, refreshed_at FROM github_projects WHERE project = ?", [source]),
               let repo = link["repo"].string {
                let targetLinked = try db.first("SELECT 1 FROM github_projects WHERE project = ?", [target]) != nil
                if targetLinked {
                    try Store.clearPullRequests(db, project: source)
                    try db.execute("DELETE FROM github_projects WHERE project = ?", [source])
                    try db.execute("INSERT OR IGNORE INTO repo_projects VALUES (?, ?)", [try GitHub.repoName(repo), target])
                } else {
                    try db.execute("INSERT INTO github_projects (project, repo, refreshed_at) VALUES (?, ?, ?)",
                                   [target, repo, link["refreshed_at"]])
                    try db.execute("UPDATE github_prs SET project = ? WHERE project = ?", [target, source])
                    try db.execute("UPDATE github_pr_routes SET project = ? WHERE project = ?", [target, source])
                    try db.execute("DELETE FROM github_projects WHERE project = ?", [source])
                }
            }
            try db.execute("DELETE FROM settings WHERE key = ?", [GitHub.autoLinkOffKey(source)])

            // One value per project: keep the target's, else take the merged project's.
            for table in ["billing_terms", "appearance"] {
                try db.execute("UPDATE OR IGNORE \(table) SET name = ? WHERE scope = 'project' AND name = ?", [target, source])
                try db.execute("DELETE FROM \(table) WHERE scope = 'project' AND name = ?", [source])
            }
            try db.execute("UPDATE OR IGNORE rates SET name = ? WHERE scope = 'project' AND name = ?", [target, source])
            try db.execute("DELETE FROM rates WHERE scope = 'project' AND name = ?", [source])
            try ProviderUsage.moveAssignments(db, from: source, to: target)

            // Diary: a day written for both projects keeps both texts, the target's first.
            var combined = 0
            for row in try db.query("SELECT work_date, content FROM diary_entries WHERE project = ? AND work_date IN "
                                    + "(SELECT work_date FROM diary_entries WHERE project = ?)", [source, target]) {
                guard let day = row["work_date"].string, let content = row["content"].string else { continue }
                try db.execute("UPDATE diary_entries SET content = content || ? || ?, revision = revision + 1 "
                               + "WHERE project = ? AND work_date = ?", ["\n\n---\n\n", content, target, day])
                try db.execute("DELETE FROM diary_entries WHERE project = ? AND work_date = ?", [source, day])
                combined += 1
            }
            try move("diary_entries")
            moved.append(("diary_days_combined", .int(Int64(combined))))
            try db.execute("UPDATE OR IGNORE diary_routines SET project = ? WHERE project = ?", [target, source])
            try db.execute("UPDATE OR IGNORE diary_retros SET project = ? WHERE project = ?", [target, source])

            // Anything left (a routine or retrospective the target already has) goes with the project.
            try db.execute("DELETE FROM projects WHERE name = ?", [source])
            return .object([("merged", .string(source)), ("into", .string(target)), ("backup", .optional(backup)),
                            ("moved", .object(moved))])
        }
    }
}
