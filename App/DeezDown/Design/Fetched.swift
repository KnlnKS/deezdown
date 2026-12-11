import DeezDownKit
import SwiftUI

/// Every screen built from one fetch loads the same way: draw at once what was fetched recently,
/// otherwise put up what's known of the page, with a spinner only if the wait drags on, and
/// fade the page in over it; a failure becomes a message.
struct Fetched<Value, Content: View, Placeholder: View>: View {
    private enum Phase {
        case loading
        case loaded(Value)
        case failed(String)
    }

    @Environment(AppModel.self) private var model
    var resource: Resource<Value>
    var refreshable = false
    @ViewBuilder var content: (Value) -> Content
    @ViewBuilder var placeholder: () -> Placeholder

    /// Nil until the first load, when the cache is read while drawing so that a page already
    /// in it never shows its placeholder.
    @State private var phase: Phase?

    init(
        _ resource: Resource<Value>, refreshable: Bool = false, @ViewBuilder content: @escaping (Value) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder = { EmptyView() }
    ) {
        self.resource = resource
        self.refreshable = refreshable
        self.content = content
        self.placeholder = placeholder
    }

    var body: some View {
        Group {
            switch phase ?? model.cache.cached(resource).map(Phase.loaded) ?? .loading {
            case .loading:
                ZStack {
                    placeholder()
                    LateSpinner()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.top, 80)
                        .stillPage()
                }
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
            let value = try await model.cache.fetch(resource)
            withAnimation(Motion.quick) { phase = .loaded(value) }
        } catch {
            guard refresh, case .loaded = phase else { return phase = .failed(error.localizedDescription) }
            model.toasts.show(error.localizedDescription, .failure)
        }
    }
}

/// Most loads are over before a spinner would be read, so it holds off a moment.
struct LateSpinner: View {
    @State private var isLate = false

    var body: some View {
        ProgressView()
            .opacity(isLate ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(200))
                isLate = true
            }
    }
}
