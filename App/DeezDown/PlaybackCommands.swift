import DeezDownKit
import SwiftUI

/// Space is the menu's shortcut for Play, and a menu takes its shortcuts before anything else
/// sees the key; so text being typed and a focused control are handed their spaces here first.
/// Text also gets ⌘← and ⌘→ before the menu's Previous and Next do.
enum PlaybackKeys {
    static func install() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let responder = event.window?.firstResponder else { return event }
            let flags = event.modifierFlags
            let isSpace = event.charactersIgnoringModifiers == " " && flags.isDisjoint(with: [.command, .control, .option])
            let movesCaret = flags.contains(.command) && (event.specialKey == .leftArrow || event.specialKey == .rightArrow)
            let keepsKey =
                responder is NSText ? isSpace || movesCaret : isSpace && responder is NSControl && !(responder is NSTableView)
            guard keepsKey else { return event }
            responder.keyDown(with: event)
            return nil
        }
    }
}

struct PlaybackCommands: Commands {
    var model: AppModel

    var body: some Commands {
        @Bindable var player = model.player
        let isIdle = player.currentTrackID == nil
        CommandMenu("Controls") {
            Button(player.isPlaying ? "Pause" : "Play", action: player.togglePlayback)
                .keyboardShortcut(.space, modifiers: [])
                .disabled(isIdle)
            Button("Next", action: player.next)
                .keyboardShortcut(.rightArrow)
                .disabled(isIdle)
            Button("Previous", action: player.previous)
                .keyboardShortcut(.leftArrow)
                .disabled(isIdle)

            Divider()

            Toggle("Shuffle", isOn: $player.queue.shuffles)
            Picker("Repeat", selection: $player.queue.repeatMode) {
                ForEach(PlayQueue.Repeat.allCases, id: \.self) { Text($0.rawValue.capitalized) }
            }

            Divider()

            Button("Now Playing") { model.send(.toggleNowPlaying) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(isIdle)
            Button("Lyrics") { model.send(.toggle(.lyrics)) }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Button("Queue") { model.send(.toggle(.queue)) }
                .keyboardShortcut("u", modifiers: [.command, .option])
        }
    }
}
