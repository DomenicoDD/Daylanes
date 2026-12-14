import SwiftUI

/// The centred search field in the dark toolbar. ⌘K focuses it; it filters the lists on the current page.
struct SearchPill: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.callout).foregroundStyle(Color.white.opacity(0.5))
                .accessibilityHidden(true)
            TextField("Search", text: $text, prompt: Text("Search activity, folders or branches…").foregroundStyle(Color.white.opacity(0.62)))
                .textFieldStyle(.plain)
                .foregroundStyle(Color.white)
                .focused(focused)
                .focusEffectDisabled()
            if text.isEmpty {
                Text("⌘K").font(.caption.weight(.medium)).foregroundStyle(Color.white.opacity(0.62))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            } else {
                Button("Clear search", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color.white.opacity(0.5))
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(minWidth: 280, idealWidth: 400, maxWidth: 420)
        .frame(height: 28)
        .modifier(LegacyCapsule(fill: Theme.chromeField))
        .background {
            Button("Search") { focused.wrappedValue = true }
                .keyboardShortcut("k", modifiers: .command)
                .hidden()
        }
    }
}

/// The dark capsule behind toolbar controls (the system glass is hidden, see the toolbar).
struct LegacyCapsule: ViewModifier {
    var fill: Color = Theme.sidebarSelected

    func body(content: Content) -> some View {
        content.background(fill, in: Capsule())
    }
}

/// Leaves the page title to the card instead of repeating it in the toolbar, where macOS 15 allows it.
struct HiddenWindowTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbar(removing: .title)
        } else {
            content
        }
    }
}

/// What the right-hand panel shows on the Timeline: the block the person clicked.
@MainActor
final class Inspector: ObservableObject {
    @Published private(set) var id: String?
    @Published private(set) var title = ""
    @Published private(set) var content: AnyView?

    func show(id: String, title: String, _ content: AnyView) {
        self.id = id
        self.title = title
        self.content = content
    }

    func close() {
        id = nil
        content = nil
    }
}

/// The inspector card beside the day calendar, like the block panel in the Figma Day view.
struct InspectorPanel: View {
    @ObservedObject var inspector: Inspector

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Block").font(.caption.weight(.medium)).foregroundStyle(Theme.secondary)
                Spacer()
                Button("Close", systemImage: "xmark") { inspector.close() }
                    .buttonStyle(CircleButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
            .padding([.horizontal, .top], 18)
            ScrollView {
                inspector.content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(inspector.id)
            }
            .scrollIndicators(.never)
        }
    }
}
