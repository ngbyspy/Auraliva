import XCTest

final class HomeInteractionTests: XCTestCase {
    private func launch(front: Bool, extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"] + (front ? ["-frontPlayer"] : []) + extra
        app.launchInChinese()
        return app
    }

    func testFrontHomeRoundTripFromBothSidesAndBothTabs() {
        checkHomeRoundTrip(front: true)
    }

    func testHomeBubbleSliderKeepsItsFrameAndAppVolume() throws {
        let app = launch(front: true)
        app.openLibrary()
        app.buttons["更多"].firstMatch.tap()
        app.buttons["设置"].firstMatch.tap()
        let slider = app.sliders["settings.homeBubbleMotion"].firstMatch
        let volume = app.sliders["settings.appVolume"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        if !slider.isHittable { app.swipeUp() }
        XCTAssertTrue(slider.isHittable)
        let track = slider.frame
        let volumeValue = try XCTUnwrap(volume.value as? String)
        slider.adjust(toNormalizedSliderPosition: 0)
        let still = try XCTUnwrap(slider.value as? String)
        slider.adjust(toNormalizedSliderPosition: 1)
        XCTAssertNotEqual(slider.value as? String, still)
        XCTAssertEqual(slider.frame.minY, track.minY, accuracy: 1)
        XCTAssertEqual(slider.frame.height, track.height, accuracy: 1)
        XCTAssertEqual(slider.frame.width, track.width, accuracy: 1)
        XCTAssertEqual(volume.value as? String, volumeValue)
        slider.adjust(toNormalizedSliderPosition: 0.5)
    }

    func testOriginalHomeRoundTripFromBothSidesAndBothTabs() {
        checkHomeRoundTrip(front: false)
    }

    func testEmptyHomeHasImportAndNoPlayer() {
        let app = launch(front: true, extra: ["-emptyHomeFixture"])
        let add = app.buttons["home.import"]
        let profile = app.buttons["home.profile"]
        let empty = app.descendants(matching: .any)["mini.empty"].firstMatch
        // Profile loading and the initial library layout complete independently.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            add.exists && add.isHittable && profile.exists && profile.isHittable
        }, object: nil)
        wait(for: [ready], timeout: 8)
        XCTAssertFalse(app.buttons["home.current"].exists)
        XCTAssertFalse(app.buttons["home.song.0"].exists)
        XCTAssertFalse(empty.exists)
        app.openLibrary()
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        app.tapTab(app.tabBars.buttons["主页"])
        checkFrontHandoff(to: add, from: empty, timeout: 6)
    }

    private func checkFrontHandoff(to target: XCUIElement, from source: XCUIElement, timeout: TimeInterval) {
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            target.exists && target.isHittable && !source.exists
        }, object: nil)
        wait(for: [landed], timeout: timeout)
    }

    func testFrontFirstSongShortPullCancelsAndLongPullReturnsToUpperRight() {
        let app = launch(front: true, extra: ["-unselectedHomeFixture"])
        let source = app.buttons["home.song.1"]
        XCTAssertTrue(source.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let label = source.label
        let target = source.frame
        XCTAssertFalse(app.buttons["home.current"].exists)
        source.tap()
        let handle = app.buttons["player.dismiss"].firstMatch
        XCTAssertTrue(handle.wait(for: \.isHittable, toEqual: true, timeout: 6))
        let resting = handle.frame
        let from = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 36)),
                   withVelocity: 100, thenHoldForDuration: 0.25)
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            handle.isHittable && abs(handle.frame.midY - resting.midY) < 1
        }, object: nil)
        wait(for: [returned], timeout: 5)
        let obscured = app.buttons["home.current"]
        XCTAssertFalse(obscured.exists && obscured.isHittable)
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78)),
                   withVelocity: 1100, thenHoldForDuration: 0)
        XCTAssertTrue(handle.waitForNonExistence(timeout: 6))
        let current = app.buttons["home.current"]
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(current.label, label)
        XCTAssertEqual(current.frame.midX, target.midX, accuracy: 28)
        XCTAssertEqual(current.frame.midY, target.midY, accuracy: 28)
        XCTAssertFalse(app.buttons["mini.playPause"].exists)
    }

    private func checkHomeRoundTrip(front: Bool) {
        let app = launch(front: front)
        let nodes = app.descendants(matching: .any)
        let current = app.buttons["home.current"].firstMatch
        let profile = app.buttons["home.profile"].firstMatch
        let mini = nodes[front ? "mini.playPause" : "mini-player"].firstMatch
        let close = app.buttons[front ? "player.dismiss" : "收起播放器"].firstMatch
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertTrue(current.label.contains("Apologize"))
        XCTAssertFalse(mini.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "home.current").count, 1)
        let original = current.frame
        let person = profile.frame
        XCTAssertLessThan(original.midX, person.midX)
        XCTAssertGreaterThan(original.midY, person.midY)
        current.tap()
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 6))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(current.value as? String, "已暂停")
        XCTAssertEqual(current.frame.midX, original.midX, accuracy: 28)
        XCTAssertEqual(current.frame.midY, original.midY, accuracy: 28)

        let upper = app.buttons["home.song.1"].firstMatch
        let target = upper.frame
        let title = upper.label
        XCTAssertGreaterThan(target.midX, person.midX)
        XCTAssertLessThan(target.midY, person.midY)
        upper.tap()
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 6))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(current.label, title)
        XCTAssertEqual(current.frame.midX, target.midX, accuracy: 28)
        XCTAssertEqual(current.frame.midY, target.midY, accuracy: 28)
        XCTAssertEqual(current.frame.width, target.width, accuracy: 0.5)
        XCTAssertEqual(current.value as? String, "正在播放")
        XCTAssertEqual(profile.frame.midY, person.midY, accuracy: 1)
        XCTAssertFalse(mini.exists)

        for tab in [app.tabBars.buttons["资料库"], app.librarySearchTab] {
            app.tapTab(tab)
            if front {
                checkFrontHandoff(to: mini, from: current, timeout: 5)
            } else {
                XCTAssertTrue(mini.waitForExistence(timeout: 5))
            }
            XCTAssertEqual(nodes.matching(identifier: front ? "mini.playPause" : "mini-player").count, 1)
            XCTAssertFalse(current.exists)
            app.tapTab(app.tabBars.buttons["主页"])
            if front {
                checkFrontHandoff(to: current, from: mini, timeout: 6)
            } else {
                XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 6))
            }
            XCTAssertEqual(current.label, title)
            XCTAssertEqual(current.value as? String, "正在播放")
            XCTAssertFalse(mini.exists)
        }
    }

    func testHomeEditCancelAndSaveKeepTheLayout() {
        let app = launch(front: true, extra: ["-resetHomeFixture"])
        let profile = app.buttons["home.profile"].firstMatch
        XCTAssertTrue(profile.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let original = profile.frame
        let label = profile.label
        for save in [false, true] {
            profile.tap()
            let field = app.textFields["home.name"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText("Echo")
            app.buttons[save ? "home.save" : "取消"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            XCTAssertEqual(profile.label, save ? "Echo" : label)
            XCTAssertEqual(profile.frame.midY, original.midY, accuracy: 1)
            XCTAssertEqual(profile.frame.height, original.height, accuracy: 1)
        }
        app.terminate()
        let relaunched = launch(front: true)
        let restored = relaunched.buttons["home.profile"].firstMatch
        XCTAssertTrue(restored.wait(for: \.label, toEqual: "Echo", timeout: 8))
    }
}
