import SwiftUI
import UIKit
import XCTest
@testable import Auraliva

final class HomeTests: XCTestCase {
    private struct Seed: RandomNumberGenerator {
        var state: UInt64 = 43
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    private func song(_ n: Int) -> Track {
        Track(id: UUID(), filename: "\(n).wav", title: "Title \(n)", artist: "Artist \(n)",
              album: "Album \(n)", duration: 20, sampleRate: 44100, bitDepth: 16)
    }

    func testEmptySmallAndLargeDecksKeepTheirPositions() {
        for count in [0, 1, 3, 1000] {
            var tracks = (0..<count).map(song)
            if count > 1 { tracks[1].missing = true }
            let lookup = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
            var first = HomeDeck(), other = HomeDeck()
            var rng = Seed(), second = Seed()
            first.reconcile(tracks: tracks, revision: 0, current: tracks.first, lookup: { lookup[$0] }, using: &rng)
            other.reconcile(tracks: tracks, revision: 0, current: tracks.first, lookup: { lookup[$0] }, using: &second)
            let original = first.ids
            XCTAssertEqual(original, other.ids)
            XCTAssertEqual(original.count, min(tracks.filter(\.available).count, HomeLayout.capacity))
            XCTAssertEqual(Set(original).count, original.count)
            XCTAssertTrue(original.allSatisfy { lookup[$0]?.available == true })
            let seed = rng.state
            for id in original {
                first.reconcile(tracks: tracks, revision: 0, current: lookup[id], lookup: { lookup[$0] }, using: &rng)
                XCTAssertEqual(first.ids, original)
                XCTAssertEqual(first.visible(limit: 2, current: id).filter { $0 == id }.count, 1)
            }
            XCTAssertEqual(seed, rng.state)
        }
    }

    func testDrawProtectsRecordingAndReplacesOnlyRemovedSlot() {
        var tracks = (0..<20).map(song)
        tracks[0].isrc = "JPP302300157"
        tracks[1].isrc = tracks[0].isrc
        tracks[2].favoriteAddedAt = Date()
        tracks[3].playCount = 12
        tracks[3].lastPlayed = .distantPast
        var deck = HomeDeck(), seed = Seed()
        func update(_ revision: UInt64, _ playing: Track) {
            deck.reconcile(tracks: tracks, revision: revision, current: playing,
                           lookup: { id in tracks.first { $0.id == id } }, using: &seed)
        }
        update(1, tracks[0])
        XCTAssertEqual(deck.ids.first, tracks[0].id)
        XCTAssertFalse(deck.ids.contains(tracks[1].id))
        XCTAssertTrue(deck.ids.contains(tracks[2].id))
        XCTAssertTrue(deck.ids.contains(tracks[3].id))
        let original = deck.ids
        tracks.removeAll { $0.id == original[2] }
        update(2, tracks[0])
        XCTAssertNotEqual(deck.ids[2], original[2])
        for i in original.indices where i != 2 { XCTAssertEqual(deck.ids[i], original[i]) }
        update(2, tracks[1])
        XCTAssertEqual(deck.ids.first, tracks[1].id)
        XCTAssertFalse(deck.ids.contains(tracks[0].id))
    }

    func testCompactWindowKeepsCurrentSlotWhenAnOffscreenSongStarts() throws {
        let tracks = (0..<8).map(song)
        let lookup = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        var deck = HomeDeck(), rng = Seed()
        func select(_ id: UUID) {
            deck.reconcile(tracks: tracks, revision: 1, current: lookup[id], limit: 4,
                           lookup: { lookup[$0] }, using: &rng)
        }
        select(tracks[0].id)
        XCTAssertEqual(deck.ids.count, 6)
        let original = deck.ids
        let seed = rng.state
        select(original[1])
        select(original[5])
        XCTAssertEqual(deck.ids[1], original[5])
        XCTAssertEqual(deck.ids[5], original[1])
        select(original[2])
        XCTAssertEqual(deck.ids[1], original[5])
        let external = try XCTUnwrap(tracks.first { !original.contains($0.id) })
        select(external.id)
        XCTAssertEqual(Array(deck.ids.prefix(4)), [original[0], original[5], external.id, original[3]])
        XCTAssertEqual(rng.state, seed)
    }

