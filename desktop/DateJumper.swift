import SwiftUI

/// The Timeline's quick date picker, opened from the date title: a month of weeks with your hours, where a day
/// opens the Day view and a week number opens the Week view. The month name switches to a grid of months, so going
/// back a quarter takes two clicks instead of ninety.
struct DateJumper: View {
    /// The day shown on the Timeline now (any day of the week in Week view).
    let selected: Date
    let weekMode: Bool
    let calendar: Calendar
    let openDay: (Date) -> Void
    let openWeek: (Date) -> Void

    @State private var month: Date
    @State private var pickingMonth = false
    /// Your time per day ("2026-12-14" → milliseconds) for the weeks on screen.
    @State private var daily: [String: Double] = [:]

    init(selected: Date, weekMode: Bool, calendar: Calendar,
         openDay: @escaping (Date) -> Void, openWeek: @escaping (Date) -> Void) {
        self.selected = selected
        self.weekMode = weekMode
        self.calendar = calendar
        self.openDay = openDay
        self.openWeek = openWeek
        _month = State(initialValue: calendar.dateInterval(of: .month, for: selected)?.start ?? selected)
    }

    private var today: Date { Date() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if pickingMonth {
                monthGrid
            } else {
                weekGrid
            }
            Divider()
            shortcuts
        }
        .padding(14)
        .frame(width: 318)
        // A solid card: the default glass popover let the Timeline's coloured blocks show through as blue smudges.
        .background(Theme.card)
        .presentationBackground(Theme.card)
        .task(id: monthKey) { await loadHours() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { pickingMonth.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Text(pickingMonth ? yearTitle : monthTitle)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.text)
                    Image(systemName: pickingMonth ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.secondary)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(Theme.block.opacity(pickingMonth ? 1 : 0), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(pickingMonth ? "Back to the weeks" : "Choose a month")
            Spacer(minLength: 0)
            Button(pickingMonth ? "Previous year" : "Previous month", systemImage: "chevron.left") {
                shift(pickingMonth ? -12 : -1)
            }
            .buttonStyle(CircleButtonStyle())
            Button(pickingMonth ? "Next year" : "Next month", systemImage: "chevron.right") {
                shift(pickingMonth ? 12 : 1)
            }
            .buttonStyle(CircleButtonStyle())
            .disabled(nextDisabled)
        }
    }

    private var monthTitle: String { month.formatted(zoned(.dateTime.month(.wide).year())) }
    private var yearTitle: String { month.formatted(zoned(.dateTime.year())) }

    private var nextDisabled: Bool {
        let unit: Calendar.Component = pickingMonth ? .year : .month
        return calendar.compare(month, to: today, toGranularity: unit) != .orderedAscending
    }

    private func shift(_ months: Int) {
        guard let moved = calendar.date(byAdding: .month, value: months, to: month) else { return }
        // Never page past this month.
        month = min(moved, calendar.dateInterval(of: .month, for: today)?.start ?? moved)
    }

    // MARK: Weeks

