#if canImport(UIKit)
import SwiftUI
import UIKit

public enum TrayKind: Sendable { case small, tall }

/// How trays move. One set for every app, so a tray feels the same wherever it is.
public enum TrayLook {
    public static let spring = Animation.spring(duration: 0.4, bounce: 0.16)
    public static let fade = Animation.easeOut(duration: 0.2)
    /// The scrim: its own ease, never a spring's overshoot on a fade.
    public static let scrimIn = Animation.easeOut(duration: 0.22)
    public static let scrimOut = Animation.easeIn(duration: 0.2)
    /// A step's page leaving fast and arriving a beat later, over the
    /// spring's scale, so two pages never show through each other.
    public static let fadeOut = Animation.easeOut(duration: 0.12)
    /// Starts as the leaving page is all but gone: never over it, and no
    /// empty card between them.
    public static let fadeIn = Animation.easeOut(duration: 0.2).delay(0.09)
    /// A step's page going back: gone in four frames, before the page under
    /// it is readable, so Back never shows two pages at once.
    public static let backOut = Animation.linear(duration: 0.07)
    /// The page under coming back, as the step over it goes: the growing
    /// tray is never an empty card.
    public static let backIn = Animation.easeOut(duration: 0.18).delay(0.05)
    /// Out at once, in as the page comes: a leaving title never lingers or
    /// drifts while the header around it changes shape.
    public static var titleTransition: AnyTransition {
        .asymmetric(insertion: .opacity.animation(fadeIn), removal: .identity)
    }
    public static var stepTransition: AnyTransition {
        .asymmetric(insertion: .scale(scale: 1.06).combined(with: .opacity.animation(fadeIn)),
                    removal: .scale(scale: 1.06).combined(with: .opacity.animation(backOut)))
    }
    /// A step under Reduce Motion: no scale, but the same order, the
    /// leaving page gone before the arriving one is readable.
    public static var stepFade: AnyTransition {
        .asymmetric(insertion: .opacity.animation(fadeIn), removal: .opacity.animation(backOut))
    }
    /// One tray's contents giving way to another's in place (Spaces to New
    /// space, a confirmation step): the old gone before the new is readable.
    public static var swapTransition: AnyTransition {
        .asymmetric(insertion: .opacity.animation(fadeIn), removal: .opacity.animation(backOut))
    }

    /// Every tray: white by day, a lifted charcoal at night.
    public static let plain = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: 0x1C1C1E) : .white })
    /// Rows and cards on a tray: a soft fill, flat, a step off the tray.
    public static let card = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: 0x2C2C2F) : UIColor(rgb: 0xF2F2F4) })
    /// Round buttons and secondary pills: firmer than every tray and card
    /// they sit on, in Light and Dark.
    public static let control = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: 0x3A3A3E) : UIColor(rgb: 0xE9E9EC) })
    /// Something wrong, and something that can't be undone: deeper by day,
    /// so they read on white and on the cards.
    public static let warning = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemOrange : UIColor(rgb: 0xB84A00) })
    public static let danger = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemRed : UIColor(rgb: 0xC8261E) })
    public static let edge = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.09) : .clear })
    public static let scrim = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0, alpha: 0.6) : UIColor(white: 0, alpha: 0.3) })
    public static let rowShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
}

/// An app's colours and type on the one tray. Motion and structure are the
/// tray's own and never vary.
public struct TrayStyle: Sendable {
    public var surface: Color
    public var card: Color
    /// Round × and ← buttons.
    public var control: Color
    public var glyph: Color
    public var scrim: Color
    /// A hairline round the tray, for night.
    public var edge: Color
    public var accent: Color
    public var danger: Color
    public var radius: CGFloat
    public var inset: CGFloat
    public var shadow: Double
    /// Type on the tray's own titles and buttons.
    public var design: Font.Design
    /// A sheet's sides, and its action's.
    public var padding: CGFloat
    public var actionPadding: CGFloat
    /// How much of the screen a small tray leaves above it at most.
    public var clearance: CGFloat

    public init(surface: Color = TrayLook.plain, card: Color = TrayLook.card, control: Color = TrayLook.control,
                glyph: Color = Color.primary.opacity(0.75), scrim: Color = TrayLook.scrim, edge: Color = TrayLook.edge,
                accent: Color = .blue, danger: Color = TrayLook.danger, radius: CGFloat = 38, inset: CGFloat = 10,
                shadow: Double = 0.16, design: Font.Design = .default, padding: CGFloat = 22, actionPadding: CGFloat = 22,
                clearance: CGFloat = 60) {
        self.surface = surface
        self.card = card
        self.control = control
        self.glyph = glyph
        self.scrim = scrim
        self.edge = edge
        self.accent = accent
        self.danger = danger
        self.radius = radius
        self.inset = inset
        self.shadow = shadow
        self.design = design
        self.padding = padding
        self.actionPadding = actionPadding
        self.clearance = clearance
    }

    public static let standard = TrayStyle()
}

public extension EnvironmentValues {
    @Entry var trayStyle: TrayStyle = .standard
}

public extension View {
    /// Every tray from here down in these colours and type.
    func trayStyle(_ style: TrayStyle) -> some View { environment(\.trayStyle, style) }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
#endif