    func testVisibleCopiesOfSameEmbeddedRecordingShareOneRecommendationOnly() {
        var a = song(0)
        a.hasEmbeddedSongIdentity = true
        var b = a
        b.id = UUID()
        b.filename = "copy.wav"
        var lower = b
        lower.id = UUID()
        lower.bitDepth = 8
        let tracks = [a, b, lower]
        let index = TrackVersionIndex(tracks: tracks)
        let visible = index.visibleTracks(in: tracks)
        XCTAssertEqual(visible.map(\.id), [a.id, b.id])
        var deck = HomeDeck(), rng = Seed()
        for current in [a, b] {
            deck.reconcile(tracks: visible, revision: 1, current: current,
                           recording: { index.groupID(containing: $0.id) ?? $0.id.uuidString },
                           lookup: { id in visible.first { $0.id == id } }, using: &rng)
            XCTAssertEqual(deck.ids, [current.id])
        }
    }

    func testEnvelopeIncludesFullMotionInSplitScreenAndLandscape() throws {
        for (width, height) in [(320, 450), (375, 620), (744, 320), (430, 840), (1024, 720), (1194, 780)] {
            for nameHeight: CGFloat in [38, 68] {
                let size = CGSize(width: CGFloat(width), height: CGFloat(height))
                let layout = HomeLayout(size: size, nameHeight: nameHeight)
                let first = try XCTUnwrap(layout.spots.first)
                let second = try XCTUnwrap(layout.spots.dropFirst().first)
                XCTAssertLessThanOrEqual(layout.spots.count, HomeLayout.capacity)
                XCTAssertLessThan(first.center.x, layout.profile.midX)
                XCTAssertGreaterThan(first.center.y, layout.profile.midY)
                XCTAssertGreaterThan(second.center.x, layout.profile.midX)
                XCTAssertLessThan(second.center.y, layout.profile.midY)
                for (index, spot) in layout.spots.enumerated() {
                    XCTAssertGreaterThanOrEqual(spot.side, 44)
                    XCTAssertTrue(CGRect(origin: .zero, size: size).contains(spot.envelope))
                    XCTAssertFalse(spot.envelope.intersects(layout.profile))
                    for other in layout.spots.prefix(index) { XCTAssertFalse(spot.envelope.intersects(other.envelope)) }
                    for time in 0..<100 { XCTAssertTrue(spot.envelope.contains(spot.point(at: Double(time)))) }
                }
            }
        }
    }

    func testMotionRangePreservesSlotsAndReservesTheMovingTitle() throws {
        XCTAssertEqual(HomeBubbleMotion.percent(-1), 0)
        XCTAssertEqual(HomeBubbleMotion.percent(400), 300)
        for (width, height) in [(320, 265), (320, 450), (390, 690), (744, 320), (520, 640), (600, 540), (1024, 720)] {
            let size = CGSize(width: CGFloat(width), height: CGFloat(height))
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
            let original = HomeLayout(size: size, nameHeight: 68, motionPercent: 100)
            let baseline = min(13, max(3, min(size.width, size.height) * 0.015))
            XCTAssertGreaterThanOrEqual(original.spots.count, 2)
            for percent in [0, 50, 100, 150, 300] {
                let layout = HomeLayout(size: size, nameHeight: 68, motionPercent: percent)
                XCTAssertEqual(layout.spots.map(\.center), original.spots.map(\.center))
                XCTAssertEqual(layout.spots.map(\.side), original.spots.map(\.side))
                for (index, spot) in layout.spots.enumerated() {
                    if percent == 0 { XCTAssertEqual(spot.point(at: 8), spot.center) }
                    if width == 1024 {
                        XCTAssertEqual(spot.drift, baseline * CGFloat(percent) / 100, accuracy: 0.001)
                    }
                    XCTAssertTrue(bounds.contains(spot.envelope))
                    XCTAssertFalse(layout.profile.insetBy(dx: -0.49, dy: -0.49).intersects(spot.envelope))
                    let others = layout.spots.filter { $0.center != spot.center }
                    XCTAssertFalse(others.contains { $0.envelope.intersects(spot.envelope) })
                    for height: CGFloat in [22, 54] {
                        guard let caption = layout.caption(at: index, in: size, height: height) else { continue }
                        XCTAssertEqual(abs(caption.midY - spot.center.y), (spot.side + height) / 2 + 8,
                                       accuracy: 0.001)
                        let travel = caption.insetBy(dx: -spot.drift, dy: -spot.drift)
                        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(travel))
                        XCTAssertFalse(travel.intersects(layout.profile))
                        XCTAssertFalse(others.contains { $0.envelope.intersects(travel) })
                    }
                }
                if width == 1024 {
                    let title = try XCTUnwrap(layout.caption(at: 0, in: size))
                    XCTAssertGreaterThan(title.minY, layout.spots[0].center.y)
                }
            }
        }
    }

