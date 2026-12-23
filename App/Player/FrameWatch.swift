#if DEBUG
import QuartzCore
import UIKit

/// `-frames YES` opens and closes the comment settings by itself, because a test that looks on slows the app down, and writes to /tmp/lr-frames-<device>.txt how long the main thread kept the screen waiting in the 0.7 seconds after each. For the simulator only.
final class FrameWatch: NSObject {
    static let shared = UserDefaults.standard.bool(forKey: "frames") ? FrameWatch() : nil
    private var link: CADisplayLink?
    private var last = 0.0, name = "", since = 0.0, late: [Int] = [], frames = 0
    private let file = URL(filePath: "/tmp/lr-frames-\(UIDevice.current.userInterfaceIdiom == .pad ? "pad" : "phone").txt")

    func mark(_ next: String) {
        if link == nil {
            try? Data().write(to: file)
            link = CADisplayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }
        let now = CACurrentMediaTime()
        if !name.isEmpty, let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data("\(name): \(String(format: "%.1f", now - since))s, \(frames) frames, late ms \(late.sorted(by: >).prefix(8))\n".utf8))
            try? handle.close()
        }
        name = next; since = now; late = []; frames = 0
    }

    func play(_ act: @escaping () -> Void) {
        Task { for _ in 0..<8 { try? await Task.sleep(for: .seconds(1.6)); act() }; mark("end") }
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0, now - last > 0.022, now - since < 0.7 { late.append(Int((now - last) * 1000)) }
        last = now
        frames += 1
    }
}
#endif
