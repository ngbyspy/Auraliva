import XCTest
@testable import Auraliva

final class AppLanguageTests: XCTestCase {
    func testLanguageResourcesAreInTheApplicationBundle() {
        XCTAssertEqual(AppLanguage.english.text("资料库"), "Library")
        XCTAssertEqual(AppLanguage.english.text("设置"), "Settings")
        XCTAssertEqual(AppLanguage.english.text("继续播放"), "Up Next")
        XCTAssertEqual(AppLanguage.english.text("管理文件夹"), "Manage Folders")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("资料库"), "资料库")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("单个歌单"), "歌单")
        XCTAssertEqual(AppLanguage.simplifiedChinese.text("设置"), "设置")
        XCTAssertTrue(Bundle.main.localizations.contains("zh-Hans"))
        XCTAssertTrue(Bundle.main.localizations.contains("en"))
    }

    func testLanguageChoiceDoesNotTranslateMetadata() {
        XCTAssertEqual(displayedArtist("YOASOBI"), "YOASOBI")
        XCTAssertEqual(displayedArtist("歌曲"), "歌曲")
        XCTAssertEqual(displayedArtist("未知艺术家"), appText("未知艺术家"))
    }
}
