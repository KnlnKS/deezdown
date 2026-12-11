import Foundation

extension PlaylistSummary {
    /// Where a chart is for, as Deezer titles it: "Top Argentina" is Argentina's.
    public var chartName: String { title.replacing("Top ", with: "") }
}

/// Deezer's charts whose names contain `filter`, as the Charts page lays them out.
public struct ChartList: Sendable, Equatable {
    /// The world's chart and the account's own country, then the rest in Deezer's order.
    public var countries: [PlaylistSummary] = []
    /// Deezer files each year's round-up among the countries, as "Top Argentina 2025".
    public var years: [PlaylistSummary] = []

    public init(_ charts: [PlaylistSummary], home country: String, filter: String = "") {
        let home = ["US": "USA", "GB": "UK"][country] ?? Locale(identifier: "en").localizedString(forRegionCode: country)
        var leading: [PlaylistSummary] = []
        for chart in charts {
            let name = chart.chartName
            guard filter.isEmpty || name.localizedCaseInsensitiveContains(filter) else { continue }
            if name.contains(/\s\d{4}$/) {
                years.append(chart)
            } else if name == "Worldwide" {
                leading.insert(chart, at: 0)
            } else if name == home {
                leading.append(chart)
            } else {
                countries.append(chart)
            }
        }
        countries = leading + countries
    }
}