    /// The first day of every week that touches the month (Monday or Sunday, as set in macOS).
    private var weeks: [Date] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              var start = calendar.dateInterval(of: .weekOfYear, for: interval.start)?.start else { return [] }
        var result: [Date] = []
        while start < interval.end {
            result.append(start)
            guard let next = calendar.date(byAdding: .day, value: 7, to: start) else { break }
            start = next
        }
        return result
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private var weekGrid: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Text("Wk").frame(width: 34, alignment: .leading)
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).frame(maxWidth: .infinity)
                }
                Text("You").frame(width: 38, alignment: .trailing)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.secondary)
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
            ForEach(weeks, id: \.self) { start in
                weekRow(start)
            }
        }
    }

    private func weekRow(_ start: Date) -> some View {
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let isSelectedWeek = weekMode && calendar.isDate(start, equalTo: selected, toGranularity: .weekOfYear)
        let future = start > today
        let number = calendar.component(.weekOfYear, from: start)
        let hours = days.reduce(0.0) { $0 + (daily[key($1)] ?? 0) }
        return HStack(spacing: 0) {
            Button {
                openWeek(start)
            } label: {
                Text("\(number)")
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(isSelectedWeek ? Theme.card : Theme.secondary)
                    .frame(width: 26, height: 22)
                    .background(isSelectedWeek ? Theme.text : Theme.block, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(future)
            .frame(width: 34, alignment: .leading)
            .help("Open week \(number)")
            .accessibilityLabel("Week \(number)")
            .accessibilityHint("Opens the week view")
            ForEach(days, id: \.self) { day in
                dayCell(day)
            }
            Text(hours > 0 ? shortHours(hours) : "")
                .font(.caption2).monospacedDigit()
                .foregroundStyle(Theme.secondary)
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
        .background(isSelectedWeek ? Theme.block : Color.clear,
                    in: RoundedRectangle(cornerRadius: Theme.blockRadius, style: .continuous))
    }

    private func dayCell(_ day: Date) -> some View {
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let isSelected = !weekMode && calendar.isDate(day, inSameDayAs: selected)
        let isToday = calendar.isDate(day, inSameDayAs: today)
        let future = calendar.startOfDay(for: day) > today
        let worked = (daily[key(day)] ?? 0) > 0
        return Button {
            openDay(day)
        } label: {
            VStack(spacing: 2) {
                Text(day.formatted(zoned(.dateTime.day())))
                    .font(.callout.weight(isToday || isSelected ? .bold : .regular)).monospacedDigit()
                    .foregroundStyle(isSelected ? Theme.card
                                     : isToday ? Theme.accentText
                                     : inMonth ? Theme.text : Theme.secondary.opacity(0.7))
                Circle()
                    .fill(isSelected ? Theme.card : Theme.accent)
                    .frame(width: 4, height: 4)
                    .opacity(worked ? 1 : 0)
            }
            .frame(width: 30, height: 32)
            .background(isSelected ? Theme.text : Color.clear,
                        in: RoundedRectangle(cornerRadius: Theme.blockRadius, style: .continuous))
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverCellStyle())
        .disabled(future)
        .opacity(future ? 0.35 : 1)
        .accessibilityLabel(day.formatted(zoned(.dateTime.weekday(.wide).day().month(.wide))))
        .accessibilityHint("Opens the day")
    }

    // MARK: Months

    private var monthGrid: some View {
        let year = calendar.component(.year, from: month)
        let months = (1...12).compactMap { calendar.date(from: DateComponents(year: year, month: $0, day: 1)) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(months, id: \.self) { first in
                let current = calendar.isDate(first, equalTo: month, toGranularity: .month)
                let isThisMonth = calendar.isDate(first, equalTo: today, toGranularity: .month)
                Button {
                    month = first
                    withAnimation(.easeOut(duration: 0.15)) { pickingMonth = false }
                } label: {
                    Text(first.formatted(zoned(.dateTime.month(.abbreviated))))
                        .font(.callout.weight(current ? .bold : .medium))
                        .foregroundStyle(current ? Theme.card : isThisMonth ? Theme.accentText : Theme.text)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(current ? Theme.text : Theme.block,
                                    in: RoundedRectangle(cornerRadius: Theme.blockRadius, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(first > today)
                .opacity(first > today ? 0.35 : 1)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        HStack(spacing: 6) {
            Button("Today") { openDay(today) }
            Button("This week") { openWeek(today) }
            Button("Last week") {
                openWeek(calendar.date(byAdding: .day, value: -7, to: today) ?? today)
            }
        }
        .buttonStyle(PillButtonStyle())
    }

    // MARK: Data

    private func zoned(_ style: Date.FormatStyle) -> Date.FormatStyle {
        var style = style
        style.timeZone = calendar.timeZone
        return style
    }

    private func key(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1, parts.month ?? 1, parts.day ?? 1)
    }

    private var monthKey: String { key(month) }

    private func shortHours(_ millis: Double) -> String {
        let hours = millis / 3_600_000
        return hours < 1 ? "\(Int((millis / 60_000).rounded()))m" : "\(Int(hours.rounded()))h"
    }

    /// Your hours for the weeks on screen, from the same snapshot as the stat row. Dots simply stay hidden if it fails.
    private func loadHours() async {
        struct Totals: Decodable { let dailyHumanMillis: [String: Double] }
        guard let first = weeks.first, let last = weeks.last,
              let end = calendar.date(byAdding: .day, value: 7, to: last) else { return }
        let data = try? await Ledger.run(["snapshot", "--with-human-time", "--start", key(first), "--end", key(end)])
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard !Task.isCancelled, let totals = data.flatMap({ try? decoder.decode(Totals.self, from: $0) }) else { return }
        daily = totals.dailyHumanMillis
    }
}

/// A light grey fill under a day while the pointer is on it.
private struct HoverCellStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(hovered ? Theme.blockHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: Theme.blockRadius, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .onHover { hovered = $0 }
    }
}

/// The week of the day shown, under the Day view's title (starting on the first weekday set in macOS): one click to any
/// day of that week.
struct WeekStrip: View {
    let selected: Date
    let calendar: Calendar
    let open: (Date) -> Void

    var body: some View {
        let start = calendar.dateInterval(of: .weekOfYear, for: selected)?.start ?? selected
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                let isSelected = calendar.isDate(day, inSameDayAs: selected)
                let isToday = calendar.isDateInToday(day)
                let future = calendar.startOfDay(for: day) > Date()
                Button {
                    open(day)
                } label: {
                    HStack(spacing: 4) {
                        Text(day.formatted(zoned(.dateTime.weekday(.abbreviated))))
                            .foregroundStyle(isSelected ? Theme.card.opacity(0.8) : Theme.secondary)
                        Text(day.formatted(zoned(.dateTime.day()))).monospacedDigit()
                            .fontWeight(.semibold)
                            .foregroundStyle(isSelected ? Theme.card : isToday ? Theme.accentText : Theme.text)
                    }
                    .font(.callout)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(isSelected ? Theme.text : Theme.block, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(future)
                .opacity(future ? 0.4 : 1)
                .accessibilityLabel(day.formatted(zoned(.dateTime.weekday(.wide).day().month(.wide))))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func zoned(_ style: Date.FormatStyle) -> Date.FormatStyle {
        var style = style
        style.timeZone = calendar.timeZone
        return style
    }
}
