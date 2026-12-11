import SwiftUI

/// Critically damped throughout: nothing here is thrown by a gesture, so nothing bounces.
enum Motion {
    static let standard = Animation.smooth(duration: 0.28)
    static let quick = Animation.smooth(duration: 0.2)
    static let press = Animation.easeOut(duration: 0.12)

    /// Hover answers the pointer at once and lets go softly, so a sweep across a list doesn't
    /// leave a trail of rows still fading in.
    static func hover(_ hovering: Bool) -> Animation? {
        hovering ? nil : .easeOut(duration: 0.1)
    }

    /// What hovering brings out arrives quickly and leaves quicker.
    static func reveal(_ shown: Bool) -> Animation {
        .easeOut(duration: shown ? 0.14 : 0.1)
    }

    /// What the keyboard asks for lands at once, however the same change animates under the pointer.
    static func instantly<Result>(_ change: () -> Result) -> Result {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        return withTransaction(transaction, change)
    }
}

extension View {
    /// Presses read as instant because the scale lands on pointer-down, not on release.
    /// `hitSide` is the least square the button answers the pointer across, however small its glyph.
    func pressable(hitSide: CGFloat = 0) -> some View {
        buttonStyle(PressableButtonStyle(hitSide: hitSide))
    }
}

struct PressableButtonStyle: ButtonStyle {
    var hitSide: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: hitSide, minHeight: hitSide)
            .contentShape(.rect)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .opacity(opacity(isPressed: configuration.isPressed))
            .animation(Motion.press, value: configuration.isPressed)
    }

    private func opacity(isPressed: Bool) -> Double {
        if !isEnabled { return 0.3 }
        return isPressed ? 0.6 : 1
    }
}

extension View {
    /// The wash a row or a link takes on under the pointer.
    func hoverHighlight(_ hovering: Bool) -> some View {
        background(Color.primary.opacity(hovering ? 0.06 : 0), in: .rect(cornerRadius: 6, style: .continuous))
            .animation(Motion.hover(hovering), value: hovering)
    }

    func hoverHighlight() -> some View {
        modifier(HoverHighlight())
    }
}

private struct HoverHighlight: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content.hoverHighlight(hovering).onHover { hovering = $0 }
    }
}
