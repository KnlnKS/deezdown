import DeezDownKit
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator

    var body: some View {
        List(selection: Binding(get: { navigator.section }, set: navigator.show)) {
            Section {
                row(.home, symbol: "house")
                row(.favorites, symbol: "heart")
                row(.charts, symbol: "chart.bar")
            }
            Section {
                row(.downloads, symbol: "arrow.down.circle", badge: model.summary.active)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { account }
    }

    /// The tag goes on last: a modifier after it hides it from the list's selection.
    private func row(_ section: SidebarSection, symbol: String, badge: Int = 0) -> some View {
        Label(section.rawValue.capitalized, systemImage: symbol)
            .badge(badge)
            .tag(section)
    }

    /// Who's signed in, as Music shows it; the account itself is managed in Settings.
    @ViewBuilder
    private var account: some View {
        if let user = model.user {
            HStack(spacing: 8) {
                ArtworkView(picture: Artwork(md5: user.pictureMD5, kind: .user), side: 24)
                Text(user.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
    }
}
