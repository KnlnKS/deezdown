import DeezDownKit
import SwiftUI

enum SidebarSection: String {
    case home, favorites, charts, downloads
    /// Not listed in the sidebar: typing in the toolbar's search field leads here.
    case search
}

/// Owns what the detail column shows, so the sidebar, the search field and a context menu
/// (which can't hold a NavigationLink) all move it the same way.
@Observable
final class Navigator {
    enum Panel { case queue, lyrics }

    private(set) var section: SidebarSection? = .home
    private(set) var query = ""
    var path = NavigationPath()
    /// What the pane over the trailing edge of the page shows, if anything.
    var panel: Panel?
    /// Whether the current track has the whole window.
    var showsNowPlaying = false
    /// Counts moves to another page, which take the keyboard back from the search field.
    private(set) var arrivals = 0
    @ObservationIgnored private var previews: [Route: PagePreview] = [:]
    /// Where the search set out from, for Back to return to.
    @ObservationIgnored private var beforeSearch: (section: SidebarSection?, path: NavigationPath) = (.home, NavigationPath())

    var canGoBack: Bool { !path.isEmpty || section == .search }
    var hasOverlay: Bool { showsNowPlaying || panel != nil }

    func show(_ section: SidebarSection?) {
        self.section = section
        query = ""
        path = NavigationPath()
        previews.removeAll()
        arrive()
    }

    /// Anywhere the page goes, it's what should be seen.
    private func arrive() {
        arrivals += 1
        showsNowPlaying = false
    }

    /// Typing from anywhere, even a page opened from the results, shows the results.
    func search(_ text: String) {
        query = text
        guard !text.isEmpty else { return }
        // Only real changes, so a keystroke redraws the results rather than the whole window.
        if section != .search {
            beforeSearch = (section, path)
            section = .search
        }
        if !path.isEmpty { path = NavigationPath() }
    }

    func open(_ route: Route, preview: PagePreview? = nil) {
        if let preview { previews[route] = preview }
        path.append(route)
        arrive()
    }

    func preview(of route: Route) -> PagePreview? { previews[route] }

    /// Up a page, or out of the results to wherever the search set out from.
    func back() {
        if !path.isEmpty {
            path.removeLast()
            arrive()
        } else if section == .search {
            let origin = beforeSearch
            show(origin.section)
            path = origin.path
        }
    }

    func toggle(_ panel: Panel) { self.panel = self.panel == panel ? nil : panel }

    /// Closes what's over the page, the now-playing view before the panel; false if there was
    /// nothing to close.
    func dismiss() -> Bool {
        guard hasOverlay else { return false }
        if showsNowPlaying { showsNowPlaying = false } else { panel = nil }
        return true
    }
}

extension EnvironmentValues {
    /// What the screen underneath is already showing.
    @Entry var currentRoute: Route?
}

/// What a link to a page knows of it already: enough to head the page while the rest loads.
struct PagePreview {
    var picture: Artwork
    var kind: String
    var title: String
    var subtitle: String
}

extension PagePreview {
    init(albumOf track: TrackSummary) {
        self.init(picture: track.cover, kind: "Album", title: track.album, subtitle: track.artist)
    }
}

enum Route: Hashable {
    case album(String)
    case artist(String)
    case playlist(String)

    var link: DeezerLink {
        switch self {
        case .album(let id): .album(id)
        case .artist(let id): .artist(id, tab: .all)
        case .playlist(let id): .playlist(id)
        }
    }
}
