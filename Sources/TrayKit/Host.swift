#if canImport(UIKit)
import SwiftUI
import TrayCore
import UIKit

// Floating inset trays: a card that rises over the live screen, inset from
// its edges, with round controls, one task each, and a full-width pill.
// Small trays size to what's in them and scroll past the room there is.
// Tall ones hold steps, each only as tall as its page, the tray changing
// height as you go, and a long one taking the whole screen.

// MARK: Context

/// What a tray's contents can ask of the tray they're in. Each showing has
/// its own, so a late completion can't close or lock the tray that
/// replaced it.
public struct TrayContext {
    /// Busy: the ×, ←, scrim and drag can't close it.
    public let locked: Bool
    public let dismiss: () -> Void
    public let setBusy: (UUID, Bool) -> Void
    public let dragChanged: (CGFloat) -> Void
    public let dragEnded: (CGFloat, CGFloat) -> Void
    /// A confirmation inside the tray, over all of it.
    public let present: (TrayConfirmRequest) -> Void
    public let withdraw: (UUID) -> Void
    /// A tall tray's height: nil is all the room there is.
    public let fit: (CGFloat?) -> Void
    /// The whole screen, for a step too long for a tray.
    public let expand: (Bool) -> Void
    /// The tallest a page can be before it scrolls.
    public var room: CGFloat
}

public extension EnvironmentValues {
    @Entry var tray: TrayContext? = nil

    /// Closes the tray this view is in. Late, after it closed or was
    /// replaced, it does nothing: it only ever closes its own.
    var trayDismiss: () -> Void { tray?.dismiss ?? {} }

    /// A card whose showing is over (falling, or left falling under a
    /// reopen): it keeps what it was for, whatever the binding says now.
    @Entry internal var trayFrozen = false
}

/// Whether any tray is busy with something that mustn't be cut short
/// (pairing, a sign-out): what would close it (a notification's tap) waits.
@MainActor @Observable public final class TrayActivity {
    public static let shared = TrayActivity()
    public private(set) var busy = false
    private var holders: Set<UUID> = []

    public func set(_ holder: UUID, _ on: Bool) {
        if on { holders.insert(holder) } else { holders.remove(holder) }
        if busy != !holders.isEmpty { busy = !holders.isEmpty }
    }
}

/// How many trays are up, so an edge swipe back waits for them.
@MainActor public enum TrayPresence {
    public private(set) static var open = 0
    static func count(_ up: Bool) { open = max(0, open + (up ? 1 : -1)) }
}

/// VoiceOver's move into a tray, a step or a confirmation, once the change
/// has landed and its transition has run: posted with the state change, it
/// lands on what's leaving.
@MainActor enum TrayVoice {
    static func moved() {
        guard UIAccessibility.isVoiceOverRunning else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }
}

public struct TrayConfirmSpec {
    public let title: String
    public let message: String?
    public let action: String
    public let destructive: Bool
    public let perform: () -> Void

    public init(title: String, message: String?, action: String, destructive: Bool, perform: @escaping () -> Void) {
        self.title = title
        self.message = message
        self.action = action
        self.destructive = destructive
        self.perform = perform
    }
}

public struct TrayConfirmRequest: Identifiable {
    public let id = UUID()
    public let spec: TrayConfirmSpec
    public let onClose: () -> Void
}

public extension View {
    /// A floating tray over this view while `isPresented`.
    func floatingTray<Card: View>(isPresented: Binding<Bool>, kind: TrayKind = .small,
                                  @ViewBuilder content: @escaping () -> Card) -> some View {
        modifier(TrayHost(isPresented: isPresented, identity: nil, kind: kind, card: content))
    }

    /// A tray for `item`. Another item while it's up is a fresh showing in
    /// place; as it closes it keeps showing the item it was for.
    func floatingTray<Item: Identifiable, Card: View>(item: Binding<Item?>, kind: TrayKind = .small,
                                                      @ViewBuilder content: @escaping (Item) -> Card) -> some View {
        modifier(TrayHost(isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
                          identity: item.wrappedValue.map { AnyHashable($0.id) }, kind: kind) {
            TrayItemContent(item: item.wrappedValue, content: content)
        })
    }

    /// While `busy`, the tray this is in can't be closed by hand.
    func trayBusy(_ busy: Bool) -> some View { modifier(TrayBusy(busy: busy)) }

