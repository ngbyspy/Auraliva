#if AURALIVA_DIAGNOSTICS
import SwiftUI
import UIKit
import QuartzCore
import Darwin
import os

/// Intervals between callbacks, not GPU frame submissions. Compare against the
/// slower of the adjacent display-link periods to allow refresh-rate changes.
struct FrameIntervals {
    private var last: (timestamp: Double, period: Double)?
    private(set) var milliseconds: [Double] = []
    private(set) var longIntervals = 0

    mutating func sample(timestamp: Double, target: Double) {
        let period = target - timestamp
        guard timestamp.isFinite, period.isFinite, period > 0 else { return }
        if let last {
            let gap = timestamp - last.timestamp
            guard gap > 0 else { return }
            milliseconds.append(gap * 1_000)
            if gap > 1.5 * max(period, last.period) { longIntervals += 1 }
        }
        last = (timestamp, period)
    }

    var p95: Double? {
        guard !milliseconds.isEmpty else { return nil }
        return milliseconds.sorted()[Int(ceil(0.95 * Double(milliseconds.count))) - 1]
    }
}

struct Timings: Sendable {
    private(set) var count = 0
    private(set) var total = 0.0
    private(set) var maximum = 0.0

    mutating func add(seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        count += 1
        total += seconds * 1_000
        maximum = max(maximum, seconds * 1_000)
    }

    var summary: String {
        guard count > 0 else { return "—" }
        return String(format: "%d × %.1f ms · max %.1f ms", count, total / Double(count), maximum)
    }
}

/// The decoder runs on worker queues. Only durations enter this accumulator.
enum DecodeTimings {
    private struct Session {
        let start: CFTimeInterval
        var times = Timings()
    }
    private static let session = OSAllocatedUnfairLock<Session?>(initialState: nil)

    static func begin(at start: CFTimeInterval) {
        session.withLock { $0 = Session(start: start) }
    }

    static func record(from start: CFTimeInterval) {
        let end = CACurrentMediaTime()
        session.withLock { active in
            guard let since = active?.start, start >= since else { return }
            active?.times.add(seconds: end - start)
        }
    }

    static func finish() -> Timings {
        session.withLock { active in
            let result = active?.times ?? Timings()
            active = nil
            return result
        }
    }
}

@MainActor
final class AnimationDiagnostics: NSObject, ObservableObject {
    static let shared = AnimationDiagnostics()
    @Published private(set) var recording = false
    @Published private(set) var report = ""
    @Published var isolateHomeBar = false
    private var link: CADisplayLink?
    private var began = 0.0
    private var memoryAtStart: Double?
    private var frames = FrameIntervals()
    private var opens = Timings()
    private var closes = Timings()
    private var bodyUpdates = 0
    private var frontOpens = 0
    private var frontCloses = 0
    private var homeReturns = 0
    private var homeHandoffs = 0
    private var homeHits = 0
    private var homeEarlyFinishes = 0
    private struct TabCounts {
        var starts = 0
        var beforeRing = 0
        var beforeReveal = 0
    }
    private var tabCounts: [Bool: TabCounts] = [:]

    func start() {
        guard !recording else { return }
        report = ""
        frames = FrameIntervals()
        opens = Timings()
        closes = Timings()
        bodyUpdates = 0
        frontOpens = 0
        frontCloses = 0
        homeReturns = 0
        homeHandoffs = 0
        homeHits = 0
        homeEarlyFinishes = 0
        tabCounts.removeAll()
        memoryAtStart = Self.footprint()
        began = CACurrentMediaTime()
        DecodeTimings.begin(at: began)
        recording = true
        let sampler = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link = sampler
        sampler.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ sender: CADisplayLink) {
        guard recording else { return }
        frames.sample(timestamp: sender.timestamp, target: sender.targetTimestamp)
        if CACurrentMediaTime() - began >= 30 { stop() }
    }

    func evaluatedPlayerBody() {
        if recording { bodyUpdates += 1 }
    }

    // Presentation state changes are not animation completion callbacks.
    func frontPresentationChanged(isPresented: Bool) {
        guard recording else { return }
        if isPresented { frontOpens += 1 } else { frontCloses += 1 }
    }

    enum FrontHomeEvent { case started, handoff(hit: Bool), earlyFinish }

    enum FrontTabEvent { case started, beforeRing, beforeReveal }

