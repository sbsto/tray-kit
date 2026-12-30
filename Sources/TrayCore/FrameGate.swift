import Foundation

/// The bar every tray transition must clear: no hitch, no stall, and a
/// single sizing, so the tray never heads for one height and then another.
public enum TrayFrameGate {
    /// What can go wrong with one transition.
    public enum Fault: Equatable, Sendable, CustomStringConvertible {
        /// Frames that took over one and a half budgets.
        case dropped(Int, maxMs: Double)
        /// A frame long enough to see as a freeze.
        case stall(ms: Double)
        /// Sized more than once: it set off for one height, then another.
        case retarget(fits: Int)
        /// It didn't draw for long enough to judge.
        case short(frames: Int)
        /// Too long from the ask to its first moving frame: felt as lag.
        case slow(ms: Double)

        public var description: String {
            switch self {
            case let .dropped(n, maxMs): String(format: "dropped=%d max=%.1fms", n, maxMs)
            case let .stall(ms): String(format: "stall=%.1fms", ms)
            case let .retarget(fits): "retarget fits=\(fits)"
            case let .short(frames): "short frames=\(frames)"
            case let .slow(ms): String(format: "slow start=%.1fms", ms)
            }
        }
    }

    /// A frame over this many budgets is a stall.
    public static let stallBudgets = 3.0
    /// The first frame carries the commit that starts the move: it may run
    /// to two budgets before it counts.
    public static let firstBudgets = 2.0
    /// Fewer frames than this in the second it's sampled and it didn't run.
    public static let minimumFrames = 30
    /// A card laid out where it can't be seen before it moves: from the ask
    /// to its first moving frame, no more than this many budgets.
    public static let leadBudgets = 6.0

    /// Every fault in one transition: frame gaps in milliseconds, the
    /// display's budget, and how many times the tray was sized. `lead` is
    /// the time before anything moved, for a transition that lays out out
    /// of sight first; `deltas` then start at its first moving frame.
    public static func judge(deltas: [Double], budget: Double, fits: Int, lead: Double? = nil) -> [Fault] {
        var faults: [Fault] = []
        if deltas.count < minimumFrames { faults.append(.short(frames: deltas.count)) }
        if let lead, lead > budget * leadBudgets { faults.append(.slow(ms: lead)) }
        // Frames land on whole refreshes: a gap counts as late from halfway
        // to the next one past its allowance, so a jitter of a tenth of a
        // millisecond on an allowed frame never decides the verdict.
        let late = deltas.enumerated().filter { i, d in d > budget * (i == 0 ? firstBudgets + 0.5 : 1.5) }.map(\.element)
        if let worst = late.max() {
            faults.append(.dropped(late.count, maxMs: worst))
            if worst > budget * stallBudgets { faults.append(.stall(ms: worst)) }
        }
        if fits > 1 { faults.append(.retarget(fits: fits)) }
        return faults
    }
}
