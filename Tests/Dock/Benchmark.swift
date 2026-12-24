
// Compiled with both private switcher classes by benchmark.sh.
@main
final class Benchmark: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        var results = "iOS Simulator \(UIDevice.current.systemVersion), optimized Swift, baseline fc95f78\n"
        let images = ["circle.fill", "square.fill"].map { UIImage(systemName: $0)! }
        for count in [1, 4, 8, 12, 24] {
            let frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            let old = PreviousSwitcher(frame: frame)
            let new = LCDockQuickSwitchView(frame: frame)
            old.centerY = frame.midY
            new.centerY = frame.midY
            old.items = (0..<count).map { .init(name: "App \($0)", icon: nil) }
            new.items = (0..<count).map { .init(name: "App \($0)", icon: nil) }
            let position = Double(count - 1) / 2
            old.layoutItems(position: position)
            new.layoutItems(position: position)
            let initial = new.subviews
            let previous = { (i: Int) in old.setIcon(images[(i / count) % 2], at: i % count) }
            let current = { (i: Int) in new.setIcon(images[(i / count) % 2], at: i % count) }
            // Same image sequence and iteration count, alternating run order.
            let iterations = max(2, 48 / count) * count
            func measure(_ update: (Int) -> Void) -> Double {
                autoreleasepool {
                    let start = CACurrentMediaTime()
                    for i in 0..<iterations { update(i) }
                    return (CACurrentMediaTime() - start) * 1e6 / Double(iterations)
                }
            }
            _ = measure(previous)
            _ = measure(current)
            var before = [Double](), after = [Double]()
            for round in 0..<9 {
                if round % 2 == 0 { before.append(measure(previous)) }
                after.append(measure(current))
                if round % 2 == 1 { before.append(measure(previous)) }
            }
            let a = before.sorted()[4], b = after.sorted()[4]
            results += String(format: "%d icons, median us/setIcon %.3f -> %.3f, %.2fx\n", count, a, b, a / b)
            new.setIcon(nil, at: -1)
            new.setIcon(nil, at: count)
            precondition(initial == new.subviews && new.highlightRect == old.highlightRect)
            let tiles = new.subviews.compactMap { $0.subviews.first as? UIImageView }
            precondition(tiles.count == count && tiles.allSatisfy { $0.image != nil })
            new.layoutItems(position: position, homeFade: 1)
            precondition(tiles.allSatisfy { $0.superview?.alpha == 0 })
            new.layoutItems(position: position)
            precondition(tiles.allSatisfy { $0.superview?.alpha == 1 })
            // Steady-state scroll cost: the shipping switcher's per-frame layout.
            let span = Double(max(count - 1, 1))
            let frames = 600
            let layoutStart = CACurrentMediaTime()
            for frameIndex in 0..<frames {
                autoreleasepool {
                    new.layoutItems(position: Double(frameIndex) / Double(frames) * span)
                }
            }
            let layoutMs = (CACurrentMediaTime() - layoutStart) * 1e3 / Double(frames)
            results += String(format: "%d icons, layoutItems %.4f ms/frame\n", count, layoutMs)
            new.layoutItems(position: position)
            new.items = []
            new.layoutItems(position: 0)
            new.setIcon(nil, at: 0)
            new.bounds.size.height = 1
            precondition(new.slotPitch.isFinite && new.slotPitch > 0)
        }
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("measurements.txt")
        try! results.write(to: file, atomically: true, encoding: .utf8)
        return true
    }
}
