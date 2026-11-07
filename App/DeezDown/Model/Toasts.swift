import Foundation

struct Toast: Identifiable {
    enum Kind { case info, success, failure }
    let id = UUID()
    var message: String
    var kind: Kind
}

/// The one message along the foot of the window, each shown for a few seconds.
@Observable
final class Toasts {
    private(set) var current: Toast?

    func show(_ message: String, _ kind: Toast.Kind = .info) {
        let toast = Toast(message: message, kind: kind)
        current = toast
        Task {
            try? await Task.sleep(for: .seconds(3))
            if current?.id == toast.id { current = nil }
        }
    }
}
