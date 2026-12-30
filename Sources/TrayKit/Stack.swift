#if canImport(UIKit)
import UIKit
import SwiftUI
import TrayCore

/// What a step shows in the tray's one header (its title, the one thing it
/// does), and how tall it wants to be.
@MainActor @Observable final class TrayStepBar {
    var title: String?
    var action: TrayAction?
    /// What the tray is sized to while this page is on top.
    private(set) var height: CGFloat?
    @ObservationIgnored private var page = TrayPageHeight()

    func measured(_ value: CGFloat, under: Bool) {
        let changed = page.measured(Double(value), under: under)
        TrayTrace.log("measured \(value) under=\(under) changed=\(changed)")
        if changed { height = page.height.map { CGFloat($0) } }
    }

    func settledOnTop() {
        let changed = page.settledOnTop()
        TrayTrace.log("settledOnTop changed=\(changed) height=\(page.height ?? -1)")
        if changed { height = page.height.map { CGFloat($0) } }
    }
}

/// A header's action. Equal when it reads and acts the same, whatever closure.
public struct TrayAction: Equatable {
    public let title: String
    public var enabled = true
    public var busy = false
    public let perform: () -> Void

    public init(title: String, enabled: Bool = true, busy: Bool = false, perform: @escaping () -> Void) {
        self.title = title
        self.enabled = enabled
        self.busy = busy
        self.perform = perform
    }

    public static func == (a: TrayAction, b: TrayAction) -> Bool {
        a.title == b.title && a.enabled == b.enabled && a.busy == b.busy
    }
}

/// A tall tray's steps above its first page, the one on top last.
@MainActor @Observable public final class TrayNavigator {
    @MainActor final class Step: Identifiable {
        let id: UUID
        let view: AnyView
        /// Too long for a tray: the tray takes the whole screen for it.
        let full: Bool
        let bar = TrayStepBar()
        let onGone: () -> Void

        init(id: UUID, view: AnyView, full: Bool, onGone: @escaping () -> Void) {
            self.id = id
            self.view = view
            self.full = full
            self.onGone = onGone
        }
    }

    /// Every step, those still being laid out last.
    private(set) var steps: [Step] = []
    /// Steps laid out out of sight, not yet moving in: a page's first build
    /// (its list, its rows) runs in a frame where nothing moves, never in
    /// the first frame of the slide, and it steps in already measured.
    private(set) var staged: Set<UUID> = []
    private var order = TrayStepStack<UUID>()

    /// The steps in sight, the one on top last.
    var shown: [Step] { staged.isEmpty ? steps : steps.filter { !staged.contains($0.id) } }

    public init() {}

    public func push(id: UUID = UUID(), full: Bool = false, onGone: @escaping () -> Void = {}, _ view: some View) {
        TrayTrace.mark("push")
        order.push(id)
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            steps.removeAll { $0.id == id }
            steps.append(Step(id: id, view: AnyView(view), full: full, onGone: onGone))
            staged.insert(id)
        }
        // Waiting for the top of a frame never pushes the start past 45ms
        // from the tap: a page that took long to lay out sets off at once.
        reveal(id, frames: 0, by: CACurrentMediaTime() + 0.045)
    }

    /// In once it has measured, or after a few frames for a page that never
    /// says how tall it is.
    private func reveal(_ id: UUID, frames: Int, by deadline: CFTimeInterval) {
        TrayNextFrame.run(fresh: true, by: deadline) { [weak self] in
            guard let self, staged.contains(id) else { return }
            let step = steps.first { $0.id == id }
            if step?.bar.height == nil, !(step?.full ?? true), frames < 2 {
                reveal(id, frames: frames + 1, by: deadline)
                return
            }
            TrayTrace.moving()
            staged.remove(id)
            TrayVoice.moved()
        }
    }

    /// The step and everything over it.
    public func pop(_ id: UUID) {
        let gone = order.pop(id)
        guard !gone.isEmpty else { return }
        TrayTrace.mark("back")
        let leaving = gone.compactMap { g in steps.first { $0.id == g } }
        steps.removeAll { gone.contains($0.id) }
        staged.subtract(gone)
        leaving.forEach { $0.onGone() }
        TrayVoice.moved()
    }

    public func back() {
        if let top = order.top { pop(top) }
    }
}

