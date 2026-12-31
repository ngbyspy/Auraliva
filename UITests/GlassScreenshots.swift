import XCTest
import UIKit

extension XCUIApplication {
    func launchInChinese() {
        launchArguments += ["-auralivaLanguage", "zh-Hans"]
        launch()
    }

    func openLibrary(_ title: String = "资料库") {
        let library = tabBars.buttons[title]
        XCTAssertTrue(library.waitForExistence(timeout: 20))
        tapTab(library)
    }

    var librarySearchTab: XCUIElement {
        buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "搜索", "Search")).firstMatch
    }

    /// Tap a tab at its recorded frame center. On the iOS 27 simulator the
    /// tab's accessibility activation point selects the neighbouring tab
    /// (run 52265515136: tapping 收藏 opened 歌单, tapping 搜索 opened 收藏).
    /// The recorded frame still matches the visible tab. A minimized tab bar
    /// exposes only the selected tab and Search; tap the collapsed selected
    /// tab once to expand it before looking for the requested tab.
    func tapTab(_ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        if !button.exists {
            let collapsed = tabBars.buttons.matching(NSPredicate(format: "value == %@", "Collapsed")).firstMatch
            if collapsed.exists {
                tapFrameCenter(collapsed, file: file, line: line)
            }
        }
        XCTAssertTrue(button.exists, "Tab must exist", file: file, line: line)
        tapFrameCenter(button, file: file, line: line)
        XCTAssertTrue(button.isSelected, "Tapped the wrong tab: \(button.label)", file: file, line: line)
    }

    private func tapFrameCenter(_ element: XCUIElement, file: StaticString, line: UInt) {
        let frame = element.frame
        XCTAssertTrue(frame.origin.x.isFinite && frame.origin.y.isFinite
                      && frame.width.isFinite && frame.height.isFinite
                      && frame.width > 0 && frame.height > 0,
                      "Element must have a finite, nonempty frame", file: file, line: line)
        coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    /// Keep the original eight-second hit test. The subsequent single tap and
    /// filtering both have to work; a nonempty accessibility frame is insufficient.
    func tapSearchField(_ field: XCUIElement, _ message: String = "",
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 8),
                      "\(message) \(field.debugDescription)", file: file, line: line)
        tapFrameCenter(field, file: file, line: line)
    }
}

final class GlassScreenshots: XCTestCase {
    func testHomeOpensFirstAndPlaylistsLeadTheLibrary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        let tabs = app.tabBars.buttons
        let home = tabs["主页"]
        let library = tabs["资料库"]
        let favorites = tabs["置顶"]
        XCTAssertTrue(home.waitForExistence(timeout: 20))
        XCTAssertTrue(home.isSelected)
        XCTAssertTrue(library.exists)
        XCTAssertTrue(favorites.exists)
        XCTAssertTrue(app.librarySearchTab.exists)
        XCTAssertLessThan(home.frame.midX, library.frame.midX)
        XCTAssertLessThan(library.frame.midX, favorites.frame.midX)
        XCTAssertLessThan(favorites.frame.midX, app.librarySearchTab.frame.midX)
        XCTAssertFalse(tabs["歌单"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["library-home"].exists)

        app.tapTab(library)
        let playlists = app.buttons["歌单"]
        let artists = app.buttons["艺术家"]
        XCTAssertTrue(playlists.isHittable)
        XCTAssertLessThan(playlists.frame.maxY, artists.frame.midY)
        let slot = playlists.frame
        playlists.tap()
        XCTAssertTrue(app.buttons["playlist-深夜"].waitForExistence(timeout: 8))
        XCTAssertTrue(library.isSelected)
        app.tapTab(home)
        XCTAssertFalse(app.buttons["playlist-深夜"].exists)
        app.tapTab(library)
        XCTAssertTrue(app.buttons["playlist-深夜"].isHittable)
        app.navigationBars.buttons["资料库"].tap()
        XCTAssertTrue(playlists.isHittable)
        XCTAssertEqual(playlists.frame.minY, slot.minY, accuracy: 0.5)
        XCTAssertEqual(playlists.frame.height, slot.height, accuracy: 0.5)
    }

    func testLanguageChangesAndPersistsFromSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-resetLanguageFixture"]
        app.launch()
        func chooseLanguage(more: String, settings: String, choice: String, done: String) {
            let menu = app.buttons[more].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            menu.tap()
            let entry = app.buttons[settings].firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 5))
            entry.tap()
            let picker = app.descendants(matching: .any)["settings.language"].firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            picker.tap()
            app.buttons[choice].firstMatch.tap()
            let close = app.buttons[done].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
        }
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 20))
        app.openLibrary("Library")
        XCTAssertTrue(app.buttons["Songs"].waitForExistence(timeout: 20))
        chooseLanguage(more: "More", settings: "Settings", choice: "简体中文", done: "完成")
        XCTAssertTrue(app.buttons["歌曲"].waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["主页"].waitForExistence(timeout: 20))
        app.openLibrary()
        XCTAssertTrue(app.buttons["歌曲"].waitForExistence(timeout: 20))
        chooseLanguage(more: "更多", settings: "设置", choice: "English", done: "Done")
        XCTAssertTrue(app.buttons["Songs"].waitForExistence(timeout: 5))
    }

    func testAppVolumeKeepsSliderInPlaceAndRemembersItsValue() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-appVolumeEnabled", "NO", "-appVolumePercent", "100"]
        app.launchInChinese()
        app.openLibrary()
        app.buttons["更多"].firstMatch.tap()
        app.buttons["设置"].firstMatch.tap()
        let toggle = app.switches["settings.appVolumeEnabled"].firstMatch
        let slider = app.sliders["settings.appVolume"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        XCTAssertFalse(slider.isEnabled)
        let row = toggle.frame
        let track = slider.frame
        func flip(_ enabled: Bool) {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            XCTAssertEqual(slider.isEnabled, enabled)
            XCTAssertEqual(toggle.frame.minY, row.minY, accuracy: 1)
            XCTAssertEqual(slider.frame.minY, track.minY, accuracy: 1)
            XCTAssertEqual(slider.frame.height, track.height, accuracy: 1)
            XCTAssertEqual(slider.frame.width, track.width, accuracy: 1)
        }
        flip(true)
        let full = try XCTUnwrap(slider.value as? String)
        slider.adjust(toNormalizedSliderPosition: 0.35)
        let quieter = try XCTUnwrap(slider.value as? String)
        XCTAssertNotEqual(quieter, full)
        flip(false)
        flip(true)
        XCTAssertEqual(slider.value as? String, quieter)
        slider.adjust(toNormalizedSliderPosition: 1)
        flip(false)
    }

    func testSearchBarSwitchKeepsSettingsRowInPlace() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        let menu = app.buttons["更多"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        let settings = app.buttons["设置"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let toggle = app.switches["settings.newSearchBar"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(toggle.isHittable)
        let before = toggle.frame
        let initial = try XCTUnwrap(toggle.value as? String)
        XCTAssertTrue(initial == "0" || initial == "1")
        for value in [initial == "0" ? "1" : "0", initial] {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            XCTAssertEqual(toggle.value as? String, value)
            XCTAssertEqual(toggle.frame.minY, before.minY, accuracy: 1)
            XCTAssertEqual(toggle.frame.height, before.height, accuracy: 1)
        }
    }

    func testSongsSearchFiltersPlaybackAndClears() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-searchScreenshotLibrary"]
        app.launchInChinese()
        app.openLibrary()
        let songs = app.buttons["歌曲"]
        XCTAssertTrue(songs.waitForExistence(timeout: 20))
        songs.tap()
        let list = app.descendants(matching: .any)["songs-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        save("songs-search-at-rest")
        list.swipeDown()
        save("songs-search-pulled-down")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        app.tapSearchField(search, "Pulling down must reveal the songs search field")
        let query = "stare  ONErepublic"
        search.typeText(query)
        XCTAssertTrue(list.staticTexts["Stop and Stare"].waitForExistence(timeout: 5))
        XCTAssertFalse(list.staticTexts["Apologize"].exists)
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: query.count))
        XCTAssertTrue(list.staticTexts["Apologize"].waitForExistence(timeout: 5))
        search.typeText(query + "\n")
        list.buttons["播放"].tap()
        let mini = try readyMini(in: app)
        XCTAssertTrue(mini.staticTexts["Stop and Stare"].waitForExistence(timeout: 5))
        try tapMini(in: app)
        let player = app.descendants(matching: .any)["now-playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 8))
        player.buttons["显示播放队列"].tap()
        let queue = player.scrollViews["now-playing-queue-scroll"]
        XCTAssertTrue(queue.waitForExistence(timeout: 5))
        XCTAssertTrue(queue.staticTexts["队列已播放完毕"].waitForExistence(timeout: 5))
        XCTAssertFalse(queue.staticTexts["Apologize"].exists)
        XCTAssertFalse(queue.staticTexts["Mercy"].exists)
        XCTAssertFalse(queue.staticTexts["Come Home"].exists)
    }

    func testGlobalSearchOpensPlaylistAndSearchesItsMembers() throws {
        try checkPlaylistSearchFromGlobalTab(newSearch: false)
    }

    func testGlobalSearchOpensPlaylistWithFrontAMSearch() throws {
        try checkPlaylistSearchFromGlobalTab(newSearch: true)
    }

    private func checkPlaylistSearchFromGlobalTab(newSearch: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-searchScreenshotLibrary",
                               "-frontSearchBarEnabled", newSearch ? "YES" : "NO"]
        app.launchInChinese()
        XCTAssertTrue(app.librarySearchTab.waitForExistence(timeout: 20))
        app.tapTab(app.librarySearchTab)
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("night BLUE")
        let playlist = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search-playlist-")).firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 5))
        playlist.tap()
        let detail = app.descendants(matching: .any)["playlist-detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        let prefix = newSearch ? "front-" : ""
        save(prefix + "playlist-search-at-rest")
        detail.swipeDown()
        save(prefix + "playlist-search-pulled-down")
        let pageSearch = app.searchFields.firstMatch
        app.tapSearchField(pageSearch, "Pulling down must reveal the playlist search field")
        XCTAssertEqual(app.searchFields.count, 1)
        pageSearch.typeText("Mercy")
        XCTAssertTrue(detail.staticTexts["Mercy"].waitForExistence(timeout: 5))
        XCTAssertFalse(detail.staticTexts["Apologize"].exists)
        XCTAssertTrue(detail.staticTexts["本地歌单 · 6 首歌曲"].exists)
        pageSearch.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        XCTAssertTrue(detail.staticTexts["Apologize"].waitForExistence(timeout: 5))
    }

    func testSwipeFavoriteAndMenuPinAreIndependentAndShareOneRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-searchScreenshotLibrary"]
        app.launchInChinese()
        XCTAssertTrue(app.tabBars.buttons["置顶"].waitForExistence(timeout: 20))
        app.tapTab(app.tabBars.buttons["置顶"])
        let list = app.descendants(matching: .any)["collection-list"]
        let song = list.staticTexts["Apologize"]
        XCTAssertTrue(song.waitForExistence(timeout: 8))
        let frame = song.frame
        song.swipeRight()
        let star = list.buttons["收藏"].firstMatch
        XCTAssertTrue(star.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(star.isEnabled)
        star.tap()
        XCTAssertTrue(song.exists)
        XCTAssertEqual(song.frame.midY, frame.midY, accuracy: 1)
        XCTAssertEqual(song.frame.height, frame.height, accuracy: 1)
        list.buttons["更多操作"].firstMatch.tap()
        let undo = app.buttons["取消收藏"].firstMatch
        let unpin = app.buttons["取消置顶"].firstMatch
        XCTAssertTrue(undo.isHittable)
        XCTAssertTrue(unpin.isHittable)
        XCTAssertEqual(undo.frame.midY, unpin.frame.midY, accuracy: 2)
        XCTAssertLessThan(undo.frame.midX, unpin.frame.midX)
        undo.tap()
        XCTAssertTrue(song.exists)
        XCTAssertEqual(song.frame.midY, frame.midY, accuracy: 1)
        list.buttons["更多操作"].firstMatch.tap()
        app.buttons["收藏"].firstMatch.tap()
        list.buttons["更多操作"].firstMatch.tap()
        XCTAssertTrue(undo.isHittable)
        unpin.tap()
        XCTAssertTrue(song.waitForNonExistence(timeout: 5))
        app.tapTab(app.tabBars.buttons["资料库"])
        app.buttons["歌单"].tap()
        let system = app.buttons["playlist-favorite-songs"]
        let regular = app.buttons["playlist-Blue Night"]
        XCTAssertTrue(system.isHittable)
        XCTAssertTrue(regular.exists)
        XCTAssertTrue(system.frame.midY < regular.frame.midY || system.frame.midX < regular.frame.midX)
        system.tap()
        let detail = app.descendants(matching: .any)["playlist-detail"]
        XCTAssertTrue(detail.staticTexts["Apologize"].waitForExistence(timeout: 5))
        XCTAssertFalse(detail.staticTexts["Stop and Stare"].exists)
        detail.buttons["更多操作"].firstMatch.tap()
        XCTAssertTrue(app.buttons["置顶"].firstMatch.exists)
        XCTAssertFalse(app.buttons["设为歌单封面"].exists)
        app.buttons["取消收藏"].firstMatch.tap()
        XCTAssertTrue(detail.staticTexts["还没有歌曲"].waitForExistence(timeout: 5))
    }

    func testFavoritesSearchStaysWithinFavoritesAndShowsNoResults() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-searchScreenshotLibrary"]
        app.launchInChinese()
        XCTAssertTrue(app.tabBars.buttons["置顶"].waitForExistence(timeout: 20))
        app.tapTab(app.tabBars.buttons["置顶"])
        let list = app.descendants(matching: .any)["collection-list"]
        XCTAssertTrue(list.staticTexts["Apologize"].waitForExistence(timeout: 8))
        save("favorites-search-at-rest")
        list.swipeDown()
        save("favorites-search-pulled-down")
        let search = app.searchFields.firstMatch
        app.tapSearchField(search, "Pulling down must reveal the favorites search field")
        search.typeText("Stop")
        XCTAssertTrue(list.descendants(matching: .any)["collection-search-empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(list.staticTexts["Stop and Stare"].exists)
        XCTAssertFalse(list.staticTexts["Apologize"].exists)
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        XCTAssertTrue(list.staticTexts["Apologize"].waitForExistence(timeout: 5))
    }

    func testRecentSearchStaysWithinRecentlyPlayedAndKeepsFavorite() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-searchScreenshotLibrary"]
        app.launchInChinese()
        app.openLibrary()
        app.buttons["最近播放"].tap()
        let list = app.descendants(matching: .any)["collection-list"]
        XCTAssertTrue(list.staticTexts["Apologize"].waitForExistence(timeout: 8))
        save("recent-search-at-rest")
        list.swipeDown()
        save("recent-search-pulled-down")
        let search = app.searchFields.firstMatch
        app.tapSearchField(search, "Pulling down must reveal the recent search field")
        search.typeText("Stop")
        XCTAssertTrue(list.descendants(matching: .any)["collection-search-empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(list.staticTexts["Stop and Stare"].exists)
        XCTAssertFalse(list.staticTexts["Apologize"].exists)
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        XCTAssertTrue(list.staticTexts["Apologize"].waitForExistence(timeout: 5))
        list.buttons["更多操作"].firstMatch.tap()
        XCTAssertTrue(app.buttons["取消置顶"].exists)
    }

    func testSongRowsIdentifyTracksWithLyricsWithoutOpeningThem() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-lyricsScreenshotLibrary"]
        app.launchInChinese()
        app.openLibrary()
        let songs = app.buttons["歌曲"]
        XCTAssertTrue(songs.waitForExistence(timeout: 20))
        songs.tap()
        let list = app.descendants(matching: .any)["songs-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        let withLyrics = list.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND value == %@", "Apologize", "有歌词")).firstMatch
        XCTAssertTrue(withLyrics.waitForExistence(timeout: 5))
        let withoutLyrics = list.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND value == %@", "Stop and Stare", "有歌词")).firstMatch
        XCTAssertFalse(withoutLyrics.exists)
        save("songs-with-lyrics-indicator")
    }

    func testSelectingLyricFromPauseSeeksHighlightsAndStartsPlayback() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-lyricsScreenshotLibrary"]
        app.launchInChinese()
        app.openLibrary()
        try tapMini(in: app)
        let player = app.descendants(matching: .any)["now-playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 8))
        XCTAssertTrue(player.buttons["播放"].exists, "Fixture starts paused")
        player.buttons["显示歌词"].tap()
        let lyrics = player.scrollViews["lyrics-scroll"]
        XCTAssertTrue(lyrics.waitForExistence(timeout: 5))
        XCTAssertFalse(lyrics.buttons["Plain introduction"].exists)
        let middle = lyrics.buttons["Middle line"]
        XCTAssertTrue(middle.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(middle.frame.height, 44)
        middle.tap()
        XCTAssertTrue(player.buttons["暂停"].waitForExistence(timeout: 5))
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: middle)
        wait(for: [selected], timeout: 5)
        save("lyrics-centered-selected")
        player.buttons["暂停"].tap()
        lyrics.buttons["Opening line"].tap()
        XCTAssertTrue(player.buttons["暂停"].waitForExistence(timeout: 5))
        let opening = lyrics.buttons["Opening line"]
        let selectedOpening = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: opening)
        wait(for: [selectedOpening], timeout: 5)
    }

    func testMiniPlayerSwipeUpReopens() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        try swipeMiniOpen(in: app)
        app.buttons["收起播放器"].tap()
        // Exercise the same gesture again after ownership returns to the host.
        try swipeMiniOpen(in: app)
    }

    func testInlineMiniPlayerSwipeUpReopens() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-scrollableScreenshotLibrary"]
        app.launchInChinese()
        app.openLibrary()
        let songs = app.buttons["歌曲"]
        XCTAssertTrue(songs.waitForExistence(timeout: 20))
        songs.tap()
        let list = app.descendants(matching: .any)["songs-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        _ = try readyMini(in: app)
        list.swipeUp()
        let mini = app.windows.descendants(matching: .any)
            .matching(identifier: "mini-player").firstMatch
        let compact = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in mini.exists && mini.frame.height < 45 }, object: nil)
        wait(for: [compact], timeout: 5)
        try swipeMiniOpen(in: app)
    }

    func testMiniPlayerButtonsAndTapReopen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        let mini = try readyMini(in: app)
        let player = app.descendants(matching: .any)["now-playing"]
        XCTAssertTrue(mini.staticTexts["Apologize"].exists)
        try tapMiniControl("播放", in: app, until: mini.buttons["暂停"], timeout: 5)
        XCTAssertFalse(player.exists, "Mini play must not expand the player")
        try tapMiniControl("暂停", in: app, until: mini.buttons["播放"], timeout: 5)
        XCTAssertFalse(player.exists, "Mini pause must not expand the player")
        try tapMiniControl("下一首", in: app, until: mini.staticTexts["Stop and Stare"], timeout: 8)
        XCTAssertFalse(player.exists, "Mini skip must not expand the player")
        try tapMini(in: app)
        XCTAssertTrue(player.waitForExistence(timeout: 8))
        XCTAssertTrue(player.staticTexts["Stop and Stare"].waitForExistence(timeout: 5))
    }

    func testQueueButtonShowsAndHidesQueue() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        try tapMini(in: app)
        let player = app.descendants(matching: .any)["now-playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 8))
        let button = player.buttons["显示播放队列"]
        let queue = player.scrollViews["now-playing-queue-scroll"]
        XCTAssertFalse(queue.exists)
        for _ in 0..<2 {
            button.tap()
            XCTAssertTrue(queue.waitForExistence(timeout: 5))
            XCTAssertTrue(button.isSelected)
            assertHittable(queue.staticTexts["接下来"], "Queue header must be hittable after showing the queue")
            button.tap()
            let hidden = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: queue)
            wait(for: [hidden], timeout: 5)
            XCTAssertFalse(button.isSelected)
            XCTAssertTrue(player.exists)
            assertHittable(player.buttons["下一首"], "Next button must be hittable after hiding the queue")
        }
    }

    private func swipeMiniOpen(in app: XCUIApplication) throws {
        // The drag re-resolves the mini when it synthesizes the event. After
        // a scroll the accessory can still be reattaching, and run
        // 41059485740 read an infinite frame there one second after two
        // equal reads. Require the settled frame, as the post-scroll
        // hittability checks do, and drag from that frame's screen point.
        let mini = try readyMiniFrame(in: app, settled: true)
        // Begin on the title, away from both transport buttons and screen edges.
        let start = screenPoint(in: app, mini.frame, dx: 0.35, dy: 0.5)
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -100)))
        let player = app.descendants(matching: .any)["now-playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 8), "The mini host must deliver the upward drag")
        assertHittable(player.buttons["收起播放器"], "Player collapse button must be hittable after swipe-up expand")
        XCTAssertFalse(player.scrollViews["now-playing-queue-scroll"].exists)
    }

    func testCaptureGlassScreens() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()

        XCTAssertTrue(app.descendants(matching: .any)["library-home"].waitForExistence(timeout: 20))
        // The fixture is six songs on one album: the Recently Added count
        // describes the album grid beneath it, not the whole library.
        XCTAssertTrue(app.staticTexts["1 张专辑"].exists)
        _ = try readyMini(in: app)
        save("library")

        let songs = app.buttons["歌曲"]
        XCTAssertTrue(songs.waitForExistence(timeout: 8))
        songs.tap()
        XCTAssertTrue(app.descendants(matching: .any)["songs-list"].waitForExistence(timeout: 8))
        try assertCompactSongRows(app.descendants(matching: .any)["songs-list"])
        save("songs")
        app.descendants(matching: .any)["songs-list"].swipeUp()
        save("songs-scrolled-glass")

        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()

        app.buttons["歌单"].tap()
        let playlist = app.descendants(matching: .any)["playlist-深夜"]
        if !playlist.waitForExistence(timeout: 8) {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "深夜")).firstMatch.tap()
        } else {
            playlist.tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["playlist-detail"].waitForExistence(timeout: 8))
        try assertCompactSongRows(app.descendants(matching: .any)["playlist-detail"])
        save("playlist")
        app.descendants(matching: .any)["playlist-detail"].swipeUp()
        save("playlist-scrolled-continuity")
        try assertCollectionBackground(app.descendants(matching: .any)["playlist-detail"])

        try tapMini(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["now-playing"].waitForExistence(timeout: 8))
        sleep(1)
        // The fixture is WAV, so the badge beside the artist reads Lossless.
        let badge = app.descendants(matching: .any)["now-playing"].buttons["quality-badge"]
        XCTAssertTrue(badge.exists)
        XCTAssertEqual(badge.label, "音质 Lossless")
        save("now-playing")
    }

    func testProgressHitAreaAndPanelSelection() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        try tapMini(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["now-playing"].waitForExistence(timeout: 8))
        let progress = app.descendants(matching: .any)["playback-progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 8))
        // Accessibility frames are screen-space floating-point conversions.
        XCTAssertGreaterThanOrEqual(progress.frame.height, 44 - 0.001)
        let previous = progress.value as? String
        // Drag above the visible line to exercise the enlarged touch area.
        progress.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.2))
            .press(forDuration: 0.1, thenDragTo: progress.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.2)))
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (progress.value as? String) != previous }, object: progress
        )
        wait(for: [changed], timeout: 5)
        let queue = app.buttons["显示播放队列"]
        queue.tap()
        let shortcutReachedQueue = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "selected == true"), object: queue)
        let didReachQueue = XCTWaiter.wait(for: [shortcutReachedQueue], timeout: 5) == .completed
        save("now-playing-queue-shortcut")
        if !didReachQueue { print(app.debugDescription) }
        XCTAssertTrue(didReachQueue, "Queue button must show state B")
        XCTAssertTrue(app.staticTexts["接下来"].exists)
        // Preserve a settled queue screenshot as well as the shortcut diagnostic.
        sleep(1)
        save("now-playing-queue")
        queue.tap()
        XCTAssertFalse(queue.isSelected)
        let artwork = app.descendants(matching: .any)["now-playing-artwork"]
        XCTAssertTrue(artwork.exists)
        XCTAssertFalse(app.scrollViews["now-playing-queue-scroll"].exists)
        // Swiping the large artwork must never reveal a hidden queue.
        artwork.swipeUp()
        XCTAssertFalse(queue.isSelected)
        XCTAssertFalse(app.staticTexts["接下来"].exists)
        let player = app.descendants(matching: .any)["now-playing"]
        XCTAssertTrue(player.exists)
        assertHittable(player.buttons["上一首"], "Previous button must be hittable")
        assertHittable(player.buttons["下一首"], "Next button must be hittable")
        assertHittable(player.descendants(matching: .any)["playback-progress"], "Progress control must be hittable")
        // A sub-threshold downward drag also stays in A, without a queue.
        let start = artwork.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 45)))
        XCTAssertFalse(queue.isSelected)
        XCTAssertTrue(player.exists)
        save("now-playing-no-swipe-queue")
        // The lyrics shortcut must still reach the queue through the same button.
        player.buttons["显示歌词"].tap()
        XCTAssertTrue(player.exists)
        queue.tap()
        XCTAssertTrue(queue.isSelected)
        XCTAssertTrue(app.staticTexts["接下来"].exists)
        let queueScroll = app.scrollViews["now-playing-queue-scroll"]
        XCTAssertTrue(queueScroll.exists)
        queueScroll.swipeUp()
        XCTAssertTrue(queue.isSelected)
        XCTAssertTrue(player.exists)
        queue.tap()
        XCTAssertFalse(queue.isSelected)
        XCTAssertFalse(queueScroll.exists)
        app.buttons["收起播放器"].tap()
        _ = try readyMini(in: app)
    }

    func testNonControlTapsCollapsePlayer() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        let mini = app.descendants(matching: .any)["mini-player"]
        XCTAssertTrue(mini.waitForExistence(timeout: 20))
        // Cover coordinates target the actual image, not just the page margin.
        for region in ["artwork", "title", "background", "handle"] {
            // tapMini taps the ready frame's center, not the AX activation point.
            try tapMini(in: app)
            let player = app.descendants(matching: .any)["now-playing"]
            XCTAssertTrue(player.waitForExistence(timeout: 8))
            sleep(1)
            let artwork = player.descendants(matching: .any)["now-playing-artwork"]
            XCTAssertTrue(artwork.exists)
            switch region {
            case "artwork":
                artwork.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
            case "title":
                // SwiftUI can export both title endpoints during presentation;
                // target the visible text rather than requiring a unique label.
                // Pick the visible title with a non-recording wait, not a
                // raw isHittable read: a transiently invalid frame during
                // presentation would fatal the test instead of returning
                // false. Semantics unchanged: tap the hittable title.
                let titleCandidates = artwork.staticTexts.matching(
                    identifier: "Apologize").allElementsBoundByIndex
                let title = try XCTUnwrap(titleCandidates.first(where: { candidate in
                    let expectation = XCTNSPredicateExpectation(
                        predicate: NSPredicate(format: "hittable == true"), object: candidate)
                    return XCTWaiter.wait(for: [expectation], timeout: 8) == .completed
                }), "A hittable Apologize title must exist")
                title.tap()
            case "background":
                player.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
            default:
                player.buttons["收起播放器"].tap()
            }
            let collapsed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: player)
            wait(for: [collapsed], timeout: 8)
            // Assert hittability on a freshly stabilized element, not on the
            // test-start snapshot: the collapse transition can leave the
            // stale resolution facing a transiently invalid frame.
            let freshMini = try readySettledMini(in: app)
            assertMiniIsHittable(freshMini, "Tap on \(region) must collapse to the mini player")
        }
    }

    func testPlayerPullDownThreshold() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        try tapMini(in: app)
        let player = app.descendants(matching: .any)["now-playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 8))
        let handle = app.buttons["收起播放器"]
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // Sideways keeps the player; a slow pull past a quarter of the card
        // (PlayerCardDrag.closes) closes it. The exact line is unit tested.
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 100, dy: 15)))
        XCTAssertTrue(player.exists)
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 260)))
        _ = try readyMini(in: app)
        XCTAssertFalse(player.exists)
    }

    /// A quick pull-down must be the system's finger-following dismissal,
    /// not an app drag that ignores the finger and closes on release
    /// (run 44089072139: a fast pull on the artwork closed with no tracking).
    func testQuickPullDownFollowsTheFinger() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        let lastClose = app.descendants(matching: .any)["player-last-close"]
        for (place, start) in [("artwork", CGVector(dx: 0.5, dy: 0.3)), ("grabber", nil)] {
            try tapMini(in: app)
            let handle = app.buttons["收起播放器"]
            let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "已展开"),
                                                    object: handle)
            wait(for: [settled], timeout: 8)
            let from = start.map { app.coordinate(withNormalizedOffset: $0) }
                ?? handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 260)),
                       withVelocity: 1500, thenHoldForDuration: 0.3)
            _ = try readyMini(in: app)
            XCTAssertEqual(lastClose.value as? String, "跟手", "quick pull on the \(place)")
            XCTAssertEqual(lastClose.frame.size, CGSize(width: 1, height: 1),
                           "The close marker must not cover other accessibility targets")
        }
    }

    /// A short, slow pull lets go of the card: it springs back to full screen.
    func testShortPullSpringsBackToFullScreen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        try tapMini(in: app)
        let player = app.descendants(matching: .any)["now-playing"]
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "已展开"),
                                                object: app.buttons["收起播放器"])
        wait(for: [settled], timeout: 8)
        let resting = player.frame
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 90)),
                   withVelocity: 120, thenHoldForDuration: 0.3)
        let back = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            player.exists && player.frame == resting
        }, object: nil)
        wait(for: [back], timeout: 5)
    }

    /// A pull whose first move arrives as one long jump must still close.
    /// The system zoom's swipe-down dismissal gave up on a 45 pt first move
    /// and the player stayed open (run 44778299804); the card's pull must not.
    func testJumpingPullDownCloses() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        for (place, start) in [("artwork", CGVector(dx: 0.5, dy: 0.3)), ("grabber", nil)] {
            try tapMini(in: app)
            let handle = app.buttons["收起播放器"]
            let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "已展开"),
                                                    object: handle)
            wait(for: [settled], timeout: 8)
            let from = start.map { app.coordinate(withNormalizedOffset: $0) }
                ?? handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 260)),
                       withVelocity: 20000, thenHoldForDuration: 0.3)
            let player = app.descendants(matching: .any)["now-playing"]
            XCTAssertTrue(player.waitForNonExistence(timeout: 8), "jumping pull on the \(place)")
            _ = try readyMini(in: app)
        }
    }

    /// Control case, split out so a failure summary names the broken half:
    /// if this fails, skip/load is broken in the UI context; if only the
    /// swipe case below fails, the gesture is. Button queries are scoped to
    /// the player — the mini player behind the cover has buttons with the
    /// same labels ("下一首", "暂停"), and an unscoped query can pick those.
    func testTransportButtonsChangeTrack() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        try tapMini(in: app)
        let player = app.descendants(matching: .any)["now-playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 8))
        XCTAssertTrue(player.staticTexts["Apologize"].waitForExistence(timeout: 5))
        sleep(1)
        player.buttons["下一首"].tap()
        XCTAssertTrue(player.staticTexts["Stop and Stare"].waitForExistence(timeout: 8))
        player.buttons["上一首"].tap()
        XCTAssertTrue(player.staticTexts["Apologize"].waitForExistence(timeout: 8))
    }

    func testArtworkSwipeChangesTrack() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        try tapMini(in: app)
        let player = app.descendants(matching: .any)["now-playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 8))
        XCTAssertTrue(player.staticTexts["Apologize"].waitForExistence(timeout: 5))
        // Let the zoom presentation settle before dragging.
        sleep(1)
        // Swipe left across the artwork (screen coordinates, independent of
        // any element's accessibility frame): next track, like Music.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.35))
            .press(forDuration: 0.2, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.35)))
        XCTAssertTrue(player.staticTexts["Stop and Stare"].waitForExistence(timeout: 8))
        XCTAssertFalse(player.staticTexts["Apologize"].exists)
        // The fixture starts paused, and skipping keeps that state.
        XCTAssertTrue(player.buttons["播放"].exists)
        // Past 3 seconds, skip(backwards:) restarts this song instead of
        // going back, so park the playhead at the start first.
        let progress = player.descendants(matching: .any)["playback-progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        progress.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: progress.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5)))
        // Swipe right: back to the previous track.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.35))
            .press(forDuration: 0.2, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.35)))
        XCTAssertTrue(player.staticTexts["Apologize"].waitForExistence(timeout: 8))
        save("now-playing-swipe")
    }

    func testPlaylistListDetailDismissesByDraggingDownAndPinching() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-playlistLayout", "list"]
        app.launchInChinese()
        app.openLibrary()
        app.buttons["歌单"].tap()
        let row = app.buttons["playlist-深夜"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["切换为网格"].exists)
        let slot = row.frame
        let detail = app.descendants(matching: .any)["playlist-detail"]
        for pinch in [false, true] {
            row.tap()
            XCTAssertTrue(detail.waitForExistence(timeout: 8))
            if pinch {
                detail.pinch(withScale: 0.35, velocity: -2)
            } else {
                let start = detail.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22))
                let end = detail.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            }
            XCTAssertTrue(detail.waitForNonExistence(timeout: 8))
            XCTAssertTrue(row.isHittable)
            XCTAssertTrue(app.buttons["切换为网格"].exists)
            XCTAssertEqual(row.frame.minY, slot.minY, accuracy: 0.5)
            XCTAssertEqual(row.frame.height, slot.height, accuracy: 0.5)
        }
    }

    func testGridDetailReturnsToSameSlotTwice() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-playlistLayout", "grid"]
        app.launchInChinese()
        app.openLibrary()
        let albums = app.buttons["专辑"]
        XCTAssertTrue(albums.waitForExistence(timeout: 20))
        albums.tap()
        let album = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "album-card-")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 8))
        try checkRepeatedCardReturn(app, cell: album, backTitle: "专辑")
        app.navigationBars.buttons["资料库"].tap()
        app.buttons["歌单"].tap()
        let playlist = app.buttons["playlist-深夜"]
        XCTAssertTrue(playlist.waitForExistence(timeout: 8))
        try checkRepeatedCardReturn(app, cell: playlist, backTitle: "歌单")
    }

    private func checkRepeatedCardReturn(_ app: XCUIApplication, cell: XCUIElement, backTitle: String) throws {
        let slot = cell.frame
        for _ in 0..<2 {
            cell.tap()
            let back = app.navigationBars.buttons[backTitle]
            XCTAssertTrue(back.waitForExistence(timeout: 8))
            XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 8), back.debugDescription)
            assertHittable(app.tabBars.buttons["资料库"], "Library tab must remain hittable in detail")
            let mini = try readyMiniFrame(in: app)
            XCTAssertTrue(mini.element.exists)
            // Use the List's existing accessibility node. NavigationStack
            // does not export a decorative SwiftUI clipping wrapper as a node.
            let surface = app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier == %@ OR identifier == %@", "collection-list", "playlist-detail"
            )).firstMatch
            XCTAssertTrue(surface.waitForExistence(timeout: 8))
            // A second subtraction of the tab host's bottom inset leaves a
            // large black gap above the mini player despite passing navigation.
            // mini.frame is the recorded ready frame, not a fresh AX read.
            XCTAssertGreaterThanOrEqual(surface.frame.maxY, mini.frame.minY - 8)
            let freshMini = try readySettledMini(in: app)
            assertMiniIsHittable(freshMini)
            back.tap()
            let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in cell.isHittable }, object: nil)
            wait(for: [returned], timeout: 8)
            XCTAssertEqual(cell.frame.minX, slot.minX, accuracy: 0.5)
            XCTAssertEqual(cell.frame.minY, slot.minY, accuracy: 0.5)
            XCTAssertEqual(cell.frame.width, slot.width, accuracy: 0.5)
            XCTAssertEqual(cell.frame.height, slot.height, accuracy: 0.5)
            XCTAssertFalse(app.navigationBars.buttons[backTitle].exists)
        }
    }

    func testAlbumGridAndPlaylistArtworkEntry() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        app.openLibrary()
        let albums = app.buttons["专辑"]
        XCTAssertTrue(albums.waitForExistence(timeout: 20))
        albums.tap()
        XCTAssertTrue(app.descendants(matching: .any)["album-grid"].waitForExistence(timeout: 8))
        save("albums")
        let album = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "album-card-")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 8))
        album.tap()
        let albumList = app.descendants(matching: .any)["collection-list"]
        XCTAssertTrue(albumList.waitForExistence(timeout: 8))
        save("album-continuity")
        albumList.swipeUp()
        save("album-scrolled-continuity")
        try assertCollectionBackground(albumList)
        app.navigationBars.buttons["专辑"].tap()
        app.navigationBars.buttons["资料库"].tap()
        app.buttons["歌单"].tap()
        let playlist = app.descendants(matching: .any)["playlist-深夜"]
        XCTAssertTrue(playlist.waitForExistence(timeout: 8))
        playlist.tap()
        XCTAssertTrue(app.descendants(matching: .any)["playlist-detail"].waitForExistence(timeout: 8))
        app.buttons["更多"].firstMatch.tap()
        app.buttons["修改封面"].tap()
        XCTAssertTrue(app.buttons["从文件选择"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["恢复自动封面"].exists)
    }

    func testMiniGlassAcrossRemainingTabs() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launchInChinese()
        XCTAssertTrue(app.buttons["home.current"].waitForExistence(timeout: 8))
        for (tab, name) in [("资料库", "library-glass"), ("置顶", "favorites-glass"),
                            ("搜索", "search-glass"), ("主页", "home-glass")] {
            let button = tab == "搜索" ? app.librarySearchTab : app.tabBars.buttons[tab]
            app.tapTab(button)
            if tab == "主页" {
                XCTAssertTrue(app.buttons["home.current"].isHittable)
                XCTAssertFalse(app.descendants(matching: .any)["mini-player"].exists)
                save(name)
                continue
            }
            _ = try readyMini(in: app)
            let freshMini = try readySettledMini(in: app)
            assertMiniIsHittable(freshMini)
            save(name)
        }
    }

    func testNativeBottomAccessoryHasOneMiniAcrossScrollAndReturn() throws {
        try checkNativeBottomAccessory(appearance: "Light")
    }

    func testDarkMinimizedNativeBottomAccessory() throws {
        try checkNativeBottomAccessory(appearance: "Dark")
    }

    private func checkNativeBottomAccessory(appearance: String) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-scrollableScreenshotLibrary"]
        app.launchEnvironment["SCREENSHOT_APPEARANCE"] = appearance
        app.launchInChinese()
        app.openLibrary()
        defer { app.terminate() }
        let songs = app.buttons["歌曲"]
        XCTAssertTrue(songs.waitForExistence(timeout: 20))
        songs.tap()
        let list = app.descendants(matching: .any)["songs-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 8))
        let minis = app.windows.descendants(matching: .any).matching(identifier: "mini-player")
        let wideHeight = try readyMiniFrame(in: app).frame.height
        XCTAssertGreaterThanOrEqual(wideHeight, 55)
        try checkListMargin(list) { rgb in
            XCTAssertEqual(rgb[1] < 128, appearance == "Dark", "Requested \(appearance), got \(rgb)")
        }
        for _ in 0..<2 {
            for upward in [true, false] {
                // A full upward fling leaves the return distance dependent on
                // deceleration (52288988206). A partial, slow reverse drag
                // leaves the bar minimized mid-list (52297042889). Drag one
                // half-screen up, then flick the same path back to the top.
                let top = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
                let bottom = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                if upward {
                    bottom.press(forDuration: 0, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0)
                } else {
                    top.press(forDuration: 0, thenDragTo: bottom, withVelocity: .fast, thenHoldForDuration: 0)
                }
                _ = try readyMini(in: app)
                XCTAssertEqual(minis.count, 1, "Native minimization must retain one mini owner")
                XCTAssertEqual(app.tabBars.count, 1)
                // A screenshot labelled inline must actually exercise inline.
                // MiniPlayer's explicit compact frame is 36 pt (wide >=56).
                let compact = NSPredicate { _, _ in minis.firstMatch.frame.height < 45 }
                let wide = NSPredicate { _, _ in minis.firstMatch.frame.height >= 55 }
                let placement = XCTNSPredicateExpectation(predicate: upward ? compact : wide, object: nil)
                wait(for: [placement], timeout: 5)
                // After a scroll the system accessory can detach/reattach
                // mid-restore, so a frame that reads equal twice can still
                // be transient when isHittable is evaluated (run
                // 41015787137: the wide placement was achieved, then
                // "Activation point invalid"; run 41021623911: the same
                // raise after a 0.75 s stable frame). Frame stability
                // alone cannot observe the placement flip rebuilding the
                // mini's children (compact drops the skip button and the
                // artist). Wait for the settled child set, then require
                // the frame to hold still again, before asserting
                // hittability; the assertion itself is unchanged, and
                // these waits are gates only, like the placement waits.
                _ = try readySettledMini(in: app)
                let settledMini = app.windows.descendants(matching: .any)
                    .matching(identifier: "mini-player").firstMatch
                if upward {
                    let skipGone = XCTNSPredicateExpectation(
                        predicate: NSPredicate(format: "exists == false"),
                        object: settledMini.buttons["下一首"])
                    _ = wait(for: [skipGone], timeout: 5)
                } else {
                    XCTAssertTrue(settledMini.buttons["下一首"].waitForExistence(timeout: 5))
                }
                let freshMini = try readySettledMini(in: app)
                assertMiniIsHittable(freshMini)
                save("\(appearance.lowercased())-" + (upward ? "bottom-inline-single-owner" : "bottom-expanded-single-owner"))
            }
        }
        try tapMini(in: app)
        XCTAssertTrue(app.buttons["收起播放器"].waitForExistence(timeout: 8))
        app.buttons["收起播放器"].tap()
        _ = try readyMini(in: app)
        XCTAssertTrue(minis.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(minis.count, 1, "Landing must return ownership to the accessory")
        save("\(appearance.lowercased())-bottom-return")
        // These captures prove placement and ownership only. A uniform backing
        // cannot reveal material transmission; device checks use varied content.
    }

    /// Hittable within the original eight-second budget.
    private func assertHittable(_ element: XCUIElement, _ message: String = "",
                                file: StaticString = #filePath, line: UInt = #line) {
        let hittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 8), .completed,
                       message, file: file, line: line)
    }

    /// "mini-player" is an accessibility container (.contain). Its child,
    /// not the grouping node, owns the action that presents the player.
    private func assertMiniIsHittable(_ mini: XCUIElement, _ message: String = "",
                                      file: StaticString = #filePath, line: UInt = #line) {
        let open = mini.buttons["mini-player-open"]
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 8),
                      "\(message) \(mini.debugDescription)", file: file, line: line)
        XCTAssertTrue(mini.frame.intersects(open.frame), file: file, line: line)
    }

    /// The native accessory can exist before XCTest exports its screen frame.
    /// Resolve through the window host and wait before reading geometry or tapping.
    ///
    /// Do not evaluate isHittable inside this wait. XCTest resolves isHittable
    /// through the accessibility snapshot, and a transiently invalid frame
    /// (seen during scroll/expand/collapse transitions) raises "Failed to
    /// determine hittability" as a fatal error instead of returning false.
    /// The old frame guard could not prevent that: frame and isHittable are
    /// separate snapshot queries, so the frame can be valid at the guard and
    /// invalid at the isHittable evaluation. Instead, wait for a STABLE
    /// frame — two consecutive reads, 0.25 s apart, that are finite,
    /// nonempty, and equal — within the same 20 s budget. Callers still
    /// assert hittability on the returned, settled element.
    private func readyMini(in app: XCUIApplication, file: StaticString = #filePath,
                           line: UInt = #line) throws -> XCUIElement {
        try readyMiniFrame(in: app, file: file, line: line).element
    }

    /// Stronger variant of readyMini for post-scroll checks: the accessory
    /// restore animation can pause mid-travel, so two equal reads can pass
    /// while the frame is still transient. Require four consecutive equal,
    /// valid reads (0.75 s span) within the same 20 s budget. Other
    /// callers keep readyMini's behavior.
    private func readySettledMini(in app: XCUIApplication, file: StaticString = #filePath,
                                  line: UInt = #line) throws -> XCUIElement {
        try readyMiniFrame(in: app, settled: true, file: file, line: line).element
    }

    /// The ready element plus the frame that passed the stability check.
    /// Reading mini.frame or mini.coordinate later resolves the accessory
    /// again, and a reattach in between yields an infinite frame (run
    /// 41059485740: the swipe-up drag; run 41064019285: the gap check).
    /// Measure and press with this frame instead.
    private func readyMiniFrame(in app: XCUIApplication, settled: Bool = false,
                                file: StaticString = #filePath,
                                line: UInt = #line) throws -> (element: XCUIElement, frame: CGRect) {
        let mini = app.windows.descendants(matching: .any)
            .matching(identifier: "mini-player").firstMatch
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        while ProcessInfo.processInfo.systemUptime < deadline {
            if mini.exists {
                let first = mini.frame
                if isValidMiniFrame(first) {
                    var stable = true
                    for _ in 0..<(settled ? 3 : 1) {
                        Thread.sleep(forTimeInterval: 0.25)
                        if mini.frame != first { stable = false; break }
                    }
                    if stable { return (mini, first) }
                }
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        let frame = try XCTUnwrap(nil as CGRect?,
                                  "Mini accessory must have a finite, nonempty, \(settled ? "settled" : "stable") frame",
                                  file: file, line: line)
        return (mini, frame)
    }

    /// A screen point inside a recorded frame, without resolving any element.
    private func screenPoint(in app: XCUIApplication, _ frame: CGRect,
                             dx: CGFloat, dy: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.minX + frame.width * dx, dy: frame.minY + frame.height * dy))
    }

    private func isValidMiniFrame(_ frame: CGRect) -> Bool {
        frame.origin.x.isFinite && frame.origin.y.isFinite
            && frame.width.isFinite && frame.height.isFinite
            && frame.width > 0 && frame.height > 0
    }

    private func tapMini(in app: XCUIApplication, file: StaticString = #filePath,
                         line: UInt = #line) throws {
        let mini = try readyMiniFrame(in: app, file: file, line: line)
        // Use the ready frame's center instead of the accessory's AX activation point.
        screenPoint(in: app, mini.frame, dx: 0.5, dy: 0.5).tap()
        // One tap. Lost taps were the accessory replacing its mini during a
        // shell update (MiniAccessoryStabilityTests), not simulator noise.
        let player = app.descendants(matching: .any)["now-playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 8), file: file, line: line)
    }

    /// Taps a mini control once and asserts its effect.
    private func tapMiniControl(_ label: String, in app: XCUIApplication, until effect: XCUIElement,
                                timeout: TimeInterval, file: StaticString = #filePath,
                                line: UInt = #line) throws {
        try readyMini(in: app, file: file, line: line).buttons[label].tap()
        XCTAssertTrue(effect.waitForExistence(timeout: timeout), file: file, line: line)
    }

    /// Measure actual List cells, including any system insets outside SongRow.
    private func assertCompactSongRows(_ list: XCUIElement) throws {
        let rows = list.cells.allElementsBoundByIndex
            .filter { $0.buttons["更多操作"].exists }
            .sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertGreaterThanOrEqual(rows.count, 2)
        let first = try XCTUnwrap(rows.first)
        let second = try XCTUnwrap(rows.dropFirst().first)
        XCTAssertEqual(first.frame.height, 56, accuracy: 0.5)
        XCTAssertEqual(second.frame.minY - first.frame.minY, 56, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(first.frame.height, 44)
    }

    /// Sample empty row margins: the blue cover wash must remain visible.
    /// Spatial variation is intentional; equal colors between rows would now
    /// incorrectly require the flat plate that the wash replaces.
    private func assertCollectionBackground(_ list: XCUIElement) throws {
        try checkListMargin(list) { rgb in
            XCTAssertGreaterThan(rgb[2], 20, "System black row masks the sampled blue page")
        }
    }

    private func checkListMargin(_ list: XCUIElement, check: ([UInt8]) -> Void) throws {
        let screenshot = XCUIScreen.main.screenshot()
        let uiImage = try XCTUnwrap(UIImage(data: screenshot.pngRepresentation))
        let image = try XCTUnwrap(uiImage.cgImage)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let screen = XCUIApplication().frame
        let scaleX = CGFloat(image.width) / screen.width
        let scaleY = CGFloat(image.height) / screen.height
        for fraction in [CGFloat(0.35), 0.5, 0.65] {
            let x = Int((list.frame.minX + 4) * scaleX)
            let y = Int((list.frame.minY + list.frame.height * fraction) * scaleY)
            let offset = (y * image.width + x) * 4
            let rgb = Array(pixels[offset..<(offset + 3)])
            check(rgb)
        }
    }

    private func save(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"]
            ?? ProcessInfo.processInfo.environment["TEST_RUNNER_SCREENSHOT_DIR"]
            ?? "/tmp/auraliva-screenshots"
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }
}
