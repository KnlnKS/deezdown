import DeezDownKit
import SwiftUI

/// Every screen built from one fetch loads the same way: reuse what was fetched recently, show
/// a spinner only when there is nothing on screen yet, and turn a failure into a message.
struct Fetched<Value, Content: View>: View {
    private enum Phase {
        case loading
        case loaded(Value)
        case failed(String)
    }

    @Environment(AppModel.self) private var model
    var resource: Resource<Value>
    var refreshable = false
    @ViewBuilder var content: (Value) -> Content

    @State private var phase = Phase.loading

    init(_ resource: Resource<Value>, refreshable: Bool = false, @ViewBuilder content: @escaping (Value) -> Content) {
        self.resource = resource
        self.refreshable = refreshable
        self.content = content
    }

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 80)
                    .stillPage()
            case .loaded(let value):
                content(value)
            case .failed(let message):
                ContentUnavailableView {
                    Label("Couldn't Load", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { Task { await load() } }
                }
                .stillPage()
            }
        }
        .toolbar {
            if refreshable {
                ToolbarItem {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await load(refresh: true) } }
                        .help("Fetch the latest from Deezer")
                }
            }
        }
        .task(id: resource.key) { await load() }
    }

    /// A refresh skips the cache and keeps the page up until the new one arrives, or for good
    /// if none does.
    private func load(refresh: Bool = false) async {
        if !refresh {
            if let cached = model.cache.cached(resource) { return phase = .loaded(cached) }
            phase = .loading
        }
        do {
            phase = .loaded(try await model.cache.fetch(resource))
        } catch {
            guard refresh, case .loaded = phase else { return phase = .failed(error.localizedDescription) }
            model.toasts.show(error.localizedDescription, .failure)
        }
    }
}
