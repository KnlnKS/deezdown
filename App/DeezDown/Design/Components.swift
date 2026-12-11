import DeezDownKit
import SwiftUI

/// Sits on the artwork, so it needs its own ground to stay legible over any cover. Only the
/// card's main action is tinted, so the two don't compete.
struct CardLabelStyle: LabelStyle {
    var isPrimary = false

    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .glassEffect(.regular.tint(isPrimary ? Color.brand : Color.black.opacity(0.35)).interactive(), in: .circle)
        }
        .labelStyle(.iconOnly)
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
    @Environment(\.playContext) private var context
    var subject: Subject
    /// Off where playing afresh would throw away the queue the track is already in.
    var playsNow = true

    var body: some View {
        if playsNow { Button("Play") { play(.now) } }
        Button("Play Next") { play(.next) }
        Button("Add to Queue") { play(.last) }
        Divider()
        Button("Download") { Task { await model.enqueue(links) } }
        if case .tracks(let tracks) = subject, tracks.count == 1 {
            Divider()
            destination("Go to Artist", .artist(tracks[0].artistID))
            destination("Go to Album", .album(tracks[0].albumID), preview: PagePreview(albumOf: tracks[0]))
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
        case .tracks(let tracks) where placement == .now: model.player.play(tracks, within: context)
        case .tracks(let tracks): model.player.place(tracks, placement)
        case .page(let route): Task { await model.play(route, placement) }
        }
    }

    /// The page the row is already sitting on isn't offered as somewhere to go.
    @ViewBuilder
    private func destination(_ title: String, _ route: Route, preview: PagePreview? = nil) -> some View {
        if route != currentRoute, let navigator {
            Button(title) { navigator.open(route, preview: preview) }
        }
    }
}

