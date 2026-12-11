import SwiftUI

/// The queue or the lyrics, in a pane of glass floating over the trailing edge of the page, as
/// Music's are. It floats rather than taking a column, so opening it moves the pane alone and
/// never lays the page out again. Reading the panel here alone means opening it redraws nothing else.
struct SidePanel: View {
    static let width: CGFloat = 320
    static let inset: CGFloat = 10
    /// How much of the page the panel covers, inset included.
    static let footprint = width + inset

    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The animation sits outside the condition so the panel's arrival and exit animate too.
        ZStack {
            if let panel = navigator.panel {
                Group {
                    switch panel {
                    case .queue: QueuePanel()
                    case .lyrics: LyricsPanel()
                    }
                }
                .frame(width: Self.width)
                .frame(maxHeight: .infinity, alignment: .top)
                .glassEffect(.regular, in: .rect(cornerRadius: 22))
                .padding(Self.inset)
                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(Motion.standard, value: navigator.panel == nil)
    }
}

/// A panel's name over its contents, with whatever acts on them and the way out.
struct PanelHeader<Actions: View>: View {
    @Environment(Navigator.self) private var navigator
    var title: String
    @ViewBuilder var actions: () -> Actions

    init(_ title: String, @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }) {
        self.title = title
        self.actions = actions
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title).font(.title3.weight(.bold))
            Spacer()
            actions()
            Button("Close", systemImage: "xmark") { navigator.panel = nil }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .help("Close")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }
}

/// Keeps what's on the page out from under the panel, so nothing there hides behind it or
/// answers the pointer through it. Scroll views still span the page, so the toolbar's edge effect
/// runs on over the panel; only what they scroll stops short, a list's rows by their insets, which
/// also line them up with the gutter every scrolling screen uses. What stays put, such as the player, stops short itself. The page
/// moves in one step rather than following the panel, so opening it lays the page out once rather
/// than every frame.
struct PanelClearance: ViewModifier {
    enum Scope { case scrollContent, listRow, fixed }

    @Environment(Navigator.self) private var navigator
    var scope: Scope

    func body(content: Content) -> some View {
        let clearance = navigator.panel == nil ? 0 : SidePanel.footprint
        switch scope {
        case .scrollContent: content.contentMargins(.trailing, clearance)
        case .listRow:
            content
                .listRowInsets(EdgeInsets(top: 0, leading: Metrics.listGutter, bottom: 0, trailing: Metrics.listGutter + clearance))
                .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
        case .fixed: content.safeAreaPadding(.trailing, clearance)
        }
    }
}

extension View {
    func clearsPanel(_ scope: PanelClearance.Scope) -> some View {
        modifier(PanelClearance(scope: scope))
    }
}

/// Esc closes what's over the page. A focused list takes Esc before a cancel button can, and
/// with nothing focused no key press reaches a view, so both listen.
struct EscapeCloses: ViewModifier {
    var navigator: Navigator

    func body(content: Content) -> some View {
        content
            .onKeyPress(.escape) { dismiss() ? .handled : .ignored }
            .background {
                if navigator.hasOverlay {
                    Button("Close") { _ = dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .hidden()
                }
            }
    }

    private func dismiss() -> Bool { Motion.instantly(navigator.dismiss) }
}
