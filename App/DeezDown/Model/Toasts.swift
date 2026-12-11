import Foundation

struct Toast: Identifiable {
    enum Kind { case info, success, failure }

    struct Action {
        var title: String
        var perform: () -> Void
    }

    let id = UUID()
    var message: String
    var kind: Kind
    var action: Action?
}

/// The one message along the foot of the window. News goes after a few seconds; a failure
/// stays until it's dismissed or there's something newer to say, so it can't be missed.
@Observable
final class Toasts {
    private(set) var current: Toast?

    func show(_ message: String, _ kind: Toast.Kind = .info, action: Toast.Action? = nil) {
        let toast = Toast(message: message, kind: kind, action: action)
        current = toast
        guard kind != .failure else { return }
        Task {
            try? await Task.sleep(for: .seconds(action == nil ? 3 : 6))
            if current?.id == toast.id { current = nil }
        }
    }

    func dismiss() { current = nil }
}
