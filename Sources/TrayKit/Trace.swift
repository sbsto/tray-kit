#if canImport(UIKit) && (DEBUG || TRAY_TRACE)
import QuartzCore
import TrayCore
import UIKit

/// Every tray transition held to `TrayFrameGate`, in debug and trace builds
/// only. A driver names each transition before it starts, then asks for
/// the verdict once the last has run.
@MainActor public enum TrayGate {
    /// The transition about to run, by a fixed name ("you>connections"),
    /// never by a page's title.
    public static var label = "-"
    private static var results: [(label: String, event: String, faults: [TrayFrameGate.Fault])] = []

    static func record(event: String, faults: [TrayFrameGate.Fault]) {
        results.append((label, event, faults))
        print("TRAY gate \(faults.isEmpty ? "PASS" : "FAIL") \(label) \(event)" + faults.map { " " + $0.description }.joined())
    }

    /// Ends the sample under way, prints every failure and one verdict
    /// line, and says whether all passed.
    @discardableResult public static func finish() -> Bool {
        TrayTrace.flush()
        let failed = results.filter { !$0.faults.isEmpty }
        for f in failed { print("TRAY gate failed \(f.label) \(f.event)" + f.faults.map { " " + $0.description }.joined()) }
        print("TRAY GATE \(failed.isEmpty && !results.isEmpty ? "PASS" : "FAIL") transitions=\(results.count) failed=\(failed.count)")
        return failed.isEmpty && !results.isEmpty
    }
}

/// A debug-only timeline of a tray's sizing and frames, run with the
/// `-trayTrace` launch argument. Each mark (a rise, a fall, a step in or
/// back) starts the clock and samples every display frame for a second.
@MainActor enum TrayTrace {
    static let on = ProcessInfo.processInfo.arguments.contains("-trayTrace")
    /// A/B for the card's shadow cost.
    static let noShadow = ProcessInfo.processInfo.arguments.contains("-trayNoShadow")
    private static var lastGeometry: [Int: String] = [:]

    /// A page's raw scroll geometry, logged only when it changes.
    static func geometry(depth: Int, content: CGFloat, top: CGFloat, bottom: CGFloat,
                         container: CGFloat, offset: CGFloat) {
        guard on else { return }
        let line = String(format: "content=%.1f insetTop=%.1f insetBottom=%.1f container=%.1f offset=%.1f",
                          content, top, bottom, container, offset)
        guard lastGeometry[depth] != line else { return }
        lastGeometry[depth] = line
        log("geom d\(depth) " + line)
    }
    private static var start: CFTimeInterval = 0
    private static var sampler: Sampler?

    static func mark(_ event: String) {
        guard on else { return }
        sampler?.finish()
        start = CACurrentMediaTime()
        print("TRAY t=0.0 mark \(event)")
        sampler = Sampler(event: event, start: start)
    }

    /// The tray sized itself: more than once in a transition is a retarget.
    static func fitted() { sampler?.fits += 1 }

    /// The card starts to move, after a frame laid out out of sight.
    static func moving() {
        guard on, let sampler, sampler.moving == nil else { return }
        sampler.moving = CACurrentMediaTime()
        log("moving")
    }

    static func flush() {
        sampler?.finish()
        sampler = nil
    }

    static func log(_ text: @autoclosure () -> String) {
        guard on else { return }
        print(String(format: "TRAY t=%.1f ", (CACurrentMediaTime() - start) * 1000) + text())
    }

    @MainActor private final class Sampler: NSObject {
        let event: String
        let start: CFTimeInterval
        var link: CADisplayLink?
        var stamps: [CFTimeInterval] = []
        var expected: CFTimeInterval = 1.0 / 60
        var fits = 0
        var moving: CFTimeInterval?

        init(event: String, start: CFTimeInterval) {
            self.event = event
            self.start = start
            super.init()
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        @objc func tick(_ link: CADisplayLink) {
            stamps.append(link.timestamp)
            expected = link.targetTimestamp - link.timestamp
            if link.timestamp - start > 1.0 { finish() }
        }

        func finish() {
            guard let link else { return }
            link.invalidate()
            self.link = nil
            // Laid out out of sight first: what came before the first
            // moving frame is the lead, and frames are judged from there.
            var lead: Double?
            var deltas = zip(stamps.dropFirst(), stamps).map { ($0 - $1) * 1000 }
            if let moving, let i = stamps.firstIndex(where: { $0 > moving }) {
                lead = (stamps[i] - start) * 1000
                deltas = [(stamps[i] - moving) * 1000] + zip(stamps[(i + 1)...], stamps[i...]).map { ($0 - $1) * 1000 }
                print(String(format: "TRAY lead %@ %.1fms", event, lead!))
            }
            guard !deltas.isEmpty else {
                TrayGate.record(event: event, faults: [.short(frames: 0)])
                return
            }
            let sorted = deltas.sorted()
            let p = { (q: Double) in sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * q))] }
            let budget = expected * 1000
            let over = deltas.filter { $0 > budget * 1.5 }.count
            let list = deltas.map { String(format: "%.1f", $0) }.joined(separator: " ")
            print(String(format: "TRAY frames %@ n=%d budget=%.1fms p50=%.1f p95=%.1f max=%.1f dropped=%d >16.7=%d >8.3=%d",
                         event, deltas.count, budget, p(0.5), p(0.95), sorted.last!, over,
                         deltas.filter { $0 > 16.7 }.count, deltas.filter { $0 > 8.3 }.count))
            print("TRAY deltas \(event) [\(list)]")
            TrayGate.record(event: event, faults: TrayFrameGate.judge(deltas: deltas, budget: budget, fits: fits, lead: lead))
        }
    }
}
#endif

#if canImport(UIKit) && !(DEBUG || TRAY_TRACE)
import CoreGraphics

@MainActor enum TrayTrace {
    static let noShadow = false
    @inline(__always) static func mark(_ event: String) {}
    @inline(__always) static func geometry(depth: Int, content: CGFloat, top: CGFloat, bottom: CGFloat,
                                           container: CGFloat, offset: CGFloat) {}
    @inline(__always) static func log(_ text: @autoclosure () -> String) {}
    @inline(__always) static func fitted() {}
    @inline(__always) static func moving() {}
}
#endif

/// A line in the tray trace from the app (a read landing, a list filling
/// in), timed against the transition under way. Nothing outside debug and
/// trace builds.
public enum TrayTraceNote {
    @MainActor public static func note(_ text: @autoclosure () -> String) {
        #if canImport(UIKit) && (DEBUG || TRAY_TRACE)
        TrayTrace.log("note " + text())
        #endif
    }
}
