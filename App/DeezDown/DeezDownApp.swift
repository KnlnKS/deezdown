import DeezDownKit
import SwiftUI

@main
struct DeezDownApp: App {
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        PlaybackKeys.install()
        // There is one window, so nothing for the View menu's tab bar to do.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 560)
        }
        .defaultSize(width: 1160, height: 760)
        // Menu commands reach every window through the shared model, so there is only one.
        .commandsRemoved()
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .textEditing) {
                Button("Find") { model.send(.findInSearch) }
                    .keyboardShortcut("f", modifiers: .command)
            }
            SidebarCommands()
            PlaybackCommands(model: model)
            DownloadCommands(model: model)
            CommandGroup(replacing: .help) {
                Link("DeezDown on GitHub", destination: URL(string: "https://github.com/KnlnKS/deezdown")!)
                Link("Deezer Website", destination: URL(string: "https://www.deezer.com")!)
            }
        }

        Settings {
            SettingsScreen()
                .environment(model)
        }
    }
}

struct DownloadCommands: Commands {
    @Bindable var model: AppModel

    var body: some Commands {
        CommandMenu("Downloads") {
            Button("Show Downloads") { model.send(.showDownloads) }
            .keyboardShortcut("d", modifiers: [.command, .shift])

            Divider()

            Menu("Download Quality") {
                ForEach(TrackFormat.selectable, id: \.self) { format in
                    Toggle(format.displayName, isOn: qualityBinding(format))
                        .disabled(model.user.map { !$0.canStream(format) } ?? true)
                }
            }

            Divider()

            Button("Retry Failed") { model.retry() }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(!model.summary.canRetry)

            Button("Clear Finished") { model.clearFinished() }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(!model.summary.canClear)

            Button("Pause All") { model.pause() }
                .disabled(!model.summary.canPause)

            Button("Resume All") { model.resume() }
                .disabled(!model.summary.canResume)

            Button("Cancel All") { model.cancel() }
                .disabled(model.summary.active == 0)

            Divider()

            Button("Open Downloads Folder") { model.revealDownloads() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
    }

    private func qualityBinding(_ format: TrackFormat) -> Binding<Bool> {
        Binding(
            get: { model.settings.maxBitrate == format },
            set: { isOn in
                if isOn { model.settings.maxBitrate = format }
            }
        )
    }
}
