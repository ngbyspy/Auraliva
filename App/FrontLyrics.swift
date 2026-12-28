#if canImport(FrontAMPlayer) && canImport(MelismaFormats)
import Foundation
import FrontAMPlayer
import MelismaFormats

/// Converts MelismaFormats' timed lyric model into the word-timed lines that
/// FrontAM renders. Line-level LRC and plain text keep the existing parser so
/// their behavior does not change.
enum FrontLyrics {
    static func parse(_ text: String?) -> PlayerLyrics {
        guard let text, !text.isEmpty else {
            return PlayerLyrics(plainText: "", source: "Local")
        }
        do {
            let parsed = try LyricsParser().parse(text)
            // Standard LRC without word timing stays on the legacy line parser.
            // Its offset, empty-timestamp and plain-text behavior is user-visible.
            if parsed.detectedFormat == .lrc && !parsed.document.isWordTimed {
                return legacyLyrics(from: text)
            }
            let document = LyricsRepairer().repair(parsed.document).document
            let result = playerLyrics(from: document)
            if result.lines.isEmpty && result.plainText.isEmpty {
                return legacyLyrics(from: text)
            }
            return result
        } catch {
            return legacyLyrics(from: text)
        }
    }

    private static func playerLyrics(from document: LyricsDocument) -> PlayerLyrics {
        var lines: [PlayerLyricLine] = []
        lines.reserveCapacity(document.groups.count)
        for (index, group) in document.groups.enumerated() {
            let line = group.main
            guard line.range.start.isFinite, line.range.start >= 0, !line.text.isEmpty else { continue }
            let words = line.isWordTimed ? wordTimings(for: line) : []
            lines.append(PlayerLyricLine(id: index, time: line.range.start,
                                         text: line.text, words: words))
        }
        let plainText = lines.map(\.text).joined(separator: "\n")
        return PlayerLyrics(lines: lines, plainText: plainText, source: "Local")
    }

    private static func wordTimings(for line: LyricLine) -> [PlayerLyricWord] {
        var result: [PlayerLyricWord] = []
        result.reserveCapacity(line.words.count)
        for (index, word) in line.words.enumerated() {
            let start = word.range.start.isFinite ? max(0, word.range.start) : 0
            let next = index + 1 < line.words.count ? line.words[index + 1].range.start : nil
            var end = word.range.end ?? next ?? line.range.end ?? start
            if !end.isFinite || end < start { end = start }
            result.append(PlayerLyricWord(text: word.text, start: start, end: end))
        }
        return result
    }

    private static func legacyLyrics(from text: String) -> PlayerLyrics {
        let rows = LyricsLine.parse(text)
        let lines = rows.enumerated().compactMap { index, line -> PlayerLyricLine? in
            guard let time = line.time else { return nil }
            return PlayerLyricLine(id: index, time: time, text: line.text)
        }
        let plainText = rows.map(\.text).joined(separator: "\n")
        return PlayerLyrics(lines: lines, plainText: plainText, source: "Local")
    }
}
#endif
