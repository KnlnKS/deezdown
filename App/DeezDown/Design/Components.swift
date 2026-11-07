import DeezDownKit
import SwiftUI

/// Sits on the artwork, so it needs its own ground to stay legible over any cover.
struct CardButton: View {
    var title: String
    var symbol: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .glassEffect(.regular.tint(.brand).interactive(), in: .circle)
        }
        .pressable()
        .help(title)
        .accessibilityLabel(title)
    }
}

struct CopyLinkButton: View {
    var url: URL

    var body: some View {
        Button("Copy Deezer Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
        }
    }
}

/// What every menu on music offers. Tracks are played as they are; a page, once its tracks are in.
struct MediaMenu: View {
    enum Subject {
        case tracks([TrackSummary])
        case page(Route)

        static func track(_ track: TrackSummary) -> Self { .tracks([track]) }
    }

    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator: Navigator?
    @Environment(\.currentRoute) private var currentRoute
    var subject: Subject

    var body: some View {
        if case .page = subject { Button("Play") { play(.now) } }
        Button("Play Next") { play(.next) }
        Button("Add to Queue") { play(.last) }
        Divider()
        Button("Download") { Task { await model.enqueue(links) } }
        if case .tracks(let tracks) = subject, tracks.count == 1 {
            Divider()
            destination("Go to Artist", .artist(tracks[0].artistID))
            destination("Go to Album", .album(tracks[0].albumID))
        }
        if links.count == 1, let url = links[0].webURL {
            Divider()
            CopyLinkButton(url: url)
            Button("Open in Deezer") { NSWorkspace.shared.open(url) }
        }
    }

    private var links: [DeezerLink] {
        switch subject {
        case .tracks(let tracks): tracks.map(\.link)
        case .page(let route): [route.link]
        }
    }

    private func play(_ placement: PlayQueue.Placement) {
        switch subject {
        case .tracks(let tracks): model.player.place(tracks, placement)
        case .page(let route): Task { await model.play(route, placement) }
        }
    }

    /// The page the row is already sitting on isn't offered as somewhere to go.
    @ViewBuilder
    private func destination(_ title: String, _ route: Route) -> some View {
        if route != currentRoute, let navigator {
            Button(title) { navigator.open(route) }
        }
    }
}

extension View {
    func mediaContextMenu(_ subject: MediaMenu.Subject) -> some View {
        contextMenu { MediaMenu(subject: subject) }
    }
}

struct ExplicitBadge: View {
    var body: some View {
        Text("E")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.background)
            .frame(width: 13, height: 13)
            .background(Color.secondary, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .accessibilityLabel("Explicit")
    }
}

struct SectionHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .tracking(-0.2)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            trailing()
        }
    }
}

/// A card is a link to whatever it shows, so it carries its own navigation rather than
/// making every grid wrap it.
struct MediaCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var picture: Artwork
    var title: String
    var subtitle: String
    var route: Route

    @State private var hovering = false

    var body: some View {
        NavigationLink(value: route) { card }
            .buttonStyle(.plain)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                FillingArtworkView(picture: picture)
                // Made only while hovered: a grid's worth of glass kept hidden would weigh on every
                // layout pass, a live resize included.
                if hovering {
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            CardButton(title: "Play", symbol: "play.fill", action: play)
                            CardButton(title: "Download", symbol: "arrow.down", action: download)
                        }
                    }
                    .padding(10)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(Motion.momentum, value: hovering)
        .mediaContextMenu(.page(route))
        .accessibilityAction(named: "Play", play)
        .accessibilityAction(named: "Download", download)
    }

    private func play() { Task { await model.play(route, .now) } }
    private func download() { Task { await model.enqueue([route.link]) } }
}

extension MediaCard {
    init(_ album: AlbumSummary, subtitle: String? = nil) {
        self.init(
            picture: album.cover, title: album.title,
            subtitle: subtitle ?? album.artist, route: .album(album.id)
        )
    }

    init(_ artist: ArtistSummary) {
        self.init(
            picture: artist.picture, title: artist.name,
            subtitle: "\(artist.fans.formatted()) fans", route: .artist(artist.id)
        )
    }

    init(_ playlist: PlaylistSummary, title: String? = nil, subtitle: String? = nil) {
        self.init(
            picture: playlist.picture, title: title ?? playlist.title,
            subtitle: subtitle ?? playlist.trackCount.tracksLabel, route: .playlist(playlist.id)
        )
    }
}