extension View {
    func mediaContextMenu(_ subject: MediaMenu.Subject, playsNow: Bool = true) -> some View {
        contextMenu { MediaMenu(subject: subject, playsNow: playsNow) }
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
    /// Heads the whole page, for one with no artwork to do it.
    var isPageTitle: Bool
    @ViewBuilder var trailing: () -> Trailing

    init(
        _ title: String, subtitle: String? = nil, isPageTitle: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.isPageTitle = isPageTitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(isPageTitle ? .system(size: 30, weight: .heavy) : .title3.weight(.semibold))
                    .fontWidth(isPageTitle ? .condensed : .standard)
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

/// A card is a link to whatever it shows, and what it shows heads the page until the page
/// arrives. It goes through the navigator, as every move to another page does, so the search
/// field hears of it and lets go of the keyboard.
struct MediaCard: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var preview: PagePreview
    var route: Route

    @State private var hovering = false

    var body: some View {
        Button { navigator.open(route, preview: preview) } label: { card }
            .buttonStyle(.plain)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                FillingArtworkView(picture: preview.picture)
                    .overlay(alignment: .topTrailing) {
                        if model.downloaded[route.link] != nil {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.white, Color.success)
                                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                                .padding(8)
                                .accessibilityLabel("Downloaded")
                        }
                    }
                // Made only while hovered: a grid's worth of glass kept hidden would weigh on every
                // layout pass, a live resize included.
                if hovering {
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            Button("Play", systemImage: "play.fill", action: play)
                                .labelStyle(CardLabelStyle(isPrimary: true))
                                .help("Play")
                            DownloadButton(link: route.link, variant: .none).labelStyle(CardLabelStyle())
                        }
                        .pressable()
                    }
                    .padding(10)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.94, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(preview.title).font(.subheadline.weight(.medium)).lineLimit(1)
                if !preview.subtitle.isEmpty {
                    Text(preview.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(Motion.reveal(hovering), value: hovering)
        .mediaContextMenu(.page(route))
        .accessibilityAction(named: "Play", play)
        .accessibilityAction(named: "Download") { model.download(route.link) }
    }

    private func play() { Task { await model.play(route, .now) } }
}

extension MediaCard {
    init(_ album: AlbumSummary, subtitle: String? = nil) {
        preview = PagePreview(
            picture: album.cover, kind: album.recordType.displayName, title: album.title, subtitle: subtitle ?? album.artist
        )
        route = .album(album.id)
    }

    init(_ artist: ArtistSummary) {
        preview = PagePreview(
            picture: artist.picture, kind: "Artist", title: artist.name, subtitle: "\(artist.fans.formatted()) fans"
        )
        route = .artist(artist.id)
    }

    init(_ top: TopResult) {
        switch top {
        case .artist(let artist): self.init(artist)
        case .album(let album): self.init(album)
        case .playlist(let playlist): self.init(playlist)
        }
    }

    init(_ playlist: PlaylistSummary, title: String? = nil, subtitle: String? = nil) {
        preview = PagePreview(
            picture: playlist.picture, kind: "Playlist", title: title ?? playlist.title,
            subtitle: subtitle ?? playlist.trackCount.tracksLabel
        )
        route = .playlist(playlist.id)
    }
}

/// Reads the toast itself, so one coming and going redraws only this.
struct ToastView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // The animation sits outside the condition so the toast's arrival and exit animate too.
        ZStack {
            if let toast = model.toasts.current {
                HStack(spacing: 12) {
                    Label(toast.message, systemImage: symbol(toast.kind)).foregroundStyle(tint(toast.kind))
                    if let action = toast.action {
                        Button(action.title) {
                            action.perform()
                            model.toasts.dismiss()
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(.brand)
                    }
                    if toast.kind == .failure {
                        Button("Dismiss", systemImage: "xmark", action: model.toasts.dismiss)
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 22)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.standard, value: model.toasts.current?.id)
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

    /// As a player counts it: 1:02:03, where a duration rounds off to the minute.
    var timecode: String {
        self < 3600 ? formattedDuration : String(format: "%d:%02d:%02d", self / 3600, self / 60 % 60, self % 60)
    }

    var tracksLabel: String { "\(self) track\(self == 1 ? "" : "s")" }
}

extension View {
    /// Deezer puts a pill next to each section heading; this is the Mac-weight version.
    func pill() -> some View {
        buttonStyle(.bordered).controlSize(.small).buttonBorderShape(.capsule)
    }
}

/// The top of an album, artist or playlist page: its artwork, what it is, and ways to play and
/// download it.
struct DetailHeader<Details: View, Download: View>: View {
    @Environment(AppModel.self) private var model
    var tracks: [TrackSummary]
    var picture: Artwork
    var kind: String
    var title: String
    var explicit = false
    @ViewBuilder var details: () -> Details
    @ViewBuilder var download: () -> Download

    var body: some View {
        HStack(alignment: .bottom, spacing: 20) {
            ArtworkView(picture: picture, side: Metrics.headerArtwork, corner: Metrics.cardCorner)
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
                    download()
                }
                .controlSize(.large)
                .fixedSize()
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
    }
}

extension DetailHeader where Details == Text {
    /// The header as the link that led to the page described it, standing in until the page
    /// itself arrives. Put in the page's own container, nothing moves when it does.
    init(_ preview: PagePreview, @ViewBuilder download: @escaping () -> Download) {
        self.init(
            tracks: [], picture: preview.picture, kind: preview.kind, title: preview.title,
            details: { Text(preview.subtitle) }, download: download
        )
    }
}

extension View {
    /// Names the page in the toolbar once its own heading has scrolled out of sight.
    func scrolledTitle(_ title: String) -> some View {
        modifier(ScrolledTitle(title: title))
    }
}

private struct ScrolledTitle: ViewModifier {
    var title: String
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) {
                $0.contentOffset.y + $0.contentInsets.top > Metrics.headerArtwork
            } action: {
                isScrolled = $1
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                        .opacity(isScrolled ? 1 : 0)
                        .animation(Motion.quick, value: isScrolled)
                }
                // Glass of its own would sit there empty until the page scrolls.
                .sharedBackgroundVisibility(.hidden)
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
                        .font(.callout.weight(.medium))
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
        .animation(Motion.quick, value: selection)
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
