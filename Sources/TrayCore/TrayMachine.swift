import Foundation

/// A drag on a tray's header: down follows the finger, up resists, and a
/// long or quick enough pull closes it.
public enum TrayDrag {
    public static let closeDistance: Double = 110
    public static let closeFlick: Double = 260

    /// Down, and mostly down: a sideways brush isn't a dismiss.
    public static func isVertical(dx: Double, dy: Double) -> Bool { abs(dy) > abs(dx) }

    /// Where the tray sits for a pull of `translation`.
    public static func follow(_ translation: Double) -> Double {
        translation > 0 ? translation : translation / 6
    }

    public static func closes(distance: Double, predicted: Double) -> Bool {
        distance > closeDistance || predicted > closeFlick
    }
}

/// One tray's presentation: which showing is current, what holds it open,
/// how far it's pulled down, how tall it wants to be.
///
/// Every showing has a generation. It moves on as a showing goes (never as
/// the next arrives, which would throw away the rise) or is replaced in
/// place, so anything still holding an older one (a late save, a stale
/// close) does nothing.
public struct TrayMachine: Equatable, Sendable {
    public private(set) var isPresented = false
    public private(set) var generation = 0
    /// What can't be cut short: while any holds it, nothing closes the tray by hand.
    public private(set) var holders: Set<UUID> = []
    public private(set) var offset: Double = 0
    /// The whole screen, for a page too long for a tray.
    public private(set) var expanded = false
    /// A tall tray's height. nil is all the room there is.
    public private(set) var fitted: Double?
    /// It's had a height: changes from here on spring.
    public private(set) var settled = false
    /// A confirmation inside the tray, over all of it.
    public private(set) var nested: UUID?

    public init() {}

    public var locked: Bool { !holders.isEmpty }

    public func owns(_ generation: Int) -> Bool { generation == self.generation }

    /// The binding moved. Opening or closing, the showing starts clean; the
    /// height stays, so a tray opens again as tall as it last was.
    public mutating func presented(_ now: Bool) {
        guard now != isPresented else { return }
        if isPresented { generation += 1 }
        isPresented = now
        reset()
    }

    /// Another item while one is up: fresh state in place.
    public mutating func replaced() {
        guard isPresented else { return }
        generation += 1
        reset()
    }

    /// Whether a new identity while up is another item, not an opening or closing.
    public static func isReplacement(old: AnyHashable?, new: AnyHashable?, presented: Bool) -> Bool {
        presented && old != nil && new != nil && old != new
    }

    private mutating func reset() {
        holders = []
        nested = nil
        offset = 0
        expanded = false
    }

    public enum HandClose: Equatable, Sendable {
        /// A confirmation's up: close that, not the tray.
        case nested
        case close
        /// Busy: it stays.
        case refuse
    }

    /// What the ×, the scrim or Escape does now.
    public var handClose: HandClose {
        if nested != nil { return .nested }
        return locked ? .refuse : .close
    }

    public mutating func setBusy(_ key: UUID, _ on: Bool, generation: Int) {
        // Clearing always lands, so a holder can't be stranded by a late update.
        guard on ? owns(generation) && isPresented : true else { return }
        if on { holders.insert(key) } else { holders.remove(key) }
    }

    public mutating func dragChanged(_ translation: Double, generation: Int) {
        guard owns(generation), !locked, nested == nil else { return }
        offset = TrayDrag.follow(translation)
    }

    public enum DragEnd: Equatable, Sendable { case close, settle }

    /// Let go. `.settle` has put the offset back: animate the call.
    public mutating func dragEnded(_ distance: Double, predicted: Double, generation: Int) -> DragEnd? {
        guard owns(generation) else { return nil }
        if !locked, nested == nil, TrayDrag.closes(distance: distance, predicted: predicted) { return .close }
        offset = 0
        return .settle
    }

    public enum Fit: Equatable, Sendable {
        /// Already that tall, or a stale showing.
        case none
        /// The first height: no motion.
        case instant
        /// Spring, or under Reduce Motion a short ease, so a passing
        /// measurement never shows as a jump.
        case animated
    }

    /// How a new height lands. Apply it with `fit(_:)` in that animation.
    public func fitting(_ height: Double?, generation: Int) -> Fit {
        guard owns(generation), height != fitted else { return .none }
        return settled ? .animated : .instant
    }

    public mutating func fit(_ height: Double?) {
        fitted = height
        if height != nil { settled = true }
    }

    /// Whether the full screen changes. Apply it with `expand(_:)`.
    public func expanding(_ on: Bool, generation: Int) -> Bool { owns(generation) && expanded != on }

    public mutating func expand(_ on: Bool) { expanded = on }

    public mutating func present(nested id: UUID, generation: Int) -> Bool {
        guard owns(generation), isPresented else { return false }
        nested = id
        return true
    }

    /// A confirmation taken back by what asked for it.
    public mutating func withdraw(_ id: UUID) -> Bool {
        guard nested == id else { return false }
        nested = nil
        return true
    }

    /// The confirmation closed by hand: the one that was up.
    public mutating func closeNested() -> UUID? {
        defer { nested = nil }
        return nested
    }
}

/// A tall tray's page height. Only the page on top sizes the tray: under
/// another step it's laid out in that step's tray (a full screen's safe
/// area), so what it measures there only counts once it's back on top and
/// nothing has measured it since.
public struct TrayPageHeight: Equatable, Sendable {
    /// What the tray is sized to while this page is on top.
    public private(set) var height: Double?
    /// What the page last measured, on top or not.
    public private(set) var latest: Double?

    public init() {}

    /// A measurement. Returns whether the tray's wanted height changed.
    @discardableResult
    public mutating func measured(_ value: Double, under: Bool) -> Bool {
        latest = value
        guard !under, height != value else { return false }
        height = value
        return true
    }

    /// Back on top once the tray has settled: what it measured under still
    /// holds if nothing measured it since. Returns whether that changed it.
    @discardableResult
    public mutating func settledOnTop() -> Bool {
        guard let latest, height != latest else { return false }
        height = latest
        return true
    }

    /// The tray's height for the page on top: the page and the header over it.
    public static func wanted(page: Double?, header: Double) -> Double? {
        page.map { $0 + header }
    }
}

/// A tall tray's steps, the one on top last. Popping a step pops everything
/// over it, newest first.
public struct TrayStepStack<ID: Hashable & Sendable>: Equatable, Sendable {
    public private(set) var steps: [ID] = []

    public init() {}

    public var top: ID? { steps.last }
    public var depth: Int { steps.count }

    public mutating func push(_ id: ID) {
        steps.removeAll { $0 == id }
        steps.append(id)
    }

    /// The step and everything over it, newest first. Empty if it's gone already.
    @discardableResult
    public mutating func pop(_ id: ID) -> [ID] {
        guard let i = steps.firstIndex(of: id) else { return [] }
        let gone = Array(steps[i...].reversed())
        steps.removeSubrange(i...)
        return gone
    }

    @discardableResult
    public mutating func back() -> [ID] {
        guard let top else { return [] }
        return pop(top)
    }

    /// Whether the page at `depth` (0 is the first page) is under another.
    public func isUnder(depth: Int) -> Bool { depth < steps.count }
}

/// What a closing tray shows as it goes: the item it was opened for, never
/// an empty card.
public struct TrayItemMemory<Item> {
    public private(set) var last: Item?

    public init() {}

    public mutating func shown(_ item: Item?) -> Item? {
        if let item { last = item }
        return item ?? last
    }
}
