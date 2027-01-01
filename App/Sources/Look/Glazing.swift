import SwiftUI

enum Glazing {
    static let liquid: Bool = {
        if #available(iOS 26, *) { true } else { false }
    }()
}

extension View {
    /// The main button takes the accent. Earlier systems use a solid ground or a light wash over a panel.
    @MainActor @ViewBuilder func ground(tint: Color? = nil, in shape: some Shape, fill: Color? = nil) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            background(tint ?? fill ?? Theme.surface, in: shape)
        }
    }
}

/// Glass answers a touch itself. A plain button gives a little under the finger.
struct GroundPress: ButtonStyle {
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if #available(iOS 26, *) {
            configuration.label
        } else {
            PressStyle().makeBody(configuration: configuration)
        }
    }
}
