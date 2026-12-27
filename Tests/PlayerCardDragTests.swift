import UIKit
import XCTest
@testable import Auraliva

/// The pull moves the full-width card straight down with the finger, as in
/// Music; the system zoom it replaced shrank the page while it was pulled.
@MainActor final class PlayerCardDragTests: XCTestCase {
    func testCoverAndCardJoinAtBothEndpointsEvenWhenPulled() {
        let mini = CGRect(x: 14, y: 686, width: 352, height: 56)
        let full = CGRect(x: 0, y: 130, width: 380, height: 844)
        let thumbnail = CGRect(x: 26, y: 698, width: 32, height: 32)
        let artwork = CGRect(x: 50, y: 245, width: 280, height: 280)
        let curve = PlayerMorph(mini: mini, full: full, thumbnail: thumbnail, artwork: artwork, closing: true)
        XCTAssertEqual(curve.card(at: 0), mini)
        XCTAssertEqual(curve.card(at: 1), full)
        XCTAssertEqual(curve.cover(at: 0), thumbnail)
        XCTAssertEqual(curve.cover(at: 1), artwork)
        let line = (thumbnail.midY + artwork.midY) / 2
        XCTAssertGreaterThan(curve.cover(at: 0.5).midY, line)
        let open = PlayerMorph(mini: mini, full: full, thumbnail: thumbnail, artwork: artwork, closing: false)
        XCTAssertLessThan(open.cover(at: 0.5).midY, curve.cover(at: 0.5).midY)
        var previous = CGFloat.zero
        for step in 0...120 {
            let p = PlayerMorph.progress(CGFloat(step) / 120)
            XCTAssertTrue(p >= previous && p <= 1)
            XCTAssertLessThanOrEqual(curve.cover(at: p).midY, curve.cover(at: previous).midY)
            previous = p
        }
        XCTAssertEqual(previous, 1, accuracy: 0.00001)
    }

    func testCompactAndExpandedAccessoryUseMeasuredCoverPositions() {
        for side in [CGFloat(24), 32] {
            let slot = CGSize(width: 262, height: side == 24 ? 36 : 56)
            let rect = CGRect(x: 12, y: (slot.height - side) / 2, width: side, height: side)
            let layout = MiniCoverLayout(rect: rect, size: slot)
            let result = layout.frame(in: CGRect(x: 0, y: 0, width: 270, height: slot.height))
            XCTAssertEqual(result, rect.offsetBy(dx: 4, dy: 0))
            XCTAssertNil(layout.frame(in: .zero))
        }
    }

    func testScrollMustAlreadyBeAtTopToDismiss() {
        let (view, drag) = card()
        let scroll = UIScrollView(frame: view.bounds)
        scroll.contentSize = CGSize(width: view.bounds.width, height: view.bounds.height * 2)
        view.addSubview(scroll)
        scroll.contentOffset.y = 56
        XCTAssertFalse(drag.acceptsPull(from: scroll))
        scroll.contentOffset.y = -scroll.adjustedContentInset.top
        XCTAssertTrue(drag.acceptsPull(from: scroll))
        XCTAssertFalse(drag.acceptsPull(from: UISlider()))
    }

    private func card() -> (UIView, PlayerCardDrag) {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let card = UIView(frame: host.bounds)
        host.addSubview(card)
        return (card, PlayerCardDrag(card: card))
    }

    func testPullMovesTheWholeCardDownWithoutShrinking() {
        let (card, drag) = card()
        drag.update(translation: 120)
        XCTAssertEqual(card.frame, CGRect(x: 0, y: 120, width: 390, height: 844))
        XCTAssertGreaterThan(card.layer.cornerRadius, 0)
        drag.update(translation: 300)
        XCTAssertEqual(card.frame, CGRect(x: 0, y: 300, width: 390, height: 844))
    }

    func testPushingAboveTheRestingPositionKeepsTheCardInPlace() {
        let (card, drag) = card()
        drag.update(translation: -80)
        XCTAssertEqual(card.frame, CGRect(x: 0, y: 0, width: 390, height: 844))
        XCTAssertEqual(card.layer.cornerRadius, 0)
    }

    func testShortSlowReleaseSpringsBackAndLongOrFastReleaseCloses() {
        let (card, drag) = card()
        drag.update(translation: 100)
        XCTAssertFalse(drag.end(translation: 100, velocity: 50))
        XCTAssertEqual(card.transform, .identity, "the spring targets the resting position")
        XCTAssertTrue(drag.end(translation: 260, velocity: 0))
        XCTAssertTrue(drag.end(translation: 60, velocity: 1200), "a flick closes")
        XCTAssertFalse(drag.end(translation: 400, velocity: -600), "flicking back up keeps it open")
    }

    /// A slow release closes only past a quarter of the card's height
    /// (211 pt on an 844 pt screen); a quick flick closes from anywhere.
    func testSlowReleaseClosesOnlyPastAQuarterOfTheCard() {
        XCTAssertFalse(PlayerCardDrag.closes(offset: 160, velocity: 500, height: 844))
        XCTAssertFalse(PlayerCardDrag.closes(offset: 210, velocity: 0, height: 844))
        XCTAssertTrue(PlayerCardDrag.closes(offset: 212, velocity: 0, height: 844))
        XCTAssertFalse(PlayerCardDrag.closes(offset: 40, velocity: 900, height: 844))
        XCTAssertTrue(PlayerCardDrag.closes(offset: 40, velocity: 901, height: 844))
    }
}
