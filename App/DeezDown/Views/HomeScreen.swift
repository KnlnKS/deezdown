import DeezDownKit
import SwiftUI

struct HomeScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Fetched(Resource(key: "home") { try await $0.home() }, refreshable: true) { feed in
            ScreenScroll {
                SectionHeader("Welcome back\(model.user.map { ", \($0.name)" } ?? "")", isPageTitle: true)
                CardShelf("Last Streamed by You", items: feed.history) { MediaCard($0) }
                CardShelf("Your Playlists", items: feed.playlists) { MediaCard($0) }
                CardShelf("Artists You Follow", items: feed.artists) { MediaCard($0) }
                CardShelf("Most Streamed Albums", items: feed.topAlbums) { MediaCard($0) }
                CardShelf("Popular Playlists", items: feed.topPlaylists) { MediaCard($0, subtitle: $0.owner) }
            }
        }
    }
}
