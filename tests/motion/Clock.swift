// A windowless process. Each invocation samples one link on one run loop.
import AppKit
import QuartzCore

final class Probe: NSObject {
    private var samples: [Double] = []
    let hz: Int
    init(_ hz: Int) { self.hz = hz }

    @objc func tick(_ link: CADisplayLink) {
        samples.append(link.timestamp)
        guard samples.count == 241 else { return }
        let gaps = zip(samples, samples.dropFirst()).map { ($1 - $0) * 1000 }.sorted()
        let missed = gaps.reduce(0) { $0 + max(0, Int(($1 * Double(hz) / 1000).rounded()) - 1) }
        print(hz, "Hz, p50/p95/p99/max ms", [119, 227, 237, 239].map { gaps[$0] }, "missed", missed)
        exit(0)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
guard let screen = NSScreen.screens.max(by: { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond }) else { exit(2) }
let probe = Probe(max(screen.maximumFramesPerSecond, 30))
let link = screen.displayLink(target: probe, selector: #selector(Probe.tick))
let rate = Float(probe.hz)
link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
if CommandLine.arguments.contains("--thread") {
    Thread.detachNewThread {
        link.add(to: .current, forMode: .common)
        RunLoop.current.run()
    }
} else {
    link.add(to: .main, forMode: .common)
}
DispatchQueue.main.asyncAfter(deadline: .now() + 15) { exit(1) }
app.run()
