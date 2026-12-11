import DeezDownKit
import SwiftUI

struct ChartsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var filter = ""

    var body: some View {
        Fetched(Resource(key: "charts") { try await $0.chartCountries() }, refreshable: true) { playlists in
            let charts = ChartList(playlists, home: model.user?.country ?? "", filter: filter)
            ScreenScroll {
                SectionHeader("Charts", subtitle: "Deezer's top 100 for every country", isPageTitle: true) {
                    TextField("Filter", text: $filter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                }
                grid(charts.countries)
                if !charts.years.isEmpty {
                    SectionHeader("Years in Review")
                    grid(charts.years)
                }
            }
        }
    }

    private func grid(_ charts: [PlaylistSummary]) -> some View {
        CardGrid(items: charts) { MediaCard($0, title: $0.chartName, subtitle: "") }
    }
}