    /// An "are you sure" tray. Inside a tray it rises over that whole tray.
    func trayConfirm(_ title: String, isPresented: Binding<Bool>, action: String, destructive: Bool = true,
                     message: String? = nil, perform: @escaping () -> Void) -> some View {
        modifier(TrayConfirmModifier(isPresented: isPresented) {
            TrayConfirmSpec(title: title, message: message, action: action, destructive: destructive, perform: perform)
        })
    }

    func trayConfirm<T>(item: Binding<T?>, title: @escaping (T) -> String, action: String, destructive: Bool = true,
                        message: @escaping (T) -> String? = { _ in nil }, perform: @escaping (T) -> Void) -> some View {
        modifier(TrayConfirmModifier(isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })) {
            guard let value = item.wrappedValue else { return nil }
            return TrayConfirmSpec(title: title(value), message: message(value), action: action, destructive: destructive) { perform(value) }
        })
    }
}

/// The item a tray is for, and as it flies away, the last one it was for.
private struct TrayItemContent<Item: Identifiable, Card: View>: View {
    let item: Item?
    let content: (Item) -> Card
    @State private var memory = TrayItemMemory<Item>()
    @Environment(\.trayFrozen) private var frozen

    var body: some View {
        let shown = frozen ? memory.last : item ?? memory.last
        Group {
            if let shown { content(shown).id(shown.id) }
        }
        .onChange(of: item?.id, initial: true) { _, _ in if !frozen { _ = memory.shown(item) } }
    }
}

// MARK: Host

/// A card on screen: the live one, or one still falling after a reopen.
private struct OnScreen: Identifiable {
    let id: Int
    let content: Int
    let live: Bool
    let parked: CGFloat
    let held: CGFloat?
}

private struct Falling {
    let id: Int
    let content: Int
    let parked: CGFloat
    let held: CGFloat?
}

private struct TrayHost<Card: View>: ViewModifier {
    @Binding var isPresented: Bool
    let identity: AnyHashable?
    let kind: TrayKind
    let card: () -> Card

