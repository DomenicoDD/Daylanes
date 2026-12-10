import Combine
import SwiftUI

/// The project diary: the usual page header, then the recent workdays newest first on a timeline with the date on
/// the left. Each entry sits in a faint outline. Days without an entry fold into a quiet row.
struct DiaryPage: View {
    let snapshot: Snapshot
    @State private var span = DiaryPage.step
    @State private var entries: [DiaryEntry] = []
    @State private var oldest: String?
    @State private var currentDay: String?
    @State private var clock: DiaryClock?
    @State private var client: String?
    @State private var project: String?
    @State private var setup: SetupTarget?
    @State private var editing: DiaryEntry?
    @State private var copied: String?
    @State private var error: String?
    @State private var scale = DiaryScale.days
    @State private var retros: [DiaryRetro] = []
    @State private var retroStats: [String: JSON] = [:]
    /// Days with an entry, per project, for the periods the retrospective scales list.
    @State private var entryDays: [String: Set<String>] = [:]
    @State private var presence = AgentPresence.Badge.never
    @State private var editingRetro: DiaryRetro?
    @State private var notice: String?

    private static let step = 14
    static let scrollSpace = "diary-scroll"
    /// Entries are capped at a 65-character reading measure plus their padding.
    private let entryWidth = DiaryMarkdown.measure() + 32

    private var filteredProjects: [Project] {
        snapshot.projects.filter { client == nil || $0.client == client }
    }

    private var shown: [DiaryEntry] { DiaryPageData(entries, client: client, project: project).entries }
    private var zone: TimeZone { clock?.zone ?? TimeZone(identifier: snapshot.timezone) ?? .current }

    private var range: (first: Day, last: Day)? {
        guard let currentDay, let last = try? Day.parse(currentDay) else { return nil }
        return (last.adding(days: 1 - span), last)
    }

    private var rows: [DiaryTimeline.Row] {
        guard let range else { return [] }
        return DiaryTimeline.rows(shown, from: range.first, through: range.last)
    }