    @MainActor func testHomeLandingRequiresActualTravelAndBothVisibleFrames() {
        let landing = HomeLanding()
        let bubble = CGRect(x: 252, y: 105, width: 86, height: 86)
        func sample(_ cover: CGRect?, panel: Bool = true) -> Bool {
            landing.shouldFinish(artwork: cover, target: bubble, panelAtTarget: panel)
        }
        XCTAssertFalse(sample(nil))
        XCTAssertFalse(sample(.zero))
        XCTAssertFalse(sample(bubble))
        XCTAssertFalse(sample(bubble.offsetBy(dx: 0, dy: 100)))
        XCTAssertFalse(sample(bubble.insetBy(dx: -4, dy: -4)))
        XCTAssertFalse(sample(bubble, panel: false))
        XCTAssertFalse(sample(bubble.offsetBy(dx: 3, dy: 0)))
        XCTAssertTrue(sample(bubble.offsetBy(dx: 1, dy: -1)))
    }

    @MainActor func testDockTracksOnlyTheHomeRootAndDoesNotDuplicateTheMini() {
        let nav = LibraryNavigation()
        let bar = UIView(), mini = UIImageView(), circle = UIImageView()
        bar.isAccessibilityElement = true
        var source: UIImageView?
        nav.home.attach(bar, artwork: mini) { source = $0 }
        nav.home.updateCircle(circle)
        XCTAssertTrue(source === circle)
        XCTAssertEqual(bar.alpha, 0)
        XCTAssertFalse(bar.isAccessibilityElement)
        XCTAssertTrue(bar.accessibilityElementsHidden)
        XCTAssertFalse(bar.isUserInteractionEnabled)
        nav.open(.artist("Artist"))
        XCTAssertNil(source)
        XCTAssertEqual(bar.alpha, 1)
        XCTAssertTrue(bar.isUserInteractionEnabled)
        nav.tab = .search
        nav.tab = .home
        XCTAssertFalse(nav.home.atHome)
        nav.homePath.removeLast()
        XCTAssertTrue(source === circle)
        nav.tab = .library
        nav.tab = .home
        nav.home.finish()
        XCTAssertTrue(source === circle)
        XCTAssertEqual(bar.alpha, 0)
        XCTAssertTrue(bar.transform.isIdentity)
    }

