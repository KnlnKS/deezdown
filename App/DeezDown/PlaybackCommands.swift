import DeezDownKit
import SwiftUI

/// Space plays and pauses, as a menu shortcut can't without taking spaces from text fields
/// and presses from focused controls. Text being typed gets ⌘← and ⌘→ before the menu's
/// Previous and Next do.
enum PlaybackKeys {
    static func install(for player: Player) {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let responder = event.window?.firstResponder
            if let text = responder as? NSText {
                guard event.modifierFlags.contains(.command), event.specialKey == .leftArrow || event.specialKey == .rightArrow
                else { return event }
                text.keyDown(with: event)
                return nil
            }
            guard event.charactersIgnoringModifiers == " ", event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                !(responder is NSControl) || responder is NSTableView, player.currentTrackID != nil
            else { return event }
            player.togglePlayback()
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

            Button("Lyrics") { model.send(.toggle(.lyrics)) }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Button("Queue") { model.send(.toggle(.queue)) }
                .keyboardShortcut("u", modifiers: [.command, .option])
        }
    }
}