    @State private var machine = TrayMachine()
    @State private var nested: TrayConfirmRequest?
    @State private var holder = UUID()
    @State private var counted = false
    @State private var room: CGFloat = 0
    /// The card's identity: new only when another item replaces the one up.
    /// Opening and closing never change it, so the rise and the fall are
    /// the whole tray moving, with nothing inside it coming or going.
    @State private var swaps = 0
    /// The card is on screen: from the tap that opens it until its fall
    /// has finished, so it leaves by moving, never by being removed.
    @State private var mounted = false
    /// Below the screen's edge (or, under Reduce Motion, faded out).
    @State private var lowered = true
    /// The card's height and what's under it, so the fall covers only the
    /// way off screen and spends the whole spring where it can be seen.
    @State private var reach: CGFloat = 0
    /// How far down it is when lowered, and how tall, fixed from the start
    /// of a rise or a fall: a measurement changing midway (the safe area as
    /// it leaves, the keyboard going) would shift it under the animation.
    @State private var parked: CGFloat = 1080
    @State private var held: CGFloat?
    /// The live card's place among the cards on screen: new only when one
    /// is reopened as it falls, so the leaving one can finish its fall.
    @State private var slot = 0
    /// Cards still falling after a reopen, under the one rising.
    @State private var leaving: [Falling] = []
    /// From a fall until the next rise: the card keeps the item it was for,
    /// even on the frame where the binding already names the next one.
    @State private var closing = false
    /// A fall set up and not yet moving: the showing it ends.
    @State private var settingOff: Int?
    @State private var height: CGFloat?
    /// The tallest a tall card can be where it sits, measured as the card
    /// is laid out: its height never asks past it, so every change of
    /// height runs between two heights it really has.
    @State private var cap: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.trayStyle) private var style

    init(isPresented: Binding<Bool>, identity: AnyHashable?, kind: TrayKind, @ViewBuilder card: @escaping () -> Card) {
        _isPresented = isPresented
        self.identity = identity
        self.kind = kind
        self.card = card
    }

    private var expanded: Bool { machine.expanded }
    /// Far enough down to be wholly off screen, for a fall: the card on
    /// screen was measured. A rise starts lower, under any card it may be.
    private var drop: CGFloat { reach > 0 ? reach + 40 : max(room, 1000) + 80 }

    private func rise() {
        TrayTrace.mark("rise")
        if settingOff == slot {
            // Asked back before it had moved: it stays where it is.
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { settingOff = nil; held = nil; closing = false }
            return
        }
        if !mounted {
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { parked = max(room, 1000) + 80; held = nil; lowered = true; mounted = true; closing = false }
        } else {
            // Reopened as it falls: a new showing. The leaving card keeps
            // falling, as it was; a fresh one (its steps at the root) rises
            // from below the edge, as from a cold open.
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                leaving.append(Falling(id: slot, content: swaps, parked: parked, held: held))
                slot += 1
                swaps += 1
                parked = max(room, 1000) + 80
                held = nil
                lowered = true
                closing = false
            }
        }
        // From the next frame, once it's laid out below the edge, for this
        // showing only: a quick close and reopen has its own.
        let rising = slot
        TrayNextFrame.run(fresh: true) {
            guard isPresented, slot == rising else { return }
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { held = nil }
            TrayTrace.moving()
            withAnimation(motion) { lowered = false }
        }
    }

    private func fall() {
        TrayTrace.mark("fall")
        // A pulled card falls from where the finger left it: the pull and
        // the fall in one animation.
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) { parked = drop; held = height; closing = true; settingOff = slot }
        let falling = slot
        // It sets off on the next frame: whatever its closing changes on
        // the page under it lands in this one, never in the fall's first.
        TrayNextFrame.run(fresh: true) {
            guard settingOff == falling else { return }
            settingOff = nil
            guard !isPresented, slot == falling else { return }
            TrayTrace.moving()
            settle(falling)
        }
    }

    private func settle(_ falling: Int) {
        withAnimation(motion, completionCriteria: .logicallyComplete) {
            lowered = true
            machine.presented(false)
        } completion: {
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                leaving.removeAll { $0.id == falling }
                // Each leaving card goes when its own fall ends.
                guard !isPresented, slot == falling else { return }
                mounted = false
                held = nil
            }
        }
    }
    private func shape(_ full: Bool) -> RoundedRectangle { RoundedRectangle(cornerRadius: full ? 0 : style.radius, style: .continuous) }
    private var motion: Animation { reduceMotion ? TrayLook.fade : TrayLook.spring }

    func body(content: Content) -> some View {
        // VoiceOver stays in the tray by its card's modal trait. Hiding the
        // content here instead changed the page under a menu as it closed
        // (a tray asked from a menu item), and its top bar kept no taps.
        content
            .overlay {
                ZStack(alignment: .bottom) {
                    if kind == .tall {
                        // The card's room, in the card's place: the same
                        // insets and the same reach under the home indicator.
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { TrayTrace.log("cap \($0)"); cap = $0 }
                            .padding(.bottom, style.inset)
                            .padding(.top, 6)
                            .ignoresSafeArea(.container, edges: .bottom)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    if isPresented {
                        style.scrim
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { closeByHand() }
                            .transition(.asymmetric(insertion: .opacity.animation(TrayLook.scrimIn),
                                                    removal: .opacity.animation(TrayLook.scrimOut)))
                            .accessibilityHidden(true)
                            .zIndex(0)
                    }
                    // Above the scrim as it goes too, or the fading scrim
                    // draws over it and greys the leaving tray. It rises and
                    // falls whole, as a solid thing, by its own offset: a
                    // removal transition here never ran, so it vanished.
                    ForEach(cards) { c in
                        frame(c)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                // From the card's top to the bottom of the screen.
                                proxy.size.height + proxy.safeAreaInsets.bottom
                            } action: { if c.live { TrayTrace.log("reach \($0)"); reach = $0 } }
                            .offset(y: c.live ? (lowered && !reduceMotion ? parked : 0) : (reduceMotion ? 0 : c.parked))
                            .opacity(c.live ? (lowered && reduceMotion ? 0 : 1) : (reduceMotion ? 0 : 1))
                            .allowsHitTesting(c.live && isPresented)
                            .accessibilityHidden(!(c.live && isPresented))
                            .transition(.identity)
                            .zIndex(c.live ? 2 : 1)
                    }
                }
                // The whole host, bottom first: as the scrim goes the card
                // must not be centred in what's left.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .animation(motion, value: isPresented)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
            }
            .onChange(of: isPresented, initial: true) { was, now in
                // A showing is new from the moment the last one goes, so the
                // tray rising now keeps its identity.
                if now {
                    machine.presented(true)
                    rise()
                } else if mounted {
                    fall()
                } else {
                    machine.presented(false)
                }
                nested = nil
                if now { resignFocus() }
                count(now)
                if was != now { TrayVoice.moved() }
            }
            .onChange(of: machine.locked) { _, now in TrayActivity.shared.set(holder, now) }
            .onDisappear {
                TrayActivity.shared.set(holder, false)
                count(false)
            }
            .onChange(of: identity) { old, new in
                // Another item while one is up: fresh state in place. Opening
                // and closing are the presentation's own.
                guard TrayMachine.isReplacement(old: old, new: new, presented: isPresented) else { return }
                machine.replaced()
                swaps += 1
                nested = nil
            }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: isPresented) { _, now in now }
    }

    /// A tall tray hugs its page up to the room there is, by layout: the
    /// keyboard or a rotation shrinking the room moves it in the same
    /// animation, never a frame later.
    private var tallMax: CGFloat {
        if expanded { return .infinity }
        let wanted = machine.fitted.map { CGFloat($0) } ?? .infinity
        return cap > 0 ? min(wanted, cap) : wanted
    }

    /// What's on screen: any cards still falling, then the live one.
    private var cards: [OnScreen] {
        leaving.map { OnScreen(id: $0.id, content: $0.content, live: false, parked: $0.parked, held: $0.held) }
            + (mounted ? [OnScreen(id: slot, content: swaps, live: true, parked: parked, held: held)] : [])
    }

    private func frame(_ c: OnScreen) -> some View {
        // A leaving card's showing is over: nothing it does reaches the tray.
        let gen = c.live ? machine.generation : -1
        // A leaving card falls as it was: a full-screen tray rising over it
        // doesn't take its corners and insets.
        let expanded = c.live && self.expanded
        let outline = shape(expanded)
        return card()
            .id(c.content)
            // Another item takes the card's place at once; the surface around
            // it changes height. Never a fade: a transition here also runs as
            // the tray rises and falls, and the card would turn see-through.
            .transition(.identity)
            .environment(\.tray, context(gen))
            .environment(\.trayFrozen, !c.live || closing)
            .accessibilityHidden(nested != nil)
            .frame(maxWidth: .infinity, maxHeight: c.live && kind == .tall ? tallMax : nil, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if c.live { TrayTrace.log("card height \($0)"); height = $0 } }
            // As tall as it was while it falls: the keyboard going must not
            // grow it upward on the way down.
            .frame(height: c.held, alignment: .top)
            .overlay { if c.live { nestedLayer } }
            .clipShape(outline)
            .background {
                // Full screen, the surface runs up under the status bar. The
                // shadow on the shape alone: on the whole view it would haze
                // every field inside.
                outline.fill(style.surface)
                    .shadow(color: .black.opacity(expanded || TrayTrace.noShadow ? 0 : style.shadow), radius: 28, y: 8)
                    .ignoresSafeArea(.container, edges: expanded ? [.top, .bottom] : [])
            }
            .overlay { outline.strokeBorder(style.edge, lineWidth: 0.5).opacity(expanded ? 0 : 1).allowsHitTesting(false) }
            .padding(.horizontal, expanded ? 0 : style.inset)
            .padding(.bottom, expanded ? 0 : style.inset)
            .padding(.top, expanded ? 0 : kind == .tall ? 6 : style.clearance)
            // A sheet's fields move with the card as it rises, never on their own.
            .modifier(TrayGeometryGroup(on: kind == .small))
            .offset(y: c.live ? machine.offset : 0)
            // Floating, it sits an inset above the screen's edge, or the
            // keyboard's; full screen, only its surface runs under the home
            // indicator, not its content.
            .ignoresSafeArea(.container, edges: expanded ? [] : .bottom)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { closeByHand() }
    }

    @ViewBuilder private var nestedLayer: some View {
        ZStack(alignment: .bottom) {
            if let request = nested {
                style.scrim
                    .contentShape(Rectangle())
                    .onTapGesture { closeNested() }
                    .transition(.opacity)
                    .accessibilityHidden(true)
                TrayConfirm(spec: request.spec, close: { closeNested() }) {
                    closeNested()
                    request.spec.perform()
                }
                .background(style.surface, in: nestedShape)
                .clipShape(nestedShape)
                .overlay { nestedShape.strokeBorder(style.edge, lineWidth: 0.5).allowsHitTesting(false) }
                .padding(style.inset)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { closeNested() }
                .transition(reduceMotion ? AnyTransition.opacity.animation(motion)
                                         : AnyTransition.move(edge: .bottom).combined(with: .opacity).animation(motion))
            }
        }
        .animation(motion, value: nested?.id)
    }

    private var nestedShape: RoundedRectangle { RoundedRectangle(cornerRadius: style.radius - 4, style: .continuous) }

    private func resignFocus() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func count(_ up: Bool) {
        guard up != counted else { return }
        counted = up
        TrayPresence.count(up)
    }

    private func closeByHand() {
        switch machine.handClose {
        case .nested: closeNested()
        case .refuse: break
        case .close: isPresented = false
        }
    }

    private func closeNested() {
        let request = nested
        _ = machine.closeNested()
        nested = nil
        request?.onClose()
        // VoiceOver goes back to the tray under it.
        if request != nil { TrayVoice.moved() }
    }

    private func context(_ gen: Int) -> TrayContext {
        TrayContext(
            locked: machine.locked,
            dismiss: {
                guard machine.owns(gen), isPresented else { return }
                isPresented = false
            },
            setBusy: { key, on in machine.setBusy(key, on, generation: gen) },
            dragChanged: { height in machine.dragChanged(Double(height), generation: gen) },
            dragEnded: { height, predicted in
                var next = machine
                switch next.dragEnded(Double(height), predicted: Double(predicted), generation: gen) {
                case .close?: isPresented = false
                case .settle?: withAnimation(motion) { machine = next }
                case nil: break
                }
            },
            present: { request in
                guard machine.present(nested: request.id, generation: gen) else { return }
                nested = request
                TrayVoice.moved()
            },
            withdraw: { id in
                guard machine.withdraw(id) else { return }
                nested = nil
                TrayVoice.moved()
            },
            fit: { height in
                let h = height.map(Double.init)
                TrayTrace.log("fit \(machine.fitted ?? -1) -> \(h ?? -1) \(machine.fitting(h, generation: gen)) cap=\(cap) tallMax=\(tallMax)")
                // Past the room the card already fills, a taller page only
                // scrolls further: the card stays as it is, so it isn't a
                // sizing, and nothing animates.
                let shown = { (v: Double?) in min(v ?? .infinity, Double(cap)) }
                if cap > 0, machine.fitting(h, generation: gen) != .none, shown(machine.fitted) == shown(h) {
                    var quiet = Transaction()
                    quiet.disablesAnimations = true
                    withTransaction(quiet) { machine.fit(h) }
                    return
                }
                switch machine.fitting(h, generation: gen) {
                case .none: break
                case .instant: TrayTrace.fitted(); machine.fit(h)
                case .animated: TrayTrace.fitted(); withAnimation(motion) { machine.fit(h) }
                }
            },
            expand: { on in
                guard machine.expanding(on, generation: gen) else { return }
                withAnimation(motion) { machine.expand(on) }
            },
            room: max(room - 6 - style.inset, 240)
        )
    }
}