/// Reads the toast itself, so one coming and going redraws only this.
struct ToastView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // The animation sits outside the condition so the toast's arrival and exit animate too.
        ZStack {
            if let toast = model.toasts.current {
                Label(toast.message, systemImage: symbol(toast.kind))
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .foregroundStyle(tint(toast.kind))
                    .glassEffect(.regular, in: .capsule)
                    .padding(.bottom, 22)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.momentum, value: model.toasts.current?.id)
    }

    private func symbol(_ kind: Toast.Kind) -> String {
        switch kind {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .failure: "exclamationmark.triangle.fill"
        }
    }

    private func tint(_ kind: Toast.Kind) -> Color {
        switch kind {
        case .info: .primary
        case .success: .success
        case .failure: .failure
        }
    }
}

extension Int {
    var formattedDuration: String {
        let minutes = self / 60
        let seconds = self % 60
        if minutes >= 60 {
            return "\(minutes / 60)h \(minutes % 60)m"
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    var tracksLabel: String { "\(self) track\(self == 1 ? "" : "s")" }
}

/// Deezer puts a pill next to each section heading; this is the Mac-weight version.
struct PillButton: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .buttonBorderShape(.capsule)
    }
}

/// The top of an album, artist or playlist page: its artwork, what it is, and ways to play and
/// download it.
struct DetailHeader<Details: View>: View {
    @Environment(AppModel.self) private var model
    var tracks: [TrackSummary]
    var picture: Artwork
    var kind: String
    var title: String
    var explicit = false
    var link: DeezerLink
    var download: String
    @ViewBuilder var details: () -> Details

    var body: some View {
        HStack(alignment: .bottom, spacing: 20) {
            ArtworkView(picture: picture, side: 190, corner: Metrics.cardCorner)
                .shadow(color: .black.opacity(0.28), radius: 22, y: 10)

            VStack(alignment: .leading, spacing: 10) {
                Text(kind.uppercased())
                    .font(.caption2.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(.brand)

                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    // Deezer sets release and artist names in a heavy condensed grotesque; SF's
                    // condensed width is the native equivalent and keeps long titles on one line.
                    Text(title)
                        .font(.system(size: 40, weight: .heavy))
                        .fontWidth(.condensed)
                        .tracking(-0.5)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .fixedSize(horizontal: false, vertical: true)
                    if explicit { ExplicitBadge() }
                }

                details()
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Play", systemImage: "play.fill") { model.player.place(tracks, .now) }
                        .buttonStyle(.borderedProminent)
                        .disabled(tracks.isEmpty)
                    Button(download, systemImage: "arrow.down.circle") { Task { await model.enqueue([link]) } }
                }
                .controlSize(.large)
                .fixedSize()
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Underlined tabs, the way Deezer separates an artist's discography sections.
struct UnderlineTabs<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [(value: Value, title: String)]

    @Namespace private var underline

    var body: some View {
        HStack(spacing: 22) {
            ForEach(options, id: \.value) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.title)
                        .font(.callout.weight(selection == option.value ? .semibold : .regular))
                        .foregroundStyle(selection == option.value ? .primary : .secondary)
                        .padding(.bottom, 8)
                        // Overlaying keeps the rule exactly as wide as its label.
                        .overlay(alignment: .bottom) {
                            if selection == option.value {
                                Capsule()
                                    .fill(Color.brand)
                                    .frame(height: 2)
                                    .matchedGeometryEffect(id: "underline", in: underline)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .animation(Motion.standard, value: selection)
    }
}

/// Tabs pinned to the top of a page, over whatever the chosen tab shows.
struct TabbedPage<Value: Hashable, Content: View>: View {
    @Binding var selection: Value
    var options: [(value: Value, title: String)]
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            UnderlineTabs(selection: $selection, options: options)
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, 16)
                .padding(.bottom, 8)
            Divider()
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}

extension View {
    /// A page, or a placeholder standing in for one, that doesn't scroll. The toolbar puts up its
    /// own background unless a scroll view sits right under it, so this drops it to match the
    /// pages that scroll; and as only scroll content is margined clear of the side panel, this
    /// keeps clear of it itself.
    func stillPage() -> some View {
        toolbarBackgroundVisibility(.hidden, for: .windowToolbar).clearsPanel(.fixed)
    }

    func raisedCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.cardCorner, style: .continuous)
        return background(Color.raised, in: shape).overlay { shape.strokeBorder(Color.primary.opacity(0.06)) }
    }
}
