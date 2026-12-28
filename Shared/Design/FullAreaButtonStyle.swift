import SwiftUI

/// The plain button look, but the whole label frame takes clicks and taps.
///
/// A `.plain` (or custom `ButtonStyle`) button hit-tests only the pixels its label draws:
/// the transparent inside of an SF Symbol, the gaps around an icon in a fixed frame, a
/// `Spacer`, padding and `Color.clear` backgrounds all ignore the pointer. A
/// `contentShape`, `frame` or `background` applied after the button's closing brace does
/// not help either; the shape must be inside the label. This style puts it there.
/// Use it instead of `.plain` everywhere (see AGENTS.md Section 9, "Button hit areas").
/// It never draws a focus ring: a window or popover that becomes key would otherwise ring
/// its first button in blue after a mouse click.
struct FullAreaPlainButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }
}

extension PrimitiveButtonStyle where Self == FullAreaPlainButtonStyle {
    /// `.plain` with a full-frame hit area; the project default for unstyled buttons.
    static var plainFullArea: FullAreaPlainButtonStyle { FullAreaPlainButtonStyle() }
}
