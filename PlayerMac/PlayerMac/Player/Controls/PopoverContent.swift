import SwiftUI

extension View {
    /// Apply to the root of every popover's content.
    ///
    /// An open popover is the key window, so AppKit focuses its first button and draws a blue
    /// focus ring around it even after a mouse click. This hides focus effects in the popover.
    /// Keep `.help` tooltips out of popovers as well: a tooltip appearing inside one closes it
    /// as soon as the pointer moves in (`PopoverContentTests`).
    func popoverContent() -> some View {
        focusEffectDisabled()
    }
}
