import XCTest

final class PlayerTransitionPerformanceTests: XCTestCase {
    func testFrontPlayerReturnsToSamePopupInBothPlacements() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-scrollableScreenshotLibrary", "-frontPlayer"]
        app.launchInChinese()
        app.openLibrary()
        let songs = app.buttons["歌曲"]
        XCTAssertTrue(songs.waitForExistence(timeout: 20))
        songs.tap()
        let elements = app.windows.descendants(matching: .any)
        let list = elements["songs-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        let controls = elements.matching(identifier: "mini.playPause")
        let play = controls.firstMatch
        let next = app.buttons["mini.next"].firstMatch
        let close = app.buttons["player.dismiss"].firstMatch
        let title = miniTitle(in: app)
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 5), next.debugDescription)
        XCTAssertEqual(elements.matching(identifier: "mini-player").count, 0)
        let restingY = play.frame.midY
        for compact in [false, true] {
            if compact {
                list.swipeUp()
                let inline = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    play.exists && play.frame.midY > restingY && self.miniControlFrame(in: app)?.width == 44
                }, object: nil)
                wait(for: [inline], timeout: 5)
            }
            XCTAssertEqual(controls.count, 1)
            XCTAssertTrue(title.isHittable)
            let group = try XCTUnwrap(miniControlFrame(in: app))
            XCTAssertEqual(group.width, compact ? 44 : 88)
            let before = play.frame
            let beforeTitle = title.frame
            XCTAssertTrue(isValidMiniFrame(before))
            XCTAssertTrue(isValidMiniFrame(beforeTitle))
            title.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertTrue(play.waitForExistence(timeout: 5))
            XCTAssertEqual(controls.count, 1)
            let returned = try XCTUnwrap(miniControlFrame(in: app))
            XCTAssertEqual(returned, group)
            XCTAssertTrue(play.isHittable)
            if compact {
                if next.exists { XCTAssertLessThan(returned.maxX, next.frame.midX) }
            } else {
                XCTAssertTrue(next.isHittable)
                XCTAssertTrue(returned.contains(CGPoint(x: next.frame.midX, y: next.frame.midY)))
            }
            XCTAssertEqual(elements.matching(identifier: "mini-player").count, 0)
            XCTAssertEqual(before.midY, play.frame.midY, accuracy: 1)
            XCTAssertEqual(before.height, play.frame.height, accuracy: 1)
            XCTAssertEqual(beforeTitle.midY, title.frame.midY, accuracy: 1)
            XCTAssertEqual(beforeTitle.height, title.frame.height, accuracy: 1)
        }
        // A stale next button must not skip a track when its reported center
        // is tapped. The underlying popup may itself open at that point.
        if next.exists {
            let frame = next.frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            if close.exists {
                close.tap()
                XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            }
            XCTAssertTrue(title.label.contains("Apologize"), title.debugDescription)
        }
        let search = app.librarySearchTab
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertTrue(search.isHittable)
        XCTAssertGreaterThan(search.frame.minX, play.frame.midX)
        XCTAssertEqual(search.frame.midY, play.frame.midY, accuracy: 5)
        app.tapTab(search)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
    }

    // FrontAM collapses the skip slot to zero. iOS 27 still reports a
    // hittable 44 pt button overlapping Play (run 52281337286). Read the
    // actual HStack bounds from the same snapshot as the play button.
    private func miniControlFrame(in app: XCUIApplication) -> CGRect? {
        let toolbar = app.toolbars.containing(.button, identifier: "mini.playPause").firstMatch
        guard let root = try? toolbar.snapshot() else { return nil }
        var stack = [root]
        while let node = stack.popLast() {
            if node.children.contains(where: { $0.identifier == "mini.playPause" }) { return node.frame }
            stack.append(contentsOf: node.children)
        }
        return nil
    }

    private func miniTitle(in app: XCUIApplication) -> XCUIElement {
        // LNPopup may expose the combined accessibility label instead of the SwiftUI title.
        return app.windows.descendants(matching: .any).matching(NSPredicate(format:
            "identifier == %@ OR (label CONTAINS %@ AND (label CONTAINS %@ OR label CONTAINS %@))",
            "mini.trackTitle", "Apologize", "迷你播放器", "MiniPlayer")).firstMatch
    }

    func testBothPlayerStarsToggleFavoritesInPlaceAndKeepPins() {
        continueAfterFailure = false
        for front in [true, false] {
            let app = XCUIApplication()
            app.launchArguments = ["-screenshotMode", "-searchScreenshotLibrary"]
            if front { app.launchArguments.append("-frontPlayer") }
            app.launchInChinese()
            app.openLibrary()
            let star: XCUIElement
            let close: XCUIElement
            if front {
                let mini = miniTitle(in: app)
                XCTAssertTrue(mini.waitForExistence(timeout: 5))
                mini.tap()
                star = app.buttons["收藏"].firstMatch
                close = app.buttons["player.dismiss"].firstMatch
            } else {
                let player = presentSettledPlayer(in: app)
                star = player.buttons["收藏"].firstMatch
                close = player.buttons["收起播放器"]
            }
            XCTAssertTrue(star.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertTrue(star.isEnabled)
            let frame = star.frame
            star.tap()
            let undo = app.buttons["取消收藏"].firstMatch
            XCTAssertTrue(undo.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(undo.frame.midX, frame.midX, accuracy: 1)
            XCTAssertEqual(undo.frame.midY, frame.midY, accuracy: 1)
            XCTAssertEqual(undo.frame.height, frame.height, accuracy: 1)
            undo.tap()
            XCTAssertTrue(star.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(star.frame.midX, frame.midX, accuracy: 1)
            XCTAssertEqual(star.frame.midY, frame.midY, accuracy: 1)
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            app.tapTab(app.tabBars.buttons["置顶"])
            let list = app.descendants(matching: .any)["collection-list"]
            XCTAssertTrue(list.staticTexts["Apologize"].waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    func testFrontQualityChangesInPlaceWithTheSameSong() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-qualityVersionFixture", "-frontPlayer"]
        app.launchInChinese()
        app.openLibrary()
        let mini = miniTitle(in: app)
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        mini.tap()
        let badge = app.buttons["player.audioQuality"].firstMatch
        XCTAssertTrue(badge.wait(for: \.isHittable, toEqual: true, timeout: 5))
        badge.tap()

        let alac = app.buttons["player.audioQuality.version.lossless-96000-24"]
        let atmos = app.buttons["player.audioQuality.version.lossy-4-48000-0"]
        let title = app.staticTexts["player.audioQuality.title"]
        let detail = app.staticTexts["player.audioQuality.detail"]
        XCTAssertTrue(alac.isSelected)
        XCTAssertFalse(atmos.isSelected)
        XCTAssertEqual(title.label, "Lossless")
        XCTAssertTrue(detail.label.hasPrefix("ALAC · 24-bit / 96.0 kHz"))
        let frames = [alac.frame, atmos.frame]

        for (choice, other, label, spec) in [
            (atmos, alac, "Dolby Atmos", "Dolby Atmos · E-AC-3 · 48.0 kHz"),
            (alac, atmos, "Lossless", "ALAC · 24-bit / 96.0 kHz")
        ] {
            choice.tap()
            XCTAssertTrue(choice.isSelected)
            XCTAssertFalse(other.isSelected)
            XCTAssertEqual(title.label, label)
            XCTAssertTrue(detail.label.hasPrefix(spec), detail.label)
            for (row, frame) in zip([alac, atmos], frames) {
                XCTAssertEqual(row.frame.minY, frame.minY, accuracy: 1)
                XCTAssertEqual(row.frame.height, frame.height, accuracy: 1)
            }
        }
    }

    private func openFrontLyrics(in app: XCUIApplication) -> XCUIElement {
        let title = miniTitle(in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        XCTAssertTrue(app.buttons["player.dismiss"].firstMatch.waitForExistence(timeout: 5))
        let cover = app.buttons["player.header.artwork"].firstMatch
        // FrontAM keeps the transparent header in the accessibility tree at
        // the album title while showing artwork. Test the page selector itself.
        if !lyricsButton(in: app).isSelected { showLyrics(in: app) }
        XCTAssertTrue(cover.wait(for: \.isHittable, toEqual: true, timeout: 5), cover.debugDescription)
        XCTAssertLessThan(cover.frame.midY, app.frame.midY)
        return cover
    }

    private func lyricsButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "歌词", "Lyrics")).firstMatch
    }

    private func showLyrics(in app: XCUIApplication) {
        let lyrics = lyricsButton(in: app)
        XCTAssertTrue(lyrics.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        lyrics.tap()
        XCTAssertTrue(lyrics.isSelected, lyrics.debugDescription)
    }

    func testFrontLyricsHeaderDismissesFromCoverTitleAndActions() {
        assertFrontHeaderDismissal { self.openFrontLyrics(in: $0) }
    }

    func testFrontQueueHeaderDismissesFromCoverTitleAndActions() {
        assertFrontHeaderDismissal { app in
            let title = self.miniTitle(in: app)
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            title.tap()
            XCTAssertTrue(app.buttons["player.dismiss"].firstMatch.waitForExistence(timeout: 5))
            let queue = app.buttons.matching(NSPredicate(
                format: "(label == %@ OR label == %@) AND identifier != %@", "继续播放", "Up Next", "mini.queue"
            )).firstMatch
            XCTAssertTrue(queue.waitForExistence(timeout: 5))
            if !queue.isSelected { queue.tap() }
            XCTAssertTrue(queue.isSelected, queue.debugDescription)
            let cover = app.buttons["player.header.artwork"].firstMatch
            XCTAssertTrue(cover.wait(for: \.isHittable, toEqual: true, timeout: 5), cover.debugDescription)
            XCTAssertLessThan(cover.frame.midY, app.frame.midY)
            return cover
        }
    }

    private func assertFrontHeaderDismissal(openHeader: (XCUIApplication) -> XCUIElement) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-lyricsScreenshotLibrary", "-frontPlayer"]
        app.launchInChinese()
        app.openLibrary()
        let close = app.buttons["player.dismiss"].firstMatch
        var prior: CGRect?
        for column in 0..<3 {
            let header = openHeader(app).frame
            XCTAssertTrue(isValidMiniFrame(header))
            if let prior {
                XCTAssertEqual(header.height, prior.height, accuracy: 1)
                XCTAssertEqual(header.midY, prior.midY, accuracy: 1)
            }
            prior = header
            let x = [header.midX - app.frame.minX, app.frame.width * 0.5, app.frame.width * 0.9][column]
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x, dy: header.midY - app.frame.minY))
            start.press(forDuration: 0, thenDragTo: start.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.55)),
                        withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertTrue(close.waitForNonExistence(timeout: 5), "Header column \(column)")
            XCTAssertTrue(miniTitle(in: app).waitForExistence(timeout: 5))
        }
    }

    func testFrontShortSwipeAndLyricsHitRegions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-lyricsScreenshotLibrary", "-frontPlayer"]
        app.launchInChinese()
        app.openLibrary()
        let mini = miniTitle(in: app)
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        mini.tap()
        XCTAssertTrue(app.buttons["player.dismiss"].firstMatch.waitForExistence(timeout: 5))

        func swipe(from start: XCUICoordinate, by distance: CGFloat) {
            // At 250 pt/s, UIKit delivered just 104.67 of the 122 points
            // to the pan recognizer (52281337286, trigger 103.4). Keep the
            // same short path and use finer steps, well below flick velocity.
            start.press(forDuration: 0, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)),
                        withVelocity: XCUIGestureVelocity(rawValue: 100), thenHoldForDuration: 0)
        }
        func expectTrack(_ title: String) {
            let track = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
            XCTAssertTrue(track.waitForExistence(timeout: 5), title)
        }

        // 122 points is below FrontAM's previous 200-point threshold.
        let artwork = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.32))
        swipe(from: artwork, by: -122)
        expectTrack("Stop and Stare")
        swipe(from: artwork, by: -122)
        expectTrack("Mercy")
        showLyrics(in: app)
        let cover = app.buttons["player.header.artwork"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        let original = cover.frame
        let margin = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.42))
        swipe(from: margin, by: -122)
        expectTrack("Mercy")
        let title = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.5, dy: original.midY - app.frame.minY - 8))
        swipe(from: title, by: -122)
        expectTrack("Good Life")
        swipe(from: cover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), by: 122)
        expectTrack("Mercy")
        XCTAssertEqual(cover.frame.midY, original.midY, accuracy: 1)
        XCTAssertEqual(cover.frame.height, original.height, accuracy: 1)
    }

    func testFrontLyricsCoverAndArtistStillReceiveTaps() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-lyricsScreenshotLibrary", "-frontPlayer"]
        app.launchInChinese()
        app.openLibrary()
        let cover = openFrontLyrics(in: app)
        let before = cover.frame
        cover.tap()
        XCTAssertFalse(lyricsButton(in: app).isSelected)
        XCTAssertTrue(cover.wait(for: \.isHittable, toEqual: false, timeout: 5), cover.debugDescription)
        XCTAssertTrue(app.buttons["player.dismiss"].firstMatch.exists)
        showLyrics(in: app)
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        XCTAssertEqual(cover.frame.midY, before.midY, accuracy: 1)
        XCTAssertEqual(cover.frame.height, before.height, accuracy: 1)
        let artist = try XCTUnwrap(app.buttons.matching(identifier: "OneRepublic").allElementsBoundByIndex
            .first { $0.isHittable && abs($0.frame.midY - cover.frame.midY) < cover.frame.height / 2 })
        XCTAssertTrue(artist.isHittable)
        artist.tap()
        let album = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "前往专辑")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 5))
    }

    func testSettledPresentationIncludesNativeControlsAfterReopening() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        for _ in 0..<2 {
            let player = presentSettledPlayer(in: app)
            XCTAssertTrue(player.descendants(matching: .any)["player-route-picker"].waitForExistence(timeout: 5))
            player.buttons["收起播放器"].tap()
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: player)
            wait(for: [closed], timeout: 8)
        }
    }

    func testColdPlayerPresentationHitches() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Hitch metrics require iOS 26") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        // Hitch and CPU harvest read the process that was running when
        // measurement started. Launching again inside the block replaces it.
        // On the simulator both archives stay empty after the animation
        // finishes (runs 43255604064 and 43270141912) and harvest asserts
        // `_data`. The cold open still runs there. Hitches are recorded on device.
        app.launchInChinese()
        app.openLibrary()
        #if targetEnvironment(simulator)
        for _ in 0..<3 {
            let player = presentSettledPlayer(in: app)
            player.buttons["收起播放器"].tap()
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: player)
            wait(for: [closed], timeout: 8)
        }
        #else
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        options.invocationOptions = [.manuallyStart]
        measure(metrics: [XCTHitchMetric(application: app), XCTCPUMetric(application: app), XCTClockMetric()],
                options: options) {
            let frame = stableMiniFrame(in: app)
            let player = app.descendants(matching: .any)["now-playing"]
            startMeasuring()
            let openedAt = sendTap(frame, in: app)
            waitUntilSettled(player, openedAt: openedAt)
            stopMeasuring()
            // A full close unmounts the card, so the next open is cold again.
            // The process stays up until measure returns and harvest finishes.
            player.buttons["收起播放器"].tap()
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: player)
            wait(for: [closed], timeout: 8)
        }
        #endif
        app.terminate()
    }

    /// The accessory reports a title before its screen frame is usable, and
    /// that title's accessibility activation point misses the open control.
    /// Screenshot coverage taps the stable frame's center for the same reason.
    /// The 8s settle budget starts at the tap.
    private func presentSettledPlayer(in app: XCUIApplication, file: StaticString = #filePath,
                                      line: UInt = #line) -> XCUIElement {
        let player = app.descendants(matching: .any)["now-playing"]
        let openedAt = sendTap(stableMiniFrame(in: app, file: file, line: line), in: app)
        waitUntilSettled(player, openedAt: openedAt)
        return player
    }

    private func sendTap(_ frame: CGRect, in app: XCUIApplication) -> Date {
        let openedAt = Date()
        tap(frame, in: app)
        return openedAt
    }

    private func waitUntilSettled(_ player: XCUIElement, openedAt: Date) {
        let settled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND value == %@", "已展开"),
            object: player.buttons["收起播放器"])
        let remaining = 8 - Date().timeIntervalSince(openedAt)
        wait(for: [settled], timeout: max(0, remaining))
    }

    private func tap(_ frame: CGRect, in app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.minX + frame.width * 0.5, dy: frame.minY + frame.height * 0.5))
            .tap()
    }

    private func stableMiniFrame(in app: XCUIApplication, file: StaticString = #filePath,
                                 line: UInt = #line) -> CGRect {
        let mini = app.windows.descendants(matching: .any)
            .matching(identifier: "mini-player").firstMatch
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        while ProcessInfo.processInfo.systemUptime < deadline {
            if mini.exists {
                let first = mini.frame
                if isValidMiniFrame(first) {
                    Thread.sleep(forTimeInterval: 0.25)
                    if mini.frame == first { return first }
                }
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("Mini accessory must have a finite, nonempty, stable frame", file: file, line: line)
        return .zero
    }

    private func isValidMiniFrame(_ frame: CGRect) -> Bool {
        frame.origin.x.isFinite && frame.origin.y.isFinite
            && frame.width.isFinite && frame.height.isFinite
            && frame.width > 0 && frame.height > 0
    }
}
