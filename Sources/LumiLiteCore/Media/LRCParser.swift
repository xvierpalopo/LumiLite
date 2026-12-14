import Foundation

public enum LRCParser {
    private static let timestampRegex: NSRegularExpression = {
        // Matches [mm:ss], [mm:ss.xx], [mm:ss.xxx], or [mm:ss:xx]
        try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    }()

    private static let offsetRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"^\[offset:\s*([+-]?\d+)\s*\]$"#, options: [.caseInsensitive])
    }()

    public static func parse(_ lrc: String) -> [LyricLine] {
        var offsetMs: Int = 0
        var rawEntries: [(time: TimeInterval, text: String)] = []

        let lines = lrc.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let fullRange = NSRange(line.startIndex..<line.endIndex, in: line)
            if let offsetMatch = offsetRegex.firstMatch(in: line, range: fullRange),
               let valueRange = Range(offsetMatch.range(at: 1), in: line),
               let parsedOffset = Int(line[valueRange]) {
                offsetMs = parsedOffset
                continue
            }

            let matches = timestampRegex.matches(in: line, range: fullRange)
            guard !matches.isEmpty else { continue }

            let lyricText = timestampRegex.stringByReplacingMatches(
                in: line,
                range: fullRange,
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)

            for match in matches {
                guard let minRange = Range(match.range(at: 1), in: line),
                      let secRange = Range(match.range(at: 2), in: line),
                      let minutes = Double(line[minRange]),
                      let seconds = Double(line[secRange]) else {
                    continue
                }

                var fractional: Double = 0
                if match.range(at: 3).location != NSNotFound,
                   let fracRange = Range(match.range(at: 3), in: line) {
                    let fracStr = String(line[fracRange])
                    if let fracVal = Double(fracStr) {
                        switch fracStr.count {
                        case 1: fractional = fracVal / 10.0
                        case 2: fractional = fracVal / 100.0
                        default: fractional = fracVal / 1000.0
                        }
                    }
                }

                let rawTime = minutes * 60.0 + seconds + fractional
                rawEntries.append((time: rawTime, text: lyricText))
            }
        }

        let offsetSeconds = Double(offsetMs) / 1000.0
        let adjusted = rawEntries
            .map { (time: max(0, $0.time - offsetSeconds), text: $0.text) }
            .sorted { $0.time < $1.time }

        return adjusted.enumerated().map { idx, entry in
            LyricLine(id: idx, time: entry.time, text: entry.text)
        }
    }

    public static func activeLineIndex(in lines: [LyricLine], at position: TimeInterval) -> Int? {
        guard !lines.isEmpty, position >= lines[0].time else { return nil }

        var low = 0
        var high = lines.count - 1
        var best = 0

        while low <= high {
            let mid = low + (high - low) / 2
            if lines[mid].time <= position {
                best = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best
    }
}