    var body: some View {
        VStack(spacing: 0) {
            // The header stays put while the days scroll under it. Same column and padding as Overview and
            // Projects, so it doesn't move when switching pages.
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: "Diary", subtitle: status) { actions }
                // Days, Months, Quarters, Years sit on their own line under the status text.
                scalePicker
            }
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 16)
                .frame(maxWidth: 1120)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    content
                }
                .padding(.horizontal, 28)
                .padding(.top, 18)
                .padding(.bottom, 24)
                .frame(maxWidth: 1120)
                .frame(maxWidth: .infinity)
            }
            .coordinateSpace(name: DiaryPage.scrollSpace)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
        }
        .accessibilityIdentifier("diary-page")
        .task(id: snapshot.database) { reload() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: DiaryStore.changed)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .onChange(of: span) { _, _ in reload() }
        .onChange(of: scale) { _, _ in reload() }
        .onChange(of: project) { _, _ in reload() }
        .onChange(of: client) { _, _ in reload() }
        .onReceive(Timer.publish(every: AgentPresence.interval, on: .main, in: .common).autoconnect()) { _ in loadPresence() }
        .onChange(of: snapshot.projects.map(\.name)) { _, names in
            if let project, !names.contains(project) { self.project = nil }
        }
        .sheet(item: $editing) { entry in
            DiaryEntryEditor(database: snapshot.database, entry: entry, didSave: reload)
        }
        .sheet(item: $editingRetro) { retro in
            DiaryRetroEditor(database: snapshot.database, retro: retro, didSave: reload)
        }
        .onReceive(AppRoute.shared.$diarySetup) { requested in
            guard requested else { return }
            DispatchQueue.main.async { AppRoute.shared.diarySetup = false }
            if !snapshot.projects.isEmpty { setup = SetupTarget(project: project) }
        }
        .sheet(item: $setup) { target in
            DiarySetupSheet(database: snapshot.database, projects: snapshot.projects, project: target.project) { name in
                client = snapshot.projects.first { $0.name == name }?.client
                project = name
                reload()
            }
        }
    }

    // MARK: Header

    private var status: String {
        var parts = [project ?? client ?? "All projects"]
        if let latest = shown.first {
            parts.append("latest entry " + dateFor(latest.day).formatted(dateFormat(.dateTime.weekday(.wide).day().month(.wide))))
        }
        if let clock {
            parts.append("workday ends at \(DiaryClock.label(clock.cutoff))")
        }
        return parts.joined(separator: " · ")
    }

    private var scalePicker: some View {
        Picker("Scale", selection: $scale) {
            ForEach(DiaryScale.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier("diary-scale")
    }

    private var actions: some View {
        HStack(spacing: 6) {
            agentPill
            Menu {
                Picker("Client", selection: $client) {
                    Text("All clients").tag(nil as String?)
                    ForEach(snapshot.clients, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .pickerStyle(.inline)
                Picker("Project", selection: $project) {
                    Text("All projects").tag(nil as String?)
                    ForEach(filteredProjects) { Text($0.name).tag(Optional($0.name)) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(project ?? client ?? "All projects", systemImage: "line.3.horizontal.decrease")
            }
            .menuStyle(.button)
            .buttonStyle(PillButtonStyle())
            .fixedSize()
            .accessibilityLabel("Filter by client or project")
            .onChange(of: client) { _, _ in
                if !filteredProjects.contains(where: { $0.name == project }) { project = nil }
            }
            Button {
                setup = SetupTarget(project: project)
            } label: {
                Label("Set up diary…", systemImage: "gearshape")
            }
            .buttonStyle(PillButtonStyle())
            .disabled(snapshot.projects.isEmpty)
        }
    }

    // MARK: Timeline

    @ViewBuilder
    private var content: some View {
        if let error {
            VStack(alignment: .leading, spacing: 8) {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                Button("Retry", action: reload)
            }
        } else if currentDay == nil {
            ProgressView("Loading diary…")
        } else if oldest == nil {
            emptyState
        } else if let kind = scale.kind {
            retroContent(kind)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    timelineRow(row, last: index == rows.count - 1)
                }
            }
            if let oldest, let range, oldest < range.first.iso {
                Button("Show earlier days") { span += Self.step }
                    .buttonStyle(PillButtonStyle())
                    .padding(.leading, 106)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Your diary starts here", systemImage: "book.pages")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)
            Text("Pick a project and copy its prompt into Codex, Claude Code or any agent. It writes a short entry for each workday from your commits, pull requests and notes, and it shows up here.")
                .font(.callout)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(project.map { "Set up the \($0) diary" } ?? "Set up a project diary") {
                setup = SetupTarget(project: project)
            }
            .buttonStyle(PillButtonStyle(prominent: true))
            .disabled(snapshot.projects.isEmpty)
            .padding(.top, 4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .blockSurface()
    }

    private func timelineRow(_ row: DiaryTimeline.Row, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            // The hidden copy makes the row at least as tall as its date; the visible one sticks to the top of
            // the scroll view while its day scrolls past.
            when(row).frame(width: 78, alignment: .leading).hidden()
                .frame(maxHeight: .infinity, alignment: .top)
                .overlay(alignment: .topLeading) {
                    StickyInRow(space: DiaryPage.scrollSpace) { when(row).frame(width: 78, alignment: .leading) }
                }
            rail(row, last: last).frame(width: 28)
            Group {
                switch row {
                case let .day(_, entries):
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(entries) { entryView($0) }
                    }
                case let .quiet(from, to):
                    Text(quietText(from: from, to: to))
                        .font(.callout)
                        .foregroundStyle(Theme.secondary)
                        .padding(.top, 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, quiet(row) ? 20 : 22)
    }

    private func quiet(_ row: DiaryTimeline.Row) -> Bool {
        if case .quiet = row { return true }
        return false
    }

    private func quietText(from: String, to: String) -> String {
        if to == currentDay { return "Today’s entry lands here after the workday ends." }
        return from == to ? "No entry" : "No entries"
    }

    @ViewBuilder
    private func when(_ row: DiaryTimeline.Row) -> some View {
        switch row {
        case let .day(day, entries):
            VStack(alignment: .leading, spacing: 3) {
                Text(dateFor(day).formatted(dateFormat(.dateTime.day().month(.abbreviated))))
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
                Text(dateFor(day).formatted(dateFormat(.dateTime.weekday(.wide))))
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                if day == currentDay {
                    Chip(text: "Today", tint: .purple).padding(.top, 3)
                } else if entries.contains(where: \.early) {
                    Chip(text: "Early", tint: .amber).padding(.top, 3)
                        .help("This workday has not yet been refreshed through its cutoff.")
                }
            }
            // Level with the headline inside the entry block.
            .padding(.top, 12)
            .accessibilityElement(children: .combine)
        case let .quiet(from, to):
            VStack(alignment: .leading, spacing: 3) {
                Text(quietRange(from: from, to: to))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondary)
                if to == currentDay { Chip(text: "Today", tint: .purple).padding(.top, 3) }
            }
            .padding(.top, 1)
        }
    }

    private func quietRange(from: String, to: String) -> String {
        let style = dateFormat(.dateTime.day().month(.abbreviated))
        if from == to { return dateFor(from).formatted(style) }
        // Month first, so within one month the end drops it: "Nov 12–23". ISO days share a "YYYY-MM" prefix then.
        if from.prefix(7) == to.prefix(7) {
            return dateFor(from).formatted(style) + "–" + dateFor(to).formatted(dateFormat(.dateTime.day()))
        }
        let full = from.prefix(4) == to.prefix(4) ? style : dateFormat(.dateTime.day().month(.abbreviated).year())
        return dateFor(from).formatted(full) + " – " + dateFor(to).formatted(full)
    }

    private func rail(_ row: DiaryTimeline.Row, last: Bool) -> some View {
        VStack(spacing: 0) {
            Circle()
                .fill(quiet(row) ? Theme.secondary.opacity(0.45) : Theme.accent)
                .frame(width: quiet(row) ? 7 : 9, height: quiet(row) ? 7 : 9)
                // A day's dot sits level with its date, which lines up with the entry block's headline.
                .padding(.top, quiet(row) ? 6 : 17)
            Rectangle()
                .fill(last ? Color.clear : Theme.secondary.opacity(0.25))
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .padding(.top, 4)
        }
        .accessibilityHidden(true)
    }

    // MARK: Entry

    private func entryView(_ entry: DiaryEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if project == nil {
                Chip(text: entry.project, dot: ProjectColor.color(for: entry.project))
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.headline)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Edit…", systemImage: "pencil") { editing = entry }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.Tint.neutral.ink)
                    .accessibilityLabel("Edit \(entry.project) diary")
            }
            if !entry.summary.isEmpty {
                DiaryMarkdown(text: entry.summary)
            }
            if !entry.standup.pythonStripped.isEmpty { standup(entry) }
            ForEach(Array(entry.details.enumerated()), id: \.offset) { _, section in
                detail(section)
            }
            let sources = entry.content.sources ?? []
            if !sources.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(sources.enumerated()), id: \.offset) { _, source in sourceChip(source) }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        // No grey fill: the entry is outlined with the faint hairline so long diaries stay light.
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
        .frame(maxWidth: entryWidth, alignment: .leading)
    }

    private func standup(_ entry: DiaryEntry) -> some View {
        let text = entry.standup.pythonStripped
        let seconds = max(10, Int((Double(text.split(whereSeparator: \.isWhitespace).count) / 150 * 60 / 10).rounded()) * 10)
        let isCopied = copied == entry.day + "/" + entry.project
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Standup · about \(seconds) sec read aloud", systemImage: "mic")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                Button(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "document.on.document") {
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(text, forType: .string) { copied = entry.day + "/" + entry.project }
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .accessibilityLabel("Copy standup")
                .accessibilityIdentifier("diary-copy-standup")
            }
            Text(text)
                .font(.system(size: 14))
                .lineSpacing(4)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("diary-standup")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.block.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func detail(_ section: DiarySection) -> some View {
        switch section.title {
        case "Waiting on":
            callout(section, icon: "hourglass", tint: .amber)
        case "Suggested next":
            callout(section, icon: "arrow.turn.down.right", tint: .blue)
        default:
            VStack(alignment: .leading, spacing: 3) {
                Text(section.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                    .accessibilityAddTraits(.isHeader)
                if !section.text.isEmpty {
                    DiaryMarkdown(text: section.text)
                }
                sourceRow(section.sources ?? [])
            }
            .padding(.top, 2)
        }
    }

    private func callout(_ section: DiarySection, icon: String, tint: Theme.Tint) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(section.title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint.ink)
                .accessibilityAddTraits(.isHeader)
            if !section.text.isEmpty {
                DiaryMarkdown(text: section.text)
            }
            sourceRow(section.sources ?? [])
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func sourceRow(_ sources: [DiarySource]) -> some View {
        if !sources.isEmpty {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(Array(sources.enumerated()), id: \.offset) { _, source in sourceChip(source) }
            }
            .padding(.top, 2)
        }
    }

    private func sourceChip(_ source: DiarySource) -> some View {
        Link(destination: source.url) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold))
                // FlowLayout measures chips at their ideal width, so shorten long titles here; the full one is in the tooltip.
                Text(source.title.count > 48 ? String(source.title.prefix(47)) + "…" : source.title).lineLimit(1)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(Theme.Tint.neutral.ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.block, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(source.title + "\n" + source.url.absoluteString)
    }

    // MARK: Data

    private func dateFor(_ key: String) -> Date {
        guard let day = try? Day.parse(key) else { return .now }
        return DiaryClock.date(day.midnight(zone))
    }

    private func dateFormat(_ style: Date.FormatStyle) -> Date.FormatStyle {
        var result = style
        result.timeZone = zone
        result.calendar = TimeZones.calendar(zone)
        // Month first ("Nov 25"), like the Overview and Projects period subtitles, whatever the Mac's region.
        result.locale = Locale(identifier: "en_US")
        return result
    }

    private func reload() {
        do {
            let db = try Schema.open(snapshot.database)
            let clock = try DiaryStore.clock(db)
            self.clock = clock
            let last = clock.workday(.now)
            currentDay = last.iso
            oldest = try DiaryStore.days(db).last
            entries = try DiaryStore.entries(db, from: last.adding(days: 1 - span).iso, through: last.iso)
            if let kind = scale.kind { try loadRetros(db, kind: kind) }
            loadPresence(db)
            error = nil
        } catch {
            self.error = "Couldn’t load the diary. \(error.localizedDescription)"
        }
    }
}

// MARK: - Retrospectives

enum DiaryScale: String, CaseIterable, Identifiable {
    case days, months, quarters, years

    var id: Self { self }
    var title: String { rawValue.capitalized }

    var kind: DiaryPeriod.Kind? {
        switch self {
        case .days: nil
        case .months: .month
        case .quarters: .quarter
        case .years: .year
        }
    }
}

extension DiaryPage {
    /// The project whose retrospectives are shown, or nil for all projects combined. With only a client chosen,
    /// each of the client's projects shows its own.
    private var retroScope: String? { project }
    private var showsClientProjects: Bool { project == nil && client != nil }

    private func scopeRetros(_ period: DiaryPeriod) -> [DiaryRetro] {
        retros.filter { retro in
            guard retro.period == period else { return false }
            if let project { return retro.project == project }
            if let client { return retro.project.map { name in snapshot.projects.contains { $0.name == name && $0.client == client } } ?? false }
            return retro.project == nil
        }
    }

    private func scopeHasEntries(_ period: DiaryPeriod) -> Bool {
        let names: [String] = if let project { [project] }
            else if let client { snapshot.projects.filter { $0.client == client }.map(\.name) }
            else { Array(entryDays.keys) }
        return names.contains { name in
            (entryDays[name] ?? []).contains { day in (try? Day.parse(day)).map(period.contains) ?? false }
        }
    }

    /// Periods from the current one back to the one holding the oldest entry, newest first.
    private func periods(_ kind: DiaryPeriod.Kind) -> [DiaryPeriod] {
        guard let currentDay, let today = try? Day.parse(currentDay) else { return [] }
        let firstDay = entryDays.values.flatMap { $0 }.min().flatMap { try? Day.parse($0) } ?? today
        var period = DiaryPeriod(kind, containing: firstDay)
        let current = DiaryPeriod(kind, containing: today)
        var list: [DiaryPeriod] = []
        while period <= current, list.count < 60 {
            list.append(period)
            period = period.next
        }
        return list.reversed()
    }

    @ViewBuilder
    func retroContent(_ kind: DiaryPeriod.Kind) -> some View {
        if let notice {
            Label(notice, systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(Theme.secondary)
                .padding(.leading, 106)
        }
        let list = periods(kind)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.key) { index, period in
                retroRow(period, last: index == list.count - 1)
            }
        }
    }

    private func isCurrent(_ period: DiaryPeriod) -> Bool {
        guard let currentDay, let today = try? Day.parse(currentDay) else { return false }
        return period.contains(today)
    }

    private func retroRow(_ period: DiaryPeriod, last: Bool) -> some View {
        let saved = scopeRetros(period)
        let hasEntries = scopeHasEntries(period)
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(period.label)
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(saved.isEmpty ? Theme.secondary : Theme.text)
                if isCurrent(period) {
                    Chip(text: "In progress", tint: .purple).padding(.top, 3)
                }
            }
            .frame(width: 78, alignment: .leading)
            .padding(.top, saved.isEmpty ? 1 : 12)
            VStack(spacing: 0) {
                Circle()
                    .fill(saved.isEmpty ? Theme.secondary.opacity(0.45) : Theme.accent)
                    .frame(width: saved.isEmpty ? 7 : 9, height: saved.isEmpty ? 7 : 9)
                    .padding(.top, saved.isEmpty ? 6 : 17)
                Rectangle()
                    .fill(last ? Color.clear : Theme.secondary.opacity(0.25))
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                    .padding(.top, 4)
            }
            .frame(width: 28)
            .accessibilityHidden(true)
            Group {
                if !saved.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(saved) { retroView($0) }
                    }
                } else if !hasEntries {
                    Text("No entries").font(.callout).foregroundStyle(Theme.secondary).padding(.top, 1)
                } else {
                    HStack(spacing: 10) {
                        Text(isCurrent(period) ? "Not written yet. You can write it so far." : "Not written yet.")
                            .font(.callout)
                            .foregroundStyle(Theme.secondary)
                        if !showsClientProjects {
                            Button(isCurrent(period) ? "Write so far" : "Write now") { requestRetro(period, project: retroScope) }
                                .buttonStyle(PillButtonStyle())
                                .accessibilityIdentifier("diary-retro-write")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, saved.isEmpty ? 20 : 22)
    }

    private func retroView(_ retro: DiaryRetro) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if project == nil, let name = retro.project {
                Chip(text: name, dot: ProjectColor.color(for: name))
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(retro.headline)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Rewrite", systemImage: "arrow.clockwise") { requestRetro(retro.period, project: retro.project) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.Tint.neutral.ink)
                    .help("Ask your agent to write this retrospective again")
                Button("Edit…", systemImage: "pencil") { editingRetro = retro }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.Tint.neutral.ink)
            }
            if let stats = retroStats[retro.id] { statsLine(stats) }
            if !retro.summary.isEmpty { DiaryMarkdown(text: retro.summary) }
            ForEach(Array(retro.details.enumerated()), id: \.offset) { _, section in
                detail(section)
            }
            let sources = retro.content.sources ?? []
            if !sources.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(sources.enumerated()), id: \.offset) { _, source in sourceChip(source) }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
        .frame(maxWidth: entryWidth, alignment: .leading)
    }

    private func statsLine(_ stats: JSON) -> some View {
        func hours(_ value: JSON) -> String {
            guard case let .double(number) = value else { return "0 h" }
            return (number == number.rounded() ? String(Int(number)) : String(format: "%.1f", number)) + " h"
        }
        let days = stats["active_days"].intValue ?? 0
        let parts = ["\(days) active \(days == 1 ? "day" : "days")", hours(stats["your_hours"]) + " yours",
                     hours(stats["agent_hours"]) + " agents"]
        return Text(parts.joined(separator: " · "))
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(Theme.secondary)
    }

    // MARK: Agent connection

    var agentPill: some View {
        let (text, tint, help): (String, Theme.Tint, String) = switch presence {
        case let .connected(connection):
            ("\(Self.agentName(connection)) connected", .green,
             "An agent session with the Diary tools is open now. It last checked in \(Self.ago(connection.seenAt)).")
        case let .running(agent):
            ("\(agent.title) writing…", .green, "Daylanes started \(agent.title) and it is writing the diary now.")
        case let .failed(agent, message):
            ("Last run failed", .amber, "Daylanes runs \(agent.title) for this diary, but its last run didn’t save. \(message)")
        case let .scheduled(agent, lastRun):
            ("\(agent.title) on schedule", .green,
             "Daylanes runs \(agent.title) on its own after each workday ends. It connects only while it writes, "
                + (lastRun.map { "and last wrote \(Self.ago($0))." } ?? "and hasn’t needed to write yet."))
        case let .away(worked, connection):
            ("Last run \(Self.ago(worked))", .neutral,
             "\(Self.agentName(connection)) is not connected right now. It last checked the Diary for work \(Self.ago(worked)). Retrospectives you ask for are written on its next run.")
        case .never:
            ("No agent connected", .amber, "No agent has connected to this Diary yet. Set one up to write entries and retrospectives.")
        }
        return Button {
            setup = SetupTarget(project: project)
        } label: {
            HStack(spacing: 5) {
                Circle().fill(tint.ink).frame(width: 7, height: 7)
                // Never shrink to "…": the pill keeps its full text and the header makes room for it.
                Text(text).lineLimit(1).fixedSize()
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(tint.ink)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(tint.fill, in: Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .disabled(snapshot.projects.isEmpty)
        .accessibilityIdentifier("diary-agent-status")
    }

    static func agentName(_ connection: AgentPresence.Connection) -> String {
        switch connection.client?.lowercased() {
        case let name? where name.contains("claude"): "Claude Code"
        case let name? where name.contains("codex"): "Codex"
        default: connection.clientName
        }
    }

    static func ago(_ millis: Int) -> String {
        let seconds = max(0, Date().timeIntervalSince1970 - Double(millis) / 1000)
        if seconds < 90 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.locale = Locale(identifier: "en_US")
        return formatter.localizedString(for: DiaryClock.date(millis), relativeTo: .now)
    }

    // MARK: Data

    func loadPresence(_ db: Database? = nil) {
        guard let db = db ?? (try? Database.readOnly(snapshot.database)) else { return }
        let status = (try? AgentPresence.status(db, project: project)) ?? .never
        let schedule = project.flatMap { DiarySchedule.summary(db, database: snapshot.database, project: $0) }
        presence = AgentPresence.badge(status, schedule: schedule)
    }

    func loadRetros(_ db: Database, kind: DiaryPeriod.Kind) throws {
        retros = try DiaryRetroStore.retros(db, kind: kind, project: project, combined: client == nil)
        var days: [String: Set<String>] = [:]
        for row in try db.query("SELECT project, work_date FROM diary_entries") {
            guard let name = row["project"].string, let day = row["work_date"].string else { continue }
            days[name, default: []].insert(day)
        }
        entryDays = days
        var stats: [String: JSON] = [:]
        for retro in retros { stats[retro.id] = try DiaryRetroStore.stats(db, project: retro.project, period: retro.period) }
        retroStats = stats
    }

    /// Asks for a retrospective. With "Daylanes runs it" set up for the project, starts the run now; otherwise
    /// the connected agent picks it up the next time it checks the Diary for work.
    func requestRetro(_ period: DiaryPeriod, project scope: String?) {
        do {
            let db = try Schema.open(snapshot.database)
            try db.transaction { try DiaryRetroStore.request(db, project: scope, period: period) }
            if let scope, let routine = try DiaryStore.routine(db, project: scope),
               let runner = DiarySchedule.installed(routine.id, database: snapshot.database),
               let cli = Bundle.main.url(forAuxiliaryExecutable: "TrackerCLI")?.path {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: cli)
                process.arguments = ["diary-run", snapshot.database, routine.id.uuidString, runner.agent.rawValue,
                                     runner.executable, runner.directory, "--force"]
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try process.run()
                notice = "\(runner.agent.title) is writing the \(period.label) retrospective now."
            } else {
                notice = switch presence {
                case let .connected(connection):
                    "Asked for \(period.label). \(Self.agentName(connection)) writes it the next time it checks the Diary for work."
                case .away, .running, .failed, .scheduled:
                    "Asked for \(period.label). It’s written on your agent’s next Diary run."
                case .never:
                    "Asked for \(period.label). Connect an agent with Set up diary… to write it."
                }
            }
        } catch {
            notice = "Couldn’t ask for the retrospective. \(error.localizedDescription)"
        }
    }
}

private struct DiaryRetroEditor: View {
    let database: String
    let retro: DiaryRetro
    let didSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var error: String?

    private var fields: [(key: String, title: String, generated: String)] {
        [("headline", "Headline", retro.content.headline), ("summary", "Summary", retro.content.summary)]
            + DiaryRetroContent.fields.map { ($0.key, $0.title, retro.content[keyPath: $0.value] ?? "") }
            + (retro.content.sections ?? []).map { ("section/" + $0.title, $0.title, $0.text) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit \(retro.project ?? "All projects") · \(retro.period.label)").font(.title2.bold())
            Text("Edited fields keep your wording when the agent writes the retrospective again.")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(fields, id: \.key) { field in
                        Text(field.title).font(.headline)
                        TextField(field.title, text: Binding(get: { values[field.key] ?? retro.edits[field.key] ?? field.generated },
                                                             set: { values[field.key] = $0 }), axis: .vertical)
                            .lineLimit(field.key == "headline" ? 1...3 : 2...10)
                            .accessibilityLabel(field.title)
                    }
                }
                .padding(.vertical, 4)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save edits") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560, height: 560)
    }

    private func save() {
        var edits = retro.edits
        for field in fields {
            guard let value = values[field.key] else { continue }
            edits[field.key] = value == field.generated ? nil : value
        }
        do {
            let db = try Schema.open(database)
            try db.transaction { try DiaryRetroStore.saveEdits(db, retro: retro, edits: edits) }
            didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct SetupTarget: Identifiable {
    let id = UUID()
    let project: String?
}

private struct DiaryEntryEditor: View {
    let database: String
    let entry: DiaryEntry
    let didSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var overrides: [String: String] = [:]
    @State private var error: String?

    private var fields: [(key: String, title: String, text: String, generated: String)] {
        let core = [("headline", "Headline", entry.headline, entry.content.headline),
                    ("summary", "Summary", entry.summary, entry.content.summary),
                    ("standup", "Standup", entry.standup, entry.content.standup ?? "")]
        let details = DiaryContent.fields.map { field in
            let generated = entry.content[keyPath: field.value] ?? ""
            return (field.key, field.title, entry.edits[field.key] ?? generated, generated)
        }
        let custom = entry.customSections.map { section in
            ("section/" + section.title, section.title, section.text,
             entry.content.sections?.first(where: { $0.title == section.title })?.text ?? "")
        }
        return core + details + custom
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit \(entry.project) diary").font(.title2.bold())
            Text("Edited fields keep your wording when the agent refreshes the draft.")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(fields, id: \.key) { field in
                        HStack {
                            Text(field.title).font(.headline)
                            Spacer()
                            if overrides[field.key] != nil {
                                Button("Use agent version") {
                                    values[field.key] = field.generated
                                    overrides[field.key] = nil
                                }
                                .buttonStyle(.link)
                            }
                        }
                        let binding = Binding(get: { values[field.key] ?? field.text }, set: { value in
                            guard value != (values[field.key] ?? field.text) else { return }
                            values[field.key] = value
                            if value == field.text {
                                overrides[field.key] = entry.edits[field.key]
                            } else {
                                overrides[field.key] = value == field.generated ? nil : value
                            }
                        })
                        TextField(field.title, text: binding, axis: .vertical)
                            .lineLimit(field.key == "headline" ? 1...3 : 2...8)
                            .accessibilityLabel(field.title)
                    }
                }
                .padding(.vertical, 4)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save edits") { save() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560, height: 540)
        .onAppear { overrides = entry.edits }
    }

    private func save() {
        do {
            let db = try Schema.open(database)
            try db.transaction { try DiaryStore.saveEdits(db, entry: entry, edits: overrides) }
            didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Keeps its content at the top of the visible scroll area while the row it sits in scrolls past, then lets
/// it leave with the row's bottom edge, like a sticky date column.
private struct StickyInRow<Content: View>: View {
    let space: String
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(space))
            let shift = min(max(0, -frame.minY), max(0, frame.height - height))
            content
                .background {
                    GeometryReader { inner in
                        Color.clear
                            .onAppear { height = inner.size.height }
                            .onChange(of: inner.size.height) { _, value in height = value }
                    }
                }
                .offset(y: shift)
        }
    }
}
