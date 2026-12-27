#if AURALIVA_DIAGNOSTICS
import XCTest
import QuartzCore
@testable import Auraliva

final class AnimationDiagnosticsTests: XCTestCase {
    func testAdaptiveRefreshChangeDoesNotCountAsAMissedCallback() {
        var frames = FrameIntervals()
        let tick = 1.0 / 120
        frames.sample(timestamp: 0, target: tick)
        XCTAssertNil(frames.p95)
        frames.sample(timestamp: 2 * tick, target: 4 * tick)
        frames.sample(timestamp: 4 * tick, target: 5 * tick)
        XCTAssertEqual(frames.longIntervals, 0)
        frames.sample(timestamp: 7 * tick, target: 8 * tick)
        XCTAssertEqual(frames.longIntervals, 1)
        XCTAssertEqual(frames.p95 ?? -1, 25, accuracy: 0.001)
    }

    func testInvalidAndDuplicateTimestampsDoNotCorruptStatistics() {
        var frames = FrameIntervals()
        for index in 0...19 {
            let time = Double(index) / 100
            frames.sample(timestamp: time, target: time + 0.01)
        }
        frames.sample(timestamp: 0.19, target: 0.20)
        frames.sample(timestamp: 0.2, target: 0.2)
        frames.sample(timestamp: .nan, target: 1)
        frames.sample(timestamp: 0.24, target: 0.25)
        XCTAssertEqual(frames.milliseconds.count, 20)
        XCTAssertEqual(frames.longIntervals, 1)
        XCTAssertEqual(frames.p95 ?? -1, 10, accuracy: 0.001)
    }

    func testDecodeSamplesStayInTheirOwnSession() {
        let start = CACurrentMediaTime()
        DecodeTimings.begin(at: start)
        DecodeTimings.record(from: start - 1)
        DecodeTimings.record(from: start)
        XCTAssertEqual(DecodeTimings.finish().count, 1)
        DecodeTimings.record(from: start)
        XCTAssertEqual(DecodeTimings.finish().count, 0)
    }

    @MainActor
    func testStoppingIsIdempotentAndNewSessionClearsTheReport() {
        let monitor = AnimationDiagnostics.shared
        monitor.start()
        monitor.evaluatedPlayerBody()
        monitor.completedTransition(opening: true, started: CACurrentMediaTime(), matchedCover: true)
        monitor.completedTransition(opening: false, started: CACurrentMediaTime(), matchedCover: false)
        monitor.stop()
        let report = monitor.report
        XCTAssertFalse(monitor.recording)
        XCTAssertTrue(report.contains("展开  1 ×"))
        XCTAssertTrue(report.contains("新版封面衔接  1 次 · 未匹配 1 次"))
        XCTAssertTrue(report.contains("body 求值  1 次"))
        monitor.stop()
        XCTAssertEqual(monitor.report, report)
        monitor.start()
        XCTAssertTrue(monitor.report.isEmpty)
        monitor.stop()
        XCTAssertTrue(monitor.report.contains("body 求值  0 次"))
        XCTAssertFalse(monitor.report.contains("新版封面衔接"))
    }
}
#endif
