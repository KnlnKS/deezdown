import DeezDownKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    @State private var navigator = Navigator()
    @FocusState private var searching: Bool

    var body: some View {
        Group {
            if model.isRestoring {
                LoadingScreen()
            } else if !model.isSignedIn {
                SignInScreen().overlay(alignment: .bottom) { ToastView() }
            } else {
                browser
            }
        }
        .background(Color.canvas)
        .tint(.brand)
        .onChange(of: model.command) { _, command in
            guard let command, model.isSignedIn else { return }
            switch command.kind {
            case .findInSearch: searching = true
            case .showDownloads: navigator.show(.downloads)
            case .toggle(let panel): Motion.instantly { navigator.toggle(panel) }
            case .toggleNowPlaying: Motion.instantly { navigator.showsNowPlaying.toggle() }
            }
        }
    }

    private var browser: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 196, ideal: 216, max: 280)
        } detail: {
            NavigationStack(path: $navigator.path) {
                page(content)
                    .navigationDestination(for: Route.self) { page(screen(for: $0)) }
            }
        }
        .overlay(alignment: .trailing) { SidePanel() }
        .accessibilityHidden(navigator.showsNowPlaying)
        .overlay { NowPlayingStage() }
        .modifier(EscapeCloses(navigator: navigator))
        .environment(navigator)
        // Music's search: the system's glass field at the trailing end of the toolbar.
        .searchable(
            text: Binding(get: { navigator.query }, set: navigator.search), placement: .toolbar,
            prompt: "Artists, albums, tracks, or a Deezer link"
        )
        .searchFocused($searching)
        .onChange(of: navigator.arrivals) { searching = false }
        .onSubmit(of: .search, submitSearch)
        .toolbar(removing: .title)
        .toolbar {
            // The stack's own back button comes and goes; this one stays put, dimmed at the root.
            ToolbarItem(placement: .navigation) {
                Button("Back", systemImage: "chevron.left", action: navigator.back)
                    .disabled(!navigator.canGoBack)
                    .keyboardShortcut("[")
                    .help("Back")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch navigator.section ?? .home {
        case .home: HomeScreen()
        case .search: SearchScreen()
        case .favorites: FavoritesScreen()
        case .charts: ChartsScreen()
        case .downloads: DownloadsScreen()
        }
    }

    @ViewBuilder
    private func screen(for route: Route) -> some View {
        switch route {
        case .album(let id): AlbumScreen(id: id)
        case .artist(let id): ArtistScreen(id: id)
        case .playlist(let id): PlaylistScreen(id: id)
        }
    }

    /// Every page in the stack carries the player, which the stack itself won't show, and the
    /// toasts above it. The page fills the column, so the player sits at its foot even under
    /// content that's shorter.
    private func page(_ screen: some View) -> some View {
        screen
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clearsPanel(.scrollContent)
            .overlay(alignment: .bottom) { ToastView().clearsPanel(.fixed) }
            .safeAreaBar(edge: .bottom) { NowPlayingBar() }
            .navigationBarBackButtonHidden()
    }

    private func submitSearch() {
        let text = navigator.query
        guard LinkParser.split(text).contains(where: LinkParser.isLink) else { return }
        Task { await model.enqueue(pasted: text) }
        navigator.search("")
    }
}

struct LoadingScreen: View {
    @Environment(AppModel.self) private var model
    @State private var isSlow = false

    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Signing in…").foregroundStyle(.secondary)
            // The keychain can sit on its answer behind a prompt that's gone unseen; this is the way past.
            Button("Sign In Another Way", action: model.stopRestoring)
                .buttonStyle(.link)
                .opacity(isSlow ? 1 : 0)
                .disabled(!isSlow)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            try? await Task.sleep(for: .seconds(6))
            withAnimation(Motion.quick) { isSlow = true }
        }
    }
}
