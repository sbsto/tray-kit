#if canImport(UIKit)
import SwiftUI
import TrayCore

/// A small tray's layout: its title with round controls (← to step back,
/// × to close), its one task, and its action below. It's as tall as what's
/// in it and scrolls past the room there is, always the same scroll view,
/// so a field keeps its focus as the keyboard takes the room away. Dragging
/// the title row down closes the tray.
public struct TraySheet<Content: View, Action: View>: View {
    let title: String
    let busy: Bool
    let onBack: (() -> Void)?
    let close: (() -> Void)?
    let content: Content
    let action: Action
    @Environment(\.tray) private var tray
    @Environment(\.trayStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `close` stands in for the tray's own: a confirmation inside a tray
    /// closes itself, not the tray under it, and isn't dragged away.
    public init(_ title: String, busy: Bool = false, onBack: (() -> Void)? = nil, close: (() -> Void)? = nil,
                @ViewBuilder content: () -> Content, @ViewBuilder action: () -> Action) {
        self.title = title
        self.busy = busy
        self.onBack = onBack
        self.close = close
        self.content = content()
        self.action = action()
    }

    private var hasAction: Bool { Action.self != EmptyView.self }
    private var locked: Bool { busy || (close == nil && tray?.locked == true) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            TrayHug {
                ScrollView {
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, style.padding)
                        .padding(.top, 12)
                        .padding(.bottom, hasAction ? 14 : style.padding)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
            if hasAction {
                action
                    .padding(.horizontal, style.actionPadding)
                    .padding(.top, 4)
                    .padding(.bottom, style.actionPadding)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .trayBusy(busy)
        // One sheet giving way to another in the same tray (a step to "Remove?"
        // and back): the old one gone before the new one is readable.
        .transition(reduceMotion ? .opacity : TrayLook.swapTransition)
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let onBack {
                TrayCircleButton("chevron.left", label: "Back", action: onBack)
                    .padding(.leading, -6)
            }
            Text(title)
                .font(.system(.title3, design: style.design).weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, onBack == nil ? 0 : 2)
                .accessibilityAddTraits(.isHeader)
            TrayCircleButton("xmark", label: "Close") { (close ?? tray?.dismiss)?() }
                .padding(.trailing, -6)
        }
        .disabled(locked)
        .opacity(busy ? 0.6 : 1)
        .padding(.horizontal, style.padding)
        .padding(.top, 14)
        .contentShape(Rectangle())
        // Only the tray's own drag: a confirmation inside a tray passes its own close.
        .gesture(TrayDragGesture.make(tray), including: close == nil && tray != nil ? .all : .subviews)
    }
}

public extension TraySheet where Action == EmptyView {
    init(_ title: String, busy: Bool = false, onBack: (() -> Void)? = nil, close: (() -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        self.init(title, busy: busy, onBack: onBack, close: close, content: content) { EmptyView() }
    }
}

/// Its one child as tall as it wants to be, up to the room it's offered:
/// a scroll view hugging its content, by layout, so a change in the room
/// (the keyboard) moves it in that change's own animation.
struct TrayHug: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, proposal.height ?? .infinity))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

/// The "are you sure" tray: what happens, and the one button that does it.
struct TrayConfirm: View {
    let spec: TrayConfirmSpec
    var close: (() -> Void)?
    let run: () -> Void

    var body: some View {
        TraySheet(spec.title, close: close) {
            if let message = spec.message {
                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } action: {
            TrayPill(spec.action, destructive: spec.destructive, action: run)
        }
    }
}

/// A round control on a tray: × to close, ← to step back.
public struct TrayCircleButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @Environment(\.trayStyle) private var style

    public init(_ symbol: String, label: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold, design: style.design))
                .foregroundStyle(style.glyph)
                .frame(width: 32, height: 32)
                .background(style.control, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(TrayPress())
        .accessibilityLabel(label)
    }
}

/// The tray's full-width action.
public struct TrayPill: View {
    let title: String
    let destructive: Bool
    let action: () -> Void
    @Environment(\.trayStyle) private var style
    @Environment(\.isEnabled) private var enabled

    public init(_ title: String, destructive: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.destructive = destructive
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title).font(.system(.body, design: style.design).weight(.semibold))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(destructive ? style.danger : style.accent, in: Capsule())
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Capsule())
        }
        .buttonStyle(TrayPress())
    }
}

/// Every press on a tray gives a little; under Reduce Motion, it only dims.
struct TrayPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.24, bounce: 0.3), value: configuration.isPressed)
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: configuration.isPressed) { _, now in now }
    }
}

enum TrayDragGesture {
    @MainActor static func make(_ tray: TrayContext?) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                guard TrayDrag.isVertical(dx: v.translation.width, dy: v.translation.height) else { return }
                tray?.dragChanged(v.translation.height)
            }
            .onEnded { v in
                let vertical = TrayDrag.isVertical(dx: v.translation.width, dy: v.translation.height)
                tray?.dragEnded(vertical ? v.translation.height : 0, vertical ? v.predictedEndTranslation.height : 0)
            }
    }
}

/// A thin open ring, turning; still under Reduce Motion.
public struct TraySpinner: View {
    let size: CGFloat
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(size: CGFloat = 15) { self.size = size }

    public var body: some View {
        Circle()
            .trim(from: 0.1, to: 0.85)
            .stroke(style: StrokeStyle(lineWidth: max(1.5, size / 9), lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(reduceMotion ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .accessibilityLabel("Loading")
    }
}
#endif