/// Fixed for a host's life, so it never changes the card's identity.
private struct TrayGeometryGroup: ViewModifier {
    let on: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if on { content.geometryGroup() } else { content }
    }
}

private struct TrayBusy: ViewModifier {
    let busy: Bool
    @Environment(\.tray) private var tray
    @State private var key = UUID()

    func body(content: Content) -> some View {
        content
            .onChange(of: busy, initial: true) { _, now in tray?.setBusy(key, now) }
            .onDisappear { tray?.setBusy(key, false) }
    }
}

/// A confirmation's card: once its showing is over it keeps what it asked,
/// even as another is asked in the tray rising over it.
private struct TrayConfirmContent: View {
    let spec: TrayConfirmSpec?
    let close: () -> Void
    @Environment(\.trayFrozen) private var frozen
    @State private var kept: TrayConfirmSpec?

    var body: some View {
        Group {
            if let active = frozen ? kept ?? spec : spec {
                TrayConfirm(spec: active) {
                    close()
                    active.perform()
                }
            }
        }
        .onChange(of: frozen, initial: true) { _, now in if now { kept = spec } }
    }
}

private struct TrayConfirmModifier: ViewModifier {
    @Binding var isPresented: Bool
    let spec: () -> TrayConfirmSpec?
    @Environment(\.tray) private var tray
    @State private var shown: TrayConfirmSpec?
    @State private var request: UUID?

    func body(content: Content) -> some View {
        Group {
            if tray != nil {
                content
            } else {
                content.floatingTray(isPresented: $isPresented) {
                    // What's asked now, else what was asked as it closes.
                    TrayConfirmContent(spec: (isPresented ? spec() : nil) ?? shown) { isPresented = false }
                }
            }
        }
        .onChange(of: isPresented, initial: true) { _, now in
            if now {
                guard let s = spec() else { isPresented = false; return }
                shown = s
                if let tray {
                    let r = TrayConfirmRequest(spec: s) { isPresented = false }
                    request = r.id
                    tray.present(r)
                }
            } else if let id = request {
                request = nil
                tray?.withdraw(id)
            }
        }
        .onDisappear {
            if let id = request { tray?.withdraw(id) }
        }
    }
}
#endif
