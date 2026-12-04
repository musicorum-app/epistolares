import Foundation

enum LastFMNameCleaner {
    private static let albumPatterns = [
        #"\s*-\s*(EP|Single)\s*$"#,
    ]

    private static let trackPatterns = [
        #"\s*\(feat\.[^)]*\)\s*$"#,
        #"\s*-\s*.*\bVersion\s*$"#,
        #"\s*-\s*.*\bRemaster(ed)?\s*$"#,
        #"\s*-\s*.*\bRemaster(ed)?\s+Version\s*$"#,
        #"\s*-\s*Remaster(ed)?\s+.*$"#,
    ]

    static func cleanAlbumName(_ name: String) -> String {
        strip(name, patterns: albumPatterns)
    }

    static func cleanTrackName(_ name: String) -> String {
        strip(name, patterns: trackPatterns)
    }

    /// Removes the appended "Read more on Last.fm" link (and, for bios, a trailing CC license notice)
    /// to summary/content text.
    static func stripReadMoreLink(_ text: String?) -> String? {
        guard let text else { return nil }
        guard let range = text.range(of: "<a href=\"https://www.last.fm/music/") else { return text }
        let trimmed = text[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func strip(_ name: String, patterns: [String]) -> String {
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(name.startIndex..., in: name)
            if let match = regex.firstMatch(in: name, range: range) {
                let cleaned = (name as NSString).replacingCharacters(in: match.range, with: "")
                return cleaned.trimmingCharacters(in: .whitespaces)
            }
        }
        return name
    }
}
