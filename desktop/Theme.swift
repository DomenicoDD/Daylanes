import AppKit
import SwiftUI

/// Colours, radii and small building blocks for the Daylanes look: a slate window chrome and sidebar, the page on a
/// rounded white card, neutral grey blocks with a project dot, and one green accent. Everything follows the system
/// light or dark setting except the chrome, which stays dark.
enum Theme {
    /// Builds a colour that switches with the window's appearance.
    private static func dynamic(light: UInt32, dark: UInt32, alpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: alpha)
        })
    }

    // Surfaces
    static let chrome = Color(nsColor: NSColor(hex: 0x15181E))
    static let sidebarSelected = Color(nsColor: NSColor(hex: 0x262B35))
    static let chromeField = Color(nsColor: NSColor(hex: 0x232731))
    static let card = dynamic(light: 0xFFFFFF, dark: 0x1F2229)
    static let block = dynamic(light: 0xF2F4F7, dark: 0x2A2A2E)
    static let blockHover = dynamic(light: 0xE9ECF1, dark: 0x333338)
    static let hairline = dynamic(light: 0x000000, dark: 0xFFFFFF, alpha: 0.07)

    // Text
    static let text = dynamic(light: 0x111418, dark: 0xF2F2F3)
    static let secondary = dynamic(light: 0x667085, dark: 0x8E8E93)

    /// The Daylanes green: selection, the current-time line, links.
    static let accent = Color(nsColor: NSColor(hex: 0x059669))
    /// The accent as text, dark enough to read on the white card.
    static let accentText = dynamic(light: 0x047857, dark: 0x34D399)
    static let recording = Color(nsColor: NSColor(hex: 0xFF453A))

    static let cardRadius: CGFloat = 16
    static let blockRadius: CGFloat = 8
    static let cardInset: CGFloat = 8

    enum Tint: CaseIterable {
        case blue, green, purple, amber, red, neutral

        var fill: Color {
            switch self {
            case .blue: Theme.dynamic(light: 0xE3ECFD, dark: 0x1E2A44)
            case .green: Theme.dynamic(light: 0xE2F3E8, dark: 0x1C3326)
            case .purple: Theme.dynamic(light: 0xEEE7FB, dark: 0x2D2442)
            case .amber: Theme.dynamic(light: 0xFCF0D9, dark: 0x3A2E17)
            case .red: Theme.dynamic(light: 0xFDE5E1, dark: 0x43211E)
            case .neutral: Theme.block
            }
        }

        var ink: Color {
            switch self {
            case .blue: Theme.dynamic(light: 0x2F5BD3, dark: 0x8FB0FF)
            case .green: Theme.dynamic(light: 0x23794A, dark: 0x7FD3A0)
            case .purple: Theme.dynamic(light: 0x6A3FC8, dark: 0xC4AAFF)
            case .amber: Theme.dynamic(light: 0x9A6400, dark: 0xF2C46B)
            case .red: Theme.dynamic(light: 0xC2311F, dark: 0xFF9C8F)
            case .neutral: Theme.dynamic(light: 0x3C3C43, dark: 0xD1D1D6)
            }
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// A floating card on the dark chrome: the page itself, or the inspector beside it.
struct CardSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

/// A soft grey panel inside a card, such as a stat or the summary sentence.
struct BlockSurface: ViewModifier {
    var radius: CGFloat = 12
    func body(content: Content) -> some View {
        content.background(Theme.block, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    func cardSurface() -> some View { modifier(CardSurface()) }
    func blockSurface(radius: CGFloat = 12) -> some View { modifier(BlockSurface(radius: radius)) }
}

/// A small pastel tag, such as a project name or "Unassigned".
struct Chip: View {
    let text: String
    var tint: Theme.Tint = .neutral
    var dot: Color?

    var body: some View {
        HStack(spacing: 4) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(text).lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(tint.ink)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(tint.fill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// Rounded grey pill used for page actions ("This week", "Rules", "Today").
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled

    init(prominent: Bool = false) {
        self.prominent = prominent
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            // The prominent pill is the text colour filled in, so its label takes the card colour (light on dark).
            .foregroundStyle(prominent ? Theme.card : Theme.text)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(prominent ? Theme.text : Theme.block, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : (enabled ? 1 : 0.45))
            .contentShape(Capsule())
    }
}

/// Round icon button, used for previous/next and export.
struct CircleButtonStyle: ButtonStyle {
    var dark = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.callout.weight(.semibold))
            .foregroundStyle(dark ? Color.white.opacity(0.95) : Theme.text)
            .frame(width: 26, height: 26)
            .background(dark ? Theme.sidebarSelected : Theme.block, in: Circle())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Circle())
    }
}

/// Big bold page title with a grey subtitle, and the page's actions on the right.
struct PageHeader<Actions: View>: View {
    let title: String
    let subtitle: String
    /// Drawn before the title, such as a client's icon.
    var icon: AnyView?
    var openProjectSettings: (() -> Void)? = nil
    @ViewBuilder var actions: Actions
    @State private var titleHovered = false
    @FocusState private var settingsFocused: Bool

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    if let icon { icon }
                    Text(title).font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.text)
                        .accessibilityAddTraits(.isHeader)
                    if let openProjectSettings {
                        Button("Project settings", systemImage: "pencil", action: openProjectSettings)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Open project settings")
                            .focused($settingsFocused)
                            .opacity(titleHovered || settingsFocused ? 1 : 0)
                            .allowsHitTesting(titleHovered || settingsFocused)
                    }
                }
                .onHover { titleHovered = $0 }
                if !subtitle.isEmpty {
                    Text(subtitle).font(.callout).foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 16)
            HStack(spacing: 6) { actions }
                .padding(.top, 4)
        }
    }
}

/// Lays out children left to right and wraps onto new lines, aligned on their first baseline.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let added = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += added
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

/// A row of small labelled numbers divided by hairlines, such as the totals beside the Timeline's date.
struct StatRow: View {
    struct Item: Identifiable {
        let label: String
        let value: String
        var highlighted = false
        /// Shown on hover, such as how a total was put together.
        var help: String? = nil
        var id: String { label }
    }

    let items: [Item]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(items)
            // Keep the third figure (the billable amount, which can list two currencies) before dropping to two.
            row(Array(items.prefix(3)))
            row(Array(items.prefix(2)))
            EmptyView()
        }
    }

    private func row(_ items: [Item]) -> some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.label).font(.caption).foregroundStyle(Theme.secondary)
                    Text(item.value).font(.system(size: 16, weight: .bold)).monospacedDigit()
                        .foregroundStyle(item.highlighted ? Theme.accentText : Theme.text)
                }
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 16)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.hairline).frame(width: 1) }
                .accessibilityElement(children: .combine)
                .help(item.help ?? "")
            }
        }
    }
}

/// Section title inside a card, with an optional grey note on the right.
struct SectionTitle: View {
    let title: String
    var note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let note { Text(note).font(.caption).foregroundStyle(Theme.secondary) }
        }
    }
}

extension Theme.Tint {
    /// A stable pastel for a project, so the same project always gets the same chip.
    static func forProject(_ name: String) -> Theme.Tint {
        let palette: [Theme.Tint] = [.blue, .amber, .purple, .green, .red]
        let hash = name.unicodeScalars.reduce(5381) { ($0 << 5) &+ $0 &+ Int($1.value) }
        return palette[abs(hash) % palette.count]
    }
}
