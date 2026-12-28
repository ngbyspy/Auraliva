import XCTest
#if canImport(FrontAMPlayer)
import FrontAMPlayer
#endif
@testable import Auraliva

#if canImport(FrontAMPlayer)
@MainActor
final class FrontLyricsTests: XCTestCase {
    func testEnhancedLRCPassesWordTimings() async throws {
        let text = "[00:01.20]<00:01.20>夢<00:01.59>なら<00:02.11>ば<00:02.61>どれ<00:03.31>ほど<00:03.96>よ<00:04.31>かった<00:04.88>"
        let lyrics = try await FrontPlayerSession.lyrics(text)
        let line = try XCTUnwrap(lyrics.lines.first)
        XCTAssertEqual(lyrics.lines.count, 1)
        XCTAssertEqual(line.time, 1.2, accuracy: 0.001)
        XCTAssertEqual(line.text, "夢ならばどれほどよかった")
        XCTAssertEqual(line.words.map(\.text).joined(), line.text)
        XCTAssertEqual(line.words.first?.text, "夢")
        XCTAssertEqual(line.words.first?.start ?? 0, 1.2, accuracy: 0.001)
        XCTAssertEqual(line.words.last?.text, "かった")
        XCTAssertEqual(line.words.last?.end ?? 0, 4.88, accuracy: 0.001)
    }

    func testEnhancedLRCOffsetShiftsLineAndWords() async throws {
        let text = "[offset:+500]\n[00:01.20]<00:01.20>A <00:01.59>B<00:02.00>"
        let lyrics = try await FrontPlayerSession.lyrics(text)
        let line = try XCTUnwrap(lyrics.lines.first)
        XCTAssertEqual(line.time, 0.7, accuracy: 0.001)
        XCTAssertEqual(line.words.first?.start ?? 0, 0.7, accuracy: 0.001)
        XCTAssertEqual(line.words.last?.end ?? 0, 1.5, accuracy: 0.001)
    }

    func testLineLevelLRCKeepsWordsEmpty() async throws {
        let lyrics = try await FrontPlayerSession.lyrics("[offset:+500]\n[00:10.00]First")
        XCTAssertEqual(lyrics.lines.map(\.time), [9.5])
        XCTAssertTrue(lyrics.lines.allSatisfy { $0.words.isEmpty })
    }

    func testPlainLyricsRemainUntimed() async throws {
        let lyrics = try await FrontPlayerSession.lyrics("First\nSecond")
        XCTAssertFalse(lyrics.isTimed)
        XCTAssertEqual(lyrics.plainText, "First\nSecond")
    }
}
#endif