    @MainActor func testFrontTabReturnAcceptsRoundedArtworkBeforeTheLastTwoPoints() {
        // Three Dev 36 returns. Measured offsets from the final center and
        // radii, seven video frames before the ring appeared in each take.
        let samples: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (-11, 23, 33, 39.9), (-13, 26, 33.8, 38.8), (-13, 25, 33.8, 39.1)
        ]
        for (x, y, r, end) in samples {
            let target = CGRect(x: -end, y: -end, width: 2 * end, height: 2 * end)
            let round = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)
            XCTAssertTrue(HomeDock.canHandOff(round, to: target))
            XCTAssertFalse(HomeLanding.isAtTarget(round, target: target))
            XCTAssertFalse(HomeDock.canHandOff(round.offsetBy(dx: 0, dy: end), to: target))
            XCTAssertFalse(HomeDock.canHandOff(target.insetBy(dx: end / 2, dy: end / 2), to: target))
        }
    }

    @MainActor func testFrontTabReturnHandsTheMovingCoverToTheButtonBeforeCompletion() throws {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled || !UIView.areAnimationsEnabled,
                      "Tab flights are disabled")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        let bar = UIView(frame: CGRect(x: 12, y: 720, width: 366, height: 58))
        let mini = UIImageView(frame: CGRect(x: 12, y: 13, width: 32, height: 32))
        root.view.addSubview(bar)
        bar.addSubview(mini)
        let disc = HomeSongs.Disc(frame: CGRect(x: 240, y: 105, width: 90, height: 90))
        let track = song(1)
        var selected: UUID?
        disc.update(track, root: FileManager.default.temporaryDirectory, active: true, playing: false,
                    accent: .indigo, moving: false, index: 1, side: 90) { id, _ in selected = id }
        root.view.addSubview(disc)
        let resting = disc.convert(disc.bounds, to: window)
        let dock = HomeDock()
        dock.attach(bar, artwork: mini) { _ in }
        dock.updateCircle(disc.artwork)
        dock.move(toHome: false)
        dock.finish()
        dock.move(toHome: true)
        dock.updateCircle(disc.artwork)
        defer { dock.finish() }
        let image = try XCTUnwrap(window.subviews.last as? UIImageView)
        XCTAssertTrue(disc.inFlight)
        XCTAssertTrue(disc.artwork.isHidden)
        dock.followIncomingCover(image, frame: resting.offsetBy(dx: 0, dy: 100))
        XCTAssertTrue(disc.inFlight)

        let approaching = resting.insetBy(dx: 3, dy: 3).offsetBy(dx: 0, dy: 30)
        XCTAssertFalse(HomeLanding.isAtTarget(approaching, target: resting))
        dock.followIncomingCover(image, frame: approaching)
        XCTAssertTrue(dock.isTravelling)
        XCTAssertEqual(image.alpha, 0)
        XCTAssertFalse(disc.inFlight)
        XCTAssertFalse(disc.artwork.isHidden)
        XCTAssertGreaterThan(disc.layer.shadowOpacity, 0)
        XCTAssertGreaterThan(disc.artwork.layer.borderWidth, 0)
        XCTAssertFalse(bar.isUserInteractionEnabled)
        dock.updateCircle(disc.artwork)
        XCTAssertTrue(dock.isTravelling)
        let touch = CGPoint(x: approaching.midX, y: approaching.maxY - 12)
        XCTAssertFalse(resting.contains(touch))
        let button = try XCTUnwrap(window.hitTest(touch, with: nil) as? HomeSongs.Disc)
        XCTAssertTrue(button === disc)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(selected, track.id)
        dock.move(toHome: false)
        dock.finish()
        XCTAssertTrue(disc.transform.isIdentity)
        XCTAssertFalse(disc.inFlight)
        XCTAssertFalse(disc.artwork.isHidden)
        XCTAssertTrue(bar.isUserInteractionEnabled)
        XCTAssertNil(image.superview)
    }

    @MainActor func testReversingTabSelectionCleansUpTheMovingArtwork() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        let bar = UIView(frame: CGRect(x: 12, y: 720, width: 366, height: 58))
        let mini = UIImageView(frame: CGRect(x: 12, y: 13, width: 32, height: 32))
        let circle = UIImageView(frame: CGRect(x: 252, y: 105, width: 86, height: 86))
        circle.image = UIImage(systemName: "music.note")
        root.view.addSubview(bar)
        bar.addSubview(mini)
        root.view.addSubview(circle)
        let dock = HomeDock()
        var source: UIImageView?
        dock.attach(bar, artwork: mini) { source = $0 }
        dock.updateCircle(circle)
        let children = window.subviews.count
        for _ in 0..<3 {
            dock.move(toHome: false)
            XCTAssertNil(source)
            if !UIAccessibility.isReduceMotionEnabled && UIView.areAnimationsEnabled {
                XCTAssertTrue(dock.isTravelling)
                XCTAssertEqual(window.subviews.count, children + 1)
                XCTAssertTrue(circle.isHidden)
                XCTAssertEqual(mini.alpha, 0)
            }
            dock.move(toHome: true)
            dock.updateCircle(circle)
            dock.finish()
            XCTAssertTrue(source === circle)
            XCTAssertEqual(window.subviews.count, children)
            XCTAssertFalse(circle.isHidden)
            XCTAssertEqual(mini.alpha, 1)
            XCTAssertTrue(bar.transform.isIdentity)
            XCTAssertEqual(bar.alpha, 0)
            XCTAssertFalse(bar.isUserInteractionEnabled)
        }
        dock.move(toHome: false)
        dock.finish()
        XCTAssertTrue(bar.isUserInteractionEnabled)
        XCTAssertEqual(bar.alpha, 1)
        XCTAssertEqual(window.subviews.count, children)
    }

    /// A real effect view with separate content, like FrontAM's bar. Drive
    /// the animator directly so reversal doesn't depend on tap or CI timing.
    @MainActor private final class TabFlight {
        let dock = HomeDock()
        let window: UIWindow
        let bar = UIView(frame: CGRect(x: 12, y: 720, width: 366, height: 58))
        let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        let mini = UIImageView(frame: CGRect(x: 12, y: 13, width: 32, height: 32))
        let disc = HomeSongs.Disc(frame: CGRect(x: 240, y: 105, width: 90, height: 90))
        weak var source: UIImageView?

        init() throws {
            try XCTSkipIf(UIAccessibility.isReduceMotionEnabled || !UIView.areAnimationsEnabled,
                          "Tab flights are disabled")
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            let root = UIViewController()
            window.rootViewController = root
            window.isHidden = false
            root.view.addSubview(bar)
            glass.frame = bar.bounds
            bar.addSubview(glass)
            glass.contentView.addSubview(mini)
            root.view.addSubview(disc)
            disc.artwork.frame = disc.bounds
            disc.artwork.image = UIImage(systemName: "music.note")
            dock.attach(bar, artwork: mini) { [weak self] in self?.source = $0 }
            dock.updateCircle(disc.artwork)
        }

        func reverse(at fraction: CGFloat, isolated: Bool = false) throws -> UIImageView {
            let image = try XCTUnwrap(window.subviews.last as? UIImageView)
            let old = try XCTUnwrap(dock.animator)
            var ended = false
            old.addCompletion { ended = $0 == .end }
            old.pauseAnimation()
            old.fractionComplete = fraction
            CATransaction.flush()
            XCTAssertNotNil(image.layer.presentation())
            dock.move(toHome: !dock.atHome)
            XCTAssertTrue(ended)
            XCTAssertTrue(dock.isTravelling)
            XCTAssertTrue(image.superview === window)
            XCTAssertTrue(disc.inFlight)
            XCTAssertFalse(disc.isUserInteractionEnabled)
            XCTAssertFalse(disc.isAccessibilityElement)
            XCTAssertEqual(mini.alpha, isolated ? 1 : 0)
            return image
        }

        func checkIsolatedFlight() {
            XCTAssertTrue(dock.isTravelling)
            XCTAssertTrue(bar.isHidden)
            XCTAssertTrue(bar.transform.isIdentity)
            XCTAssertEqual(bar.alpha, 1)
            XCTAssertEqual(mini.alpha, 1)
            XCTAssertFalse(bar.isUserInteractionEnabled)
            XCTAssertTrue(bar.accessibilityElementsHidden)
        }

        func complete() throws {
            let motion = try XCTUnwrap(dock.animator)
            motion.stopAnimation(false)
            motion.finishAnimation(at: .end)
        }

        func check(home: Bool, isolated: Bool = false) {
            XCTAssertEqual(dock.atHome, home)
            XCTAssertFalse(dock.isTravelling)
            XCTAssertNil(dock.animator)
            XCTAssertTrue(home ? source === disc.artwork : source == nil)
            XCTAssertTrue(bar.transform.isIdentity)
            XCTAssertEqual(bar.isHidden, isolated && home)
            XCTAssertEqual(bar.alpha, home && !isolated ? 0 : 1)
            XCTAssertEqual(bar.isUserInteractionEnabled, !home)
            XCTAssertEqual(bar.accessibilityElementsHidden, home)
            XCTAssertNotNil(glass.effect)
            XCTAssertEqual(glass.alpha, 1)
            XCTAssertEqual(glass.contentView.alpha, 1)
            XCTAssertEqual(mini.alpha, 1)
            XCTAssertTrue(disc.transform.isIdentity)
            XCTAssertFalse(disc.inFlight)
            XCTAssertFalse(disc.artwork.isHidden)
            XCTAssertTrue(disc.isUserInteractionEnabled)
            XCTAssertTrue(disc.isAccessibilityElement)
        }
    }

    @MainActor func testReturnToMiniBeforeHomeRingRestoresTheGlass() throws {
        let tab = try TabFlight()
        defer { tab.window.isHidden = true }
        tab.dock.move(toHome: false)
        try tab.complete()
        tab.check(home: false)
        tab.dock.move(toHome: true)
        tab.dock.updateCircle(tab.disc.artwork)
        let image = try tab.reverse(at: 0.2)
        try tab.complete()
        XCTAssertNil(image.superview)
        tab.check(home: false)
    }

    @MainActor func testReenterHomeDuringDelayedRevealThenLeaveWithFullContent() throws {
        let tab = try TabFlight()
        defer { tab.window.isHidden = true }
        tab.dock.move(toHome: false)
        let image = try tab.reverse(at: 0.2) // before the 0.35 reveal
        XCTAssertNil(tab.dock.animator) // waiting for the new Home layout
        XCTAssertEqual(tab.bar.alpha, 0)
        XCTAssertTrue(tab.bar.transform.isIdentity)
        tab.dock.updateCircle(tab.disc.artwork)
        XCTAssertTrue(tab.bar.transform.isIdentity)
        try tab.complete()
        XCTAssertNil(image.superview)
        tab.check(home: true)
        tab.dock.move(toHome: false)
        try tab.complete()
        tab.check(home: false)
    }

    @MainActor func testCancelPendingLayoutAndInterruptedReturnBeforeReentering() throws {
        let tab = try TabFlight()
        defer { tab.window.isHidden = true }
        tab.dock.move(toHome: false)
        try tab.complete()
        tab.dock.move(toHome: true)
        tab.dock.move(toHome: false) // Home never supplied a layout
        tab.check(home: false)
        tab.dock.move(toHome: true)
        tab.dock.updateCircle(tab.disc.artwork)
        let image = try tab.reverse(at: 0.25)
        tab.dock.finish() // e.g. scene became inactive during the return
        XCTAssertNil(image.superview)
        tab.check(home: false)
        tab.dock.move(toHome: true)
        tab.dock.updateCircle(tab.disc.artwork)
        try tab.complete()
        tab.check(home: true)
    }

    @MainActor func testReattachMiniWhileReversedFlightWaitsForHomeLayout() throws {
        let tab = try TabFlight()
        defer { tab.window.isHidden = true }
        tab.dock.move(toHome: false)
        let image = try tab.reverse(at: 0.2)
        let replacement = UIImageView(frame: tab.mini.frame)
        tab.mini.removeFromSuperview()
        tab.glass.contentView.addSubview(replacement)
        tab.dock.attach(tab.bar, artwork: replacement) { [weak tab] in tab?.source = $0 }
        XCTAssertNil(image.superview)
        tab.check(home: true)
        tab.dock.updateCircle(tab.disc.artwork)
        XCTAssertFalse(tab.dock.isTravelling)
        tab.dock.move(toHome: false)
        XCTAssertEqual(replacement.alpha, 0)
        try tab.complete()
        XCTAssertEqual(replacement.alpha, 1)
        tab.check(home: false)
    }

    #if AURALIVA_DIAGNOSTICS
    @MainActor func testIsolatedMiniWaitsForFlightAndReversesBeforeRing() throws {
        let tab = try TabFlight()
        let monitor = AnimationDiagnostics.shared
        let previous = monitor.isolateHomeBar
        defer { monitor.isolateHomeBar = previous; tab.window.isHidden = true }
        tab.dock.move(toHome: false)
        try tab.complete()
        monitor.isolateHomeBar = true
        tab.dock.move(toHome: true)
        XCTAssertFalse(tab.bar.isHidden) // no replacement image yet
        XCTAssertFalse(tab.bar.isUserInteractionEnabled)
        tab.dock.move(toHome: false)
        tab.check(home: false, isolated: true)

        tab.dock.move(toHome: true)
        tab.dock.updateCircle(tab.disc.artwork)
        tab.checkIsolatedFlight()
        let image = try tab.reverse(at: 0.2, isolated: true)
        tab.checkIsolatedFlight()
        try tab.complete()
        XCTAssertNil(image.superview)
        tab.check(home: false, isolated: true)
    }

    @MainActor func testIsolatedReentryKeepsTheSameGroupUntilTheMiniReturns() throws {
        let tab = try TabFlight()
        let monitor = AnimationDiagnostics.shared
        let previous = monitor.isolateHomeBar
        defer { monitor.isolateHomeBar = previous; tab.window.isHidden = true }
        tab.dock.move(toHome: false)
        try tab.complete()
        monitor.isolateHomeBar = true
        tab.dock.move(toHome: true)
        tab.dock.updateCircle(tab.disc.artwork)
        let incoming = try XCTUnwrap(tab.window.subviews.last as? UIImageView)
        let target = tab.disc.convert(tab.disc.bounds, to: tab.window)
        tab.dock.followIncomingCover(incoming, frame: target.offsetBy(dx: 0, dy: 25))
        XCTAssertEqual(incoming.alpha, 0)
        XCTAssertFalse(tab.disc.inFlight)
        XCTAssertTrue(tab.disc.isUserInteractionEnabled)
        XCTAssertTrue(tab.disc.isAccessibilityElement)
        tab.checkIsolatedFlight()
        try tab.complete()
        tab.check(home: true, isolated: true)

        tab.dock.move(toHome: false)
        tab.checkIsolatedFlight()
        monitor.isolateHomeBar = false
        let image = try tab.reverse(at: 0.2, isolated: true)
        XCTAssertNil(tab.dock.animator)
        tab.bar.isHidden = false // simulate a native presentation before reconfiguration
        tab.dock.attach(tab.bar, artwork: tab.mini) { [weak tab] in tab?.source = $0 }
        tab.checkIsolatedFlight()
        tab.dock.updateCircle(tab.disc.artwork)
        tab.checkIsolatedFlight()
        try tab.complete()
        XCTAssertNil(image.superview)
        tab.check(home: true, isolated: true)
        tab.dock.move(toHome: false)
        tab.checkIsolatedFlight()
        try tab.complete()
        tab.check(home: false, isolated: true)

        tab.dock.move(toHome: true)
        tab.dock.updateCircle(tab.disc.artwork)
        XCTAssertEqual(tab.mini.alpha, 0)
        try tab.complete()
        tab.check(home: true)
    }
    #endif

    func testLocalProfileRoundTripAndInvalidPhoto() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try HomeProfile.read(from: url), HomeProfile())
        let profile = HomeProfile(name: "  Home 🎧  ", avatar: Data([1, 2]))
        try profile.write(to: url)
        XCTAssertThrowsError(try HomeProfile.thumbnail(Data([1, 2])))
        let restored = try HomeProfile.read(from: url)
        XCTAssertEqual(restored.name, "Home 🎧")
        XCTAssertEqual(restored.avatar, profile.avatar)
        XCTAssertThrowsError(try HomeProfile(name: "Another").write(to: url.appendingPathComponent("child")))
        XCTAssertEqual(try HomeProfile.read(from: url), restored)
        try HomeProfile(name: "  ").write(to: url)
        XCTAssertEqual(try HomeProfile.read(from: url).displayName, appText("听友"))
    }
}
