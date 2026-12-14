import Foundation

public enum TrackNormalizer {
    private static let modifierKeywords: [String] = [
        "remaster", "live", "edit", "mix", "remix", "feat", "ft.", "featuring",
        "deluxe", "sped up", "slowed", "acoustic", "mono", "stereo", "version",
        "bonus", "explicit", "clean", "radio", "extended", "instrumental",
        "original", "reissue", "anniversary", "demo", "session"
    ]

    public static func isAdvertisement(title: String, artist: String) -> Bool {
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedArtist.isEmpty else { return false }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmedTitle == "advertisement" {
            return true
        }
        if trimmedTitle == "spotify" || trimmedTitle == "spotify free" || trimmedTitle == "spotify premium" {
            return true
        }
        return false
    }

    public static func normalizeTitle(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        // Strip parenthesized or bracketed segments containing known modifiers or a 4-digit year.
        text = stripModifierGroups(in: text, open: "(", close: ")")
        text = stripModifierGroups(in: text, open: "[", close: "]")

        // Strip trailing " - <modifier>" suffixes.
        if let dashRange = text.range(of: " - ", options: .backwards) {
            let suffix = String(text[dashRange.upperBound...])
            if containsModifier(suffix) {
                text = String(text[..<dashRange.lowerBound])
            }
        }

        // Collapse whitespace.
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        return collapsed.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : collapsed
    }

    public static func normalizeArtist(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let separators = [",", ";", " feat.", " feat ", " ft.", " ft ", " featuring "]
        var earliestIndex = trimmed.endIndex
        let lowered = trimmed.lowercased()

        for sep in separators {
            if let range = lowered.range(of: sep) {
                let offset = lowered.distance(from: lowered.startIndex, to: range.lowerBound)
                let idx = trimmed.index(trimmed.startIndex, offsetBy: offset)
                if idx < earliestIndex {
                    earliestIndex = idx
                }
            }
        }

        let primary = String(trimmed[..<earliestIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        return primary.isEmpty ? trimmed : primary
    }

    private static func stripModifierGroups(in input: String, open: Character, close: Character) -> String {
        var result = input
        while let start = result.firstIndex(of: open),
              let end = result[start...].firstIndex(of: close),
              end > start {
            let inner = String(result[result.index(after: start)..<end])
            if containsModifier(inner) {
                result.removeSubrange(start...end)
            } else {
                break
            }
        }
        return result
    }

    private static func containsModifier(_ segment: String) -> Bool {
        let lower = segment.lowercased()
        for keyword in modifierKeywords {
            if lower.contains(keyword) {
                return true
            }
        }
        if let regex = try? NSRegularExpression(pattern: #"\b(19|20)\d{2}\b"#) {
            let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
            if regex.firstMatch(in: lower, range: range) != nil {
                return true
            }
        }
        return false
    }
}
