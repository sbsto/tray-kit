#if canImport(UIKit) && (DEBUG || TRAY_TRACE)
import QuartzCore
import UIKit

/// A debug-only timeline of a tray's sizing and frames, run with the
/// `-trayTrace` launch argument. Each mark (a rise, a fall, a step in or
/// back) starts the clock and samples every display frame for a second.
@MainActor enum TrayTrace {
    static let on = ProcessInfo.processInfo.arguments.contains("-trayTrace")
    /// A/B for the card's shadow cost.
    static let noShadow = ProcessInfo.processInfo.arguments.contains("-trayNoShadow")
    private static var lastGeometry: [Int: String] = [:]

    /// A page's raw scroll geometry, logged only when it changes.
    static func geometry(_ title: String?, depth: Int, content: CGFloat, top: CGFloat, bottom: CGFloat,
                         container: CGFloat, offset: CGFloat) {
        guard on else { return }
        let line = String(format: "content=%.1f insetTop=%.1f insetBottom=%.1f container=%.1f offset=%.1f",
                          content, top, bottom, container, offset)
        guard lastGeometry[depth] != line else { return }
        lastGeometry[depth] = line
        log("geom \(title ?? "?") d\(depth) " + line)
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

    static func log(_ text: @autoclosure () -> String) {
        guard on else { return }
        print(String(format: "TRAY t=%.1f ", (CACurrentMediaTime() - start) * 1000) + text())
    }

    private final class Sampler: NSObject {
        let event: String
        let start: CFTimeInterval
        var link: CADisplayLink?
        var stamps: [CFTimeInterval] = []
        var expected: CFTimeInterval = 1.0 / 60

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
            let deltas = zip(stamps.dropFirst(), stamps).map { ($0 - $1) * 1000 }
            guard !deltas.isEmpty else { return }
            let sorted = deltas.sorted()
            let p = { (q: Double) in sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * q))] }
            let budget = expected * 1000
            let over = deltas.filter { $0 > budget * 1.5 }.count
            let list = deltas.map { String(format: "%.1f", $0) }.joined(separator: " ")
            print(String(format: "TRAY frames %@ n=%d budget=%.1fms p50=%.1f p95=%.1f max=%.1f dropped=%d >16.7=%d >8.3=%d",
                         event, deltas.count, budget, p(0.5), p(0.95), sorted.last!, over,
                         deltas.filter { $0 > 16.7 }.count, deltas.filter { $0 > 8.3 }.count))
            print("TRAY deltas \(event) [\(list)]")
        }
    }
}
#endif

#if canImport(UIKit) && !(DEBUG || TRAY_TRACE)
import CoreGraphics

@MainActor enum TrayTrace {
    static let noShadow = false
    @inline(__always) static func mark(_ event: String) {}
    @inline(__always) static func geometry(_ title: String?, depth: Int, content: CGFloat, top: CGFloat, bottom: CGFloat,
                                           container: CGFloat, offset: CGFloat) {}
    @inline(__always) static func log(_ text: @autoclosure () -> String) {}
}
#endif