    func frontTabEvent(_ event: FrontTabEvent, isolated: Bool) {
        guard recording else { return }
        switch event {
        case .started: tabCounts[isolated, default: TabCounts()].starts += 1
        case .beforeRing: tabCounts[isolated, default: TabCounts()].beforeRing += 1
        case .beforeReveal: tabCounts[isolated, default: TabCounts()].beforeReveal += 1
        }
    }

    func frontHomeEvent(_ event: FrontHomeEvent) {
        guard recording else { return }
        switch event {
        case .started: homeReturns += 1
        case .handoff(let hit):
            homeHandoffs += 1
            if hit { homeHits += 1 }
        case .earlyFinish: homeEarlyFinishes += 1
        }
    }

    func completedTransition(opening: Bool, started: CFTimeInterval) {
        guard recording, started >= began else { return }
        let duration = CACurrentMediaTime() - started
        if opening { opens.add(seconds: duration) } else { closes.add(seconds: duration) }
    }

    func stop() {
        guard recording else { return }
        link?.invalidate()
        link = nil
        let elapsed = CACurrentMediaTime() - began
        let decodes = DecodeTimings.finish()
        let memoryAtEnd = Self.footprint()
        var lines = [String(format: "Auraliva Dev · %.1f s", elapsed)]
        if let p95 = frames.p95, let maximum = frames.milliseconds.max() {
            lines.append(String(format: "DisplayLink P95 %.1f ms · max %.1f ms", p95, maximum))
            lines.append(appText("长间隔 %@ / %@", "\(frames.longIntervals)", "\(frames.milliseconds.count)"))
        } else {
            lines.append(appText("显示回调样本不足"))
        }
        lines.append(appText("FrontAM 状态切换  展开 %@ 次 · 收起 %@ 次", "\(frontOpens)", "\(frontCloses)"))
        lines.append(appText("FrontAM 回主页 %@ 次 · 提前交接 %@ 次 · 中心命中 %@ 次 · 提前收尾 %@ 次",
                             "\(homeReturns)", "\(homeHandoffs)", "\(homeHits)", "\(homeEarlyFinishes)"))
        for isolated in [false, true] {
            guard let counts = tabCounts[isolated] else { continue }
            lines.append(appText("切页 %@ · 封面飞行 %@ 次 · 外圈前折返 %@ 次 · 175 ms 内折返主页 %@ 次",
                                 isolated ? "B" : "A", "\(counts.starts)", "\(counts.beforeRing)", "\(counts.beforeReveal)"))
        }
        lines.append(appText("旧版展开  %@", "\(opens.summary)"))
        lines.append(appText("旧版收起  %@", "\(closes.summary)"))
        lines.append(appText("封面解码  %@", "\(decodes.summary)"))
        lines.append(appText("旧版播放页 body 求值  %@ 次", "\(bodyUpdates)"))
        if let memoryAtStart, let memoryAtEnd {
            lines.append(String(format: appText("内存  %.1f → %.1f MiB"), memoryAtStart, memoryAtEnd))
        }
        report = lines.joined(separator: "\n")
        recording = false
    }

    private static func footprint() -> Double? {
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
    }
}

struct AnimationDiagnosticsSection: View {
    @ObservedObject private var monitor = AnimationDiagnostics.shared

    var body: some View {
        Section {
            Toggle(isOn: $monitor.isolateHomeBar) {
                Text("仅移动封面（B 组）")
                Text("关闭时沿用 A 组的迷你栏动画。下次进入主页生效，重启后恢复 A 组。")
            }
            .disabled(monitor.recording)
            .accessibilityIdentifier("animation-isolate-home-bar")
            Button(monitor.recording ? appText("停止采样") : appText("开始 30 秒采样")) {
                if monitor.recording { monitor.stop() } else { monitor.start() }
            }
            .accessibilityIdentifier("animation-sample")
            if !monitor.report.isEmpty {
                Text(monitor.report)
                    .font(.footnote.monospacedDigit())
                    .textSelection(.enabled)
                    .accessibilityIdentifier("animation-report")
            }
        } header: {
            Text("动画诊断 · Dev")
        } footer: {
            Text("开始后关闭此页，切换主页和资料库，或重复展开和收起播放器，再回这里查看结果。长间隔按显示回调估算。结果仅保留在内存中。")
        }
    }
}
#endif
