#if canImport(UIKit)
import SwiftUI

/// A row on a tray: a symbol, its name, what it holds, and a chevron where
/// it steps in. On its own soft fill, flat; it grows with the text size.
public struct TrayRowLabel: View {
    let title: String
    var symbol: String?
    var value: String?
    var chevron = true
    var destructive = false
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.trayStyle) private var style

    public init(title: String, symbol: String? = nil, value: String? = nil, chevron: Bool = true, destructive: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.value = value
        self.chevron = chevron
        self.destructive = destructive
    }

    public var body: some View {
        HStack(spacing: 14) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.body.weight(.medium))
                    .frame(width: symbolWidth)
                    .accessibilityHidden(true)
            }
            // At the largest sizes what it holds goes under its name.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    if let value {
                        Text(value).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
            } else {
                Text(title)
                    .font(.body.weight(.medium))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let value {
                    Text(value)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                }
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(destructive ? style.danger : Color.primary)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(style.card, in: TrayLook.rowShape)
        .contentShape(TrayLook.rowShape)
    }
}

/// A row's press: it gives a little and darkens; under Reduce Motion, it
/// only darkens.
public struct TrayRowStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay { TrayLook.rowShape.fill(Color.primary.opacity(configuration.isPressed ? 0.06 : 0)).allowsHitTesting(false) }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : .spring(duration: 0.24, bounce: 0.3), value: configuration.isPressed)
    }
}

public extension View {
    /// A list or form's rows on the tray's soft fill. Wraps the list's content.
    func trayRows() -> some View { modifier(TrayRows()) }

    /// A list or form in a tray: its first rows sit just under the bar, not
    /// a grouped list's empty header's height below it.
    func trayList() -> some View {
        contentMargins(.top, 8, for: .scrollContent)
            // The cards on the same verticals as the scroll pages' rows.
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 0)
    }
}

private struct TrayRows: ViewModifier {
    @Environment(\.trayStyle) private var style

    func body(content: Content) -> some View {
        content.listRowBackground(style.card)
    }
}
#endif