extension EnvironmentValues {
    @Entry public var trayNavigator: TrayNavigator? = nil
    @Entry var trayStepBar: TrayStepBar? = nil
    /// Out of this step, back to the one under it.
    @Entry public var trayBack: TrayBack? = nil
}

/// Out of one step: equal by the step, so its readers don't redraw on
/// every update the way a stored closure would make them.
public struct TrayBack: Equatable {
    let step: UUID
    weak var navigator: TrayNavigator?

    @MainActor public func callAsFunction() { navigator?.pop(step) }

    public static func == (a: TrayBack, b: TrayBack) -> Bool { a.step == b.step && a.navigator === b.navigator }
}

/// A tall tray's steps, the Family way: one header for all of them (← to
/// step back, the title, the step's action, ×), never a bar per page.
/// Stepping in, the page recedes and the next comes into focus over it as
/// the tray grows or shrinks to fit; stepping back runs it in reverse. Each
/// page under the top one keeps its state, out of sight. Dragging the
/// header down closes the tray. While the tray is busy nothing can step
/// in or out, so the page holding the lock stays.
public struct TrayStack<Root: View>: View {
    let root: Root
    /// The first page takes the whole screen (pairing's camera).
    var full = false
    @Environment(\.tray) private var tray
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.trayStyle) private var style
    @State private var nav = TrayNavigator()
    @State private var rootBar = TrayStepBar()
    @State private var header: CGFloat = 0

    public init(full: Bool = false, @ViewBuilder root: () -> Root) {
        self.full = full
        self.root = root()
    }

    private var top: TrayStepBar { nav.shown.last?.bar ?? rootBar }
    private var locked: Bool { tray?.locked == true }
    /// The page on top and the header over it.
    private var wanted: CGFloat? {
        TrayPageHeight.wanted(page: top.height.map { Double($0) }, header: Double(header)).map { CGFloat($0) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            TrayStackHeader(nav: nav, bar: top, locked: locked)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { TrayTrace.log("header \($0)"); header = $0 }
            ZStack(alignment: .top) {
                page(root, bar: rootBar, depth: 0, full: full)
                ForEach(Array(nav.steps.enumerated()), id: \.element.id) { i, step in
                    page(step.view, bar: step.bar, depth: i + 1, full: step.full)
                        .environment(\.trayBack, TrayBack(step: step.id, navigator: nav))
                        .transition(reduceMotion ? .identity : TrayLook.stepRemoval)
                        .zIndex(Double(i + 1))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            .scrollContentBackground(.hidden)
            .disabled(locked)
        }
        .environment(\.trayNavigator, nav)
        .environment(\.tray, tray.map { outer in
            var inner = outer
            inner.room = max(outer.room - header, 0)
            return inner
        })
        .animation(reduceMotion ? nil : TrayLook.spring, value: nav.shown.map(\.id))
        // Both together: leaving the whole screen for a page that wants the
        // same height (or none) still fits, never keeping an older height.
        .onChange(of: StackFit(wanted: wanted, full: nav.shown.last?.full ?? full), initial: true) { _, now in
            let height = now.wanted
            TrayTrace.log("wanted \(height ?? -1) header=\(header) depth=\(nav.shown.count) full=\(now.full)")
            // A page on the whole screen has no height to fit: what it
            // measures as it fills in (a list arriving, a camera's frame)
            // only turned the hidden fit, a spring each frame. Back under
            // it, the page beneath fits as it always did.
            guard !now.full else { return }
            if let height {
                tray?.fit(height)
            } else {
                // A page that doesn't scroll never says how tall it is: it
                // gets all the room, once it's had its first layout.
                let id = nav.shown.last?.id
                DispatchQueue.main.async {
                    guard nav.shown.last?.id == id, top.height == nil else { return }
                    tray?.fit(nil)
                }
            }
        }
        .onChange(of: nav.shown.last?.full ?? full, initial: true) { _, full in tray?.expand(full) }
    }

    /// A page at its depth: on top it's in focus; under, it has receded.
    private func page(_ content: some View, bar: TrayStepBar, depth: Int, full ownFull: Bool) -> some View {
        let showing = nav.shown.count
        let under = depth < showing
        // Laid out, measured, and not yet in: in its place, unseen.
        let staged = depth > showing
        // Under, a page keeps the margins it had on top: a whole-screen page
        // stepping over it flipped them, and it laid out twice, hidden, in
        // the middle of the slide (a dropped frame on You > Skills).
        let floating = under ? !ownFull : !(nav.shown.last?.full ?? full)
        let inset = style.inset
        return content
            // The home indicator's safe area reaches into a floating card by
            // however far the card's moving edge is from it, so a page's
            // insets changed on every frame of a change of height, and each
            // measure turned the spring: a stop, then a second shrink. Its
            // pages never see it, so what they measure is only what's on
            // them. Ignoring it runs a page on past the card's edge by the
            // card's inset, under the clip: the same margin, fixed, keeps a
            // scrolled page's end in view.
            .safeAreaPadding(.bottom, floating ? inset : 0)
            .ignoresSafeArea(.container, edges: floating ? .bottom : [])
            .environment(\.trayStepBar, bar)
            .scrollBounceBehavior(.basedOnSize)
            // How tall the page wants to be: everything on it and its insets.
            .onScrollGeometryChange(for: CGFloat?.self) { g in
                TrayTrace.geometry(depth: depth, content: g.contentSize.height, top: g.contentInsets.top,
                                   bottom: g.contentInsets.bottom, container: g.containerSize.height, offset: g.contentOffset.y)
                // A page sliding in still sees the home indicator reach in
                // for a moment (its bottom inset ran 1.7 to 11.4 over a
                // push, a fit each frame): floating, its margin is only
                // ever the card's inset. A sliver under half a point (a
                // list's 0.1) never adds a point, or it flips between two
                // heights while it rests.
                // A page not yet laid out (no content at all) has no height
                // to ask for: fitting it shrank the tray to its header for a
                // frame at the start of every push.
                guard g.contentSize.height > 0 else { return nil }
                let bottom = floating ? inset : g.contentInsets.bottom
                return (g.contentSize.height + g.contentInsets.top + bottom - 0.5).rounded(.up)
            } action: { _, height in
                // A page on the whole screen has no height to ask for: its
                // insets easing in as it grows turned this every frame.
                guard let height, !ownFull else { return }
                // Only the page on top sizes the tray.
                bar.measured(height, under: depth < nav.shown.count)
            }
            .onChange(of: under) { _, now in
                TrayTrace.log("under d\(depth) \(now)")
                guard !now else { return }
                // Back on top and not measured again once the tray has
                // settled: what it measured under still holds.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    guard depth >= nav.shown.count else { return }
                    bar.settledOnTop()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .modifier(TrayUnderHold(under: under))
            .opacity(under ? 0 : 1)
            // Gone before the next page is fully in, so the two never read
            // over each other; back on top, it waits a beat for that one.
            // Under Reduce Motion one page gives way to the next at once, as
            // the tray eases to its height: never a blank card or two pages.
            .animation(reduceMotion ? nil : under ? TrayLook.fadeOut : TrayLook.backIn, value: under)
            // Stepping in: from a size up and clear, as its insertion was.
            .opacity(staged ? 0 : 1)
            .animation(reduceMotion ? nil : TrayLook.fadeIn, value: staged)
            .scaleEffect(staged && !reduceMotion ? 1.06 : under && !reduceMotion ? 0.94 : 1)
            .allowsHitTesting(!under && !staged)
            .accessibilityHidden(under || staged)
    }
}

/// The one header over a tall tray's steps. On the first page, its title
/// large; a step in, ← beside the step's title and its action before ×.
private struct TrayStackHeader: View {
    let nav: TrayNavigator
    let bar: TrayStepBar
    let locked: Bool
    @Environment(\.tray) private var tray
    @Environment(\.trayStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let stepped = !nav.shown.isEmpty
        HStack(spacing: 4) {
            if stepped {
                TrayCircleButton("chevron.left", label: "Back") { nav.back() }
                    .disabled(locked)
                    .transition(reduceMotion ? AnyTransition.identity : AnyTransition.opacity.combined(with: .scale(scale: 0.6)))
            }
            ZStack(alignment: .leading) {
                if let title = bar.title {
                    Text(title)
                        .font(stepped ? .system(.title3, design: style.design).weight(.semibold)
                                      : .system(.title2, design: style.design).weight(.bold))
                        .lineLimit(stepped ? 1 : 2)
                        .accessibilityAddTraits(.isHeader)
                        // A drag on it is the header's.
                        .allowsHitTesting(false)
                        .id(nav.shown.last?.id)
                        // One title at a time: the old one gone before the
                        // next appears, so they never print over each other.
                        .transition(reduceMotion ? .identity : TrayLook.titleTransition)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.leading, stepped ? 2 : 12)
            if let action = bar.action {
                TrayHeaderAction(action: action)
                    .disabled(locked && !action.busy)
                    .transition(reduceMotion ? .identity : TrayLook.titleTransition)
            }
            TrayCircleButton("xmark", label: "Close") { tray?.dismiss() }
                .disabled(locked)
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        // The drag on what's behind the buttons, not on the row: a row with
        // a gesture and one button in it gives VoiceOver and taps that
        // button's frame as the whole row.
        .background {
            Rectangle().fill(style.surface)
                .gesture(TrayDragGesture.make(tray))
        }
    }
}

/// A step's one action in the header: a small solid capsule.
private struct TrayHeaderAction: View {
    let action: TrayAction
    @Environment(\.isEnabled) private var enabled
    @Environment(\.trayStyle) private var style

    var body: some View {
        Button(action: action.perform) {
            ZStack {
                Text(action.title).opacity(action.busy ? 0 : 1)
                if action.busy { TraySpinner(size: 15).foregroundStyle(style.onAccent) }
            }
            .font(.system(.body, design: style.design).weight(.semibold))
            .foregroundStyle(style.onAccent)
            .padding(.horizontal, 16)
            .frame(minHeight: 34)
            .background(style.accent, in: Capsule())
            .opacity(enabled && action.enabled ? 1 : 0.4)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(TrayPress())
        .disabled(!action.enabled || action.busy)
    }
}

/// A row that steps the tray in: in place of a navigation link. In a list,
/// `chevron` draws the list's own disclosure.
public struct TrayLink<Label: View, Destination: View>: View {
    var full = false
    var chevron = false
    let destination: () -> Destination
    let label: Label
    @Environment(\.trayNavigator) private var nav

    public init(full: Bool = false, chevron: Bool = false, @ViewBuilder destination: @escaping () -> Destination,
                @ViewBuilder label: () -> Label) {
        self.full = full
        self.chevron = chevron
        self.destination = destination
        self.label = label()
    }

    public var body: some View {
        if chevron {
            Button(action: push) {
                HStack(spacing: 8) {
                    label
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(TrayListPress())
        } else {
            Button(action: push) { label }
        }
    }

    private func push() { nav?.push(full: full, destination()) }
}

/// A list row's press: it dims a moment.
private struct TrayListPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

public extension View {
    /// The step's title, in the tray's header.
    func trayTitle(_ title: String?) -> some View { modifier(TrayTitleSetter(title: title)) }

    /// The step's one action, in the tray's header.
    func trayAction(_ action: TrayAction?) -> some View { modifier(TrayActionSetter(action: action)) }

    func trayAction(_ title: String, enabled: Bool = true, busy: Bool = false, perform: @escaping () -> Void) -> some View {
        trayAction(TrayAction(title: title, enabled: enabled, busy: busy, perform: perform))
    }

    /// While `isPresented`, `destination` is a step over this one.
    func trayDestination<D: View>(isPresented: Binding<Bool>, full: Bool = false,
                                  @ViewBuilder destination: @escaping () -> D) -> some View {
        modifier(TrayDestination(item: Binding(get: { isPresented.wrappedValue ? Shown() : nil },
                                               set: { if $0 == nil { isPresented.wrappedValue = false } }),
                                 full: full) { _ in destination() })
    }

    /// While there's an `item`, its destination is a step over this one.
    func trayDestination<Item: Identifiable, D: View>(item: Binding<Item?>, full: Bool = false,
                                                      @ViewBuilder destination: @escaping (Item) -> D) -> some View {
        modifier(TrayDestination(item: Binding(get: { item.wrappedValue.map { AnyIdentified($0) } },
                                               set: { if $0 == nil { item.wrappedValue = nil } }),
                                 full: full) { destination($0.base) })
    }
}

private struct AnyIdentified<Base: Identifiable>: Identifiable {
    let base: Base
    init(_ base: Base) { self.base = base }
    var id: Base.ID { base.id }
}

/// A step that's either there or not.
private struct Shown: Identifiable {
    var id: Int { 0 }
}

private struct TrayDestination<Item: Identifiable, D: View>: ViewModifier {
    @Binding var item: Item?
    let full: Bool
    let destination: (Item) -> D
    @Environment(\.trayNavigator) private var nav
    @State private var shown: UUID?

    func body(content: Content) -> some View {
        content.onChange(of: item?.id, initial: true) { _, id in
            if let old = shown {
                shown = nil
                nav?.pop(old)
            }
            guard id != nil, let value = item, let nav else { return }
            let key = UUID()
            shown = key
            nav.push(id: key, full: full, onGone: {
                // Stepped back by hand: the item's gone too.
                guard shown == key else { return }
                shown = nil
                item = nil
            }, destination(value))
        }
    }
}

private struct TrayTitleSetter: ViewModifier {
    let title: String?
    @Environment(\.trayStepBar) private var bar

    func body(content: Content) -> some View {
        content.onChange(of: title, initial: true) { _, now in bar?.title = now }
    }
}

private struct TrayActionSetter: ViewModifier {
    let action: TrayAction?
    @Environment(\.trayStepBar) private var bar

    func body(content: Content) -> some View {
        content.onChange(of: action, initial: true) { _, now in bar?.action = now }
    }
}

/// A page under the top one keeps the height it had when it went under:
/// out of sight, it isn't laid out again on every frame of the card's
/// change of height. Back on top, it takes the card's room again.
private struct TrayUnderHold: ViewModifier {
    let under: Bool
    @State private var held: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .frame(height: under && held > 0 ? held : nil, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !under { held = $0 } }
    }
}

/// What a stack fits to: the top page's height and whether it fills the screen.
private struct StackFit: Equatable {
    var wanted: CGFloat?
    var full: Bool
}
/// Runs once on the next display frame, after the one carrying what was
/// just changed has been committed.
@MainActor enum TrayNextFrame {
    /// `fresh`: only at the top of a frame. A frame reached late (the one
    /// before ran long, laying out what's about to move) waits for the
    /// next, so a motion never starts with its first frame half spent.
    /// `by`: past it, a late frame no longer waits.
    static func run(fresh: Bool = false, by deadline: CFTimeInterval = .infinity, _ work: @escaping @MainActor () -> Void) {
        let link = CADisplayLink(target: Target(fresh: fresh, deadline: deadline, work), selector: #selector(Target.tick(_:)))
        link.add(to: .main, forMode: .common)
    }

    private final class Target: NSObject {
        let work: @MainActor () -> Void
        let fresh: Bool
        let deadline: CFTimeInterval
        var waits = 0
        init(fresh: Bool, deadline: CFTimeInterval, _ work: @escaping @MainActor () -> Void) {
            self.fresh = fresh
            self.deadline = deadline
            self.work = work
        }

        @objc func tick(_ link: CADisplayLink) {
            let budget = link.targetTimestamp - link.timestamp
            let now = CACurrentMediaTime()
            if fresh, waits < 2, now < deadline, now - link.timestamp > budget * 0.3 {
                waits += 1
                return
            }
            link.invalidate()
            MainActor.assumeIsolated { work() }
        }
    }
}
#endif
