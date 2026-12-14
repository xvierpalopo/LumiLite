import Foundation
import Testing
@testable import LumiLiteCore

@Suite("LRCParser")
struct LRCParserTests {
    @Test("Parses timestamps and multi-timestamp lines chronologically")
    func parsesTimestampsAndMultiTimestampLinesChronologically() {
        let lrc = """
        [ti:Test Song]
        [ar:Test Artist]
        [00:10.50][00:40.250]Chorus line
        [00:05.00]First verse
        """

        let lines = LRCParser.parse(lrc)
        #expect(lines.count == 3)
        #expect(abs(lines[0].time - 5.0) < 0.001)
        #expect(lines[0].text == "First verse")
        #expect(abs(lines[1].time - 10.5) < 0.001)
        #expect(lines[1].text == "Chorus line")
        #expect(abs(lines[2].time - 40.25) < 0.001)
        #expect(lines[2].text == "Chorus line")
    }

    @Test("Applies positive and negative offset with clamping")
    func appliesPositiveAndNegativeOffsetWithClamping() {
        let positive = """
        [offset:+500]
        [00:00.20]Intro
        [00:02.00]Line two
        """
        let posLines = LRCParser.parse(positive)
        #expect(posLines.count == 2)
        #expect(abs(posLines[0].time - 0.0) < 0.001)
        #expect(abs(posLines[1].time - 1.5) < 0.001)

        let negative = """
        [offset:-500]
        [00:02.00]Delayed line
        """
        let negLines = LRCParser.parse(negative)
        #expect(abs(negLines[0].time - 2.5) < 0.001)
    }

    @Test("Binary search finds active lyric line")
    func activeLineBinarySearch() {
        let lines = LRCParser.parse("""
        [00:05.00]A
        [00:10.00]B
        [00:20.00]C
        """)

        #expect(LRCParser.activeLineIndex(in: lines, at: 4.99) == nil)
        #expect(LRCParser.activeLineIndex(in: lines, at: 5.00) == 0)
        #expect(LRCParser.activeLineIndex(in: lines, at: 15.00) == 1)
        #expect(LRCParser.activeLineIndex(in: lines, at: 99.00) == 2)
    }
}
