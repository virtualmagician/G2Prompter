// Adapted from StageWizard, copyright (c) 2026 Marco Tempest. See LICENSE (MIT).
import Foundation

/// One timed subtitle line. `start`/`end` are MEDIA time of the owning cue's
/// SOURCE file — what an SRT written against that file gives — not wall-clock
/// and not trim-relative (see `PrompterClock.mediaTime`).
public struct PrompterLine: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String

    /// Times are sanitized (finite, `start ≥ 0`, `end ≥ start`) on every
    /// init AND decode, so a hand-edited or corrupt file can never hand the
    /// clock a negative or inverted interval.
    public init(id: UUID = UUID(), start: TimeInterval, end: TimeInterval, text: String) {
        self.id = id
        let safeStart = start.isFinite ? max(0, start) : 0
        self.start = safeStart
        self.end = end.isFinite ? max(end, safeStart) : safeStart
        self.text = text
    }

    private enum CodingKeys: String, CodingKey { case id, start, end, text }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            start: try c.decode(TimeInterval.self, forKey: .start),
            end: try c.decode(TimeInterval.self, forKey: .end),
            text: try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        )
    }
}

// MARK: - Clock

/// The prompter's clock rule — pure, so it is pinned by tests.
///
/// `CueInstance.elapsed` is the instance's position inside its trimmed pass
/// in WALL-CLOCK seconds (pinned: `duration`/`currentTime` report media ÷
/// rate, and `elapsed` subtracts the trim anchor). Subtitle times are MEDIA
/// time of the source file, so
///
///     mediaTime = trimIn + elapsed × rate
///
/// (rate 2 consumes two media seconds per wall second; a trim-in of 10 s
/// means the first frame played is already media second 10). Looping cues
/// fold `elapsed` per pass in the player, so the track restarts each pass.
public enum PrompterClock {
    public static func mediaTime(trimIn: TimeInterval, rate: Double, elapsed: TimeInterval) -> TimeInterval {
        let safeRate = rate.isFinite ? min(max(rate, 0.25), 4) : 1
        let safeElapsed = elapsed.isFinite ? max(0, elapsed) : 0
        let safeTrim = trimIn.isFinite ? max(0, trimIn) : 0
        return safeTrim + safeElapsed * safeRate
    }

    /// The line whose `[start, end)` contains `mediaTime`. `end` is
    /// EXCLUSIVE (a line that ends exactly when the next begins hands over
    /// cleanly) and a zero-length line is never current. With overlapping
    /// lines the latest-starting one wins; an exact tie keeps the first.
    public static func currentLine(at mediaTime: TimeInterval, in lines: [PrompterLine]) -> PrompterLine? {
        var best: PrompterLine?
        for line in lines where line.start <= mediaTime && mediaTime < line.end {
            if let current = best, current.start >= line.start { continue }
            best = line
        }
        return best
    }

    /// The first line starting strictly AFTER `mediaTime` (earliest start;
    /// an exact tie keeps authoring order).
    public static func nextLine(after mediaTime: TimeInterval, in lines: [PrompterLine]) -> PrompterLine? {
        var best: PrompterLine?
        for line in lines where line.start > mediaTime {
            if let candidate = best, candidate.start <= line.start { continue }
            best = line
        }
        return best
    }
}

// MARK: - Subtitle parser (SRT + basic WebVTT)

public struct SubtitleParseResult: Equatable, Sendable {
    public var lines: [PrompterLine]
    /// Blocks that looked like cues but could not be used (bad timing, end
    /// not after start, empty text, stray text with no timing line).
    public var skippedBlocks: Int

    public init(lines: [PrompterLine], skippedBlocks: Int) {
        self.lines = lines
        self.skippedBlocks = skippedBlocks
    }
}

public enum SubtitleParser {
    /// Decodes file bytes — UTF-8 (BOM or not), UTF-16 with a BOM, else
    /// Windows-1252 / Latin-1 — then parses.
    public static func parse(data: Data) -> SubtitleParseResult {
        parse(text: decode(data))
    }

    public static func decode(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) {
            return text
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .windowsCP1252) { return text }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// Parses SRT and basic WebVTT cues. Tolerates a BOM and CRLF / CR line
    /// endings, strips HTML-ish tags and `{\an8}`-style override tags (only
    /// brace spans that open with a backslash — a `{beat}` stays), joins
    /// multi-line text with "\n", keeps file order, and skips (and counts)
    /// malformed blocks. WebVTT `WEBVTT` / `NOTE` / `STYLE` / `REGION` blocks
    /// are skipped silently — they are not cues.
    public static func parse(text raw: String) -> SubtitleParseResult {
        var text = raw
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")

        var lines: [PrompterLine] = []
        var skipped = 0
        for block in blocks(of: text) {
            switch parseBlock(block) {
            case .cue(let line): lines.append(line)
            case .ignored: break
            case .malformed: skipped += 1
            }
        }
        return SubtitleParseResult(lines: lines, skippedBlocks: skipped)
    }

    // MARK: Blocks

    /// Groups the text into blank-line-separated blocks of non-empty lines.
    private static func blocks(of text: String) -> [[String]] {
        var blocks: [[String]] = []
        var current: [String] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty { blocks.append(current); current = [] }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { blocks.append(current) }
        return blocks
    }

    private enum BlockResult {
        case cue(PrompterLine)
        case ignored
        case malformed
    }

    private static func parseBlock(_ block: [String]) -> BlockResult {
        let first = block[0].trimmingCharacters(in: .whitespaces)
        // WebVTT non-cue blocks.
        if first.hasPrefix("WEBVTT") { return .ignored }
        for keyword in ["NOTE", "STYLE", "REGION"] where first == keyword || first.hasPrefix(keyword + " ") {
            return .ignored
        }

        // The timing line is the first or second line (an SRT counter / VTT
        // cue identifier may precede it).
        guard let timingIndex = block.prefix(2).firstIndex(where: { $0.contains("-->") }) else {
            return .malformed
        }
        guard let (start, end) = parseTiming(block[timingIndex]), end > start else { return .malformed }

        let textLines = block[(timingIndex + 1)...]
            .map { clean($0) }
            .filter { !$0.isEmpty }
        guard !textLines.isEmpty else { return .malformed }
        return .cue(PrompterLine(start: start, end: end, text: textLines.joined(separator: "\n")))
    }

    /// "00:00:01,000 --> 00:00:03,500" (SRT) or "00:01.000 --> 00:03.500
    /// align:start position:10%" (VTT: anything after the end time is cue
    /// settings and ignored).
    private static func parseTiming(_ line: String) -> (TimeInterval, TimeInterval)? {
        let sides = line.components(separatedBy: "-->")
        guard sides.count == 2 else { return nil }
        guard let startToken = sides[0].split(whereSeparator: \.isWhitespace).last,
              let endToken = sides[1].split(whereSeparator: \.isWhitespace).first,
              let start = parseTimestamp(String(startToken)),
              let end = parseTimestamp(String(endToken)) else { return nil }
        return (start, end)
    }

    /// "H:MM:SS,mmm" / "HH:MM:SS.mmm" (SRT, WebVTT) or hour-less "MM:SS.mmm"
    /// (WebVTT) → seconds; "," or "." as the decimal mark. nil when malformed
    /// or negative.
    public static func parseTimestamp(_ text: String) -> TimeInterval? {
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = normalized.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty else { return nil }
            if index == parts.count - 1 {
                // Seconds with optional fraction: digits [. digits]
                let pieces = part.split(separator: ".", omittingEmptySubsequences: false)
                guard pieces.count <= 2, pieces.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
                      !pieces[0].isEmpty, let value = Double(part), value.isFinite else { return nil }
                seconds = seconds * 60 + value
            } else {
                guard part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part) else { return nil }
                seconds = seconds * 60 + Double(value)
            }
        }
        // D77: a timestamp beyond 99:59:59.999 is malformed (the SRT time field has two hour digits); a line with
        // one is skipped on its existing path, so no absurd time ever enters a track.
        guard seconds <= 359_999.9995 else { return nil }
        return seconds
    }

    // MARK: Text cleaning

    /// HTML-ish tags (`<i>`, `</b>`, `<font color=…>`, `<c.yellow>`, `<v Name>`)
    /// and WebVTT inline timestamps (`<00:04.500>`). Deliberately NOT a bare
    /// `<…>`: a lyric like "5 < 6 > 3" must survive.
    private static let tagPattern = try! NSRegularExpression(pattern: "</?[A-Za-z][^>]*>|<\\d+:\\d+[:.\\d]*>")
    /// ASS/SSA override blocks — `{\an8}`, `{\i1}`, `{\pos(10,20)}` — which
    /// ALWAYS open with a backslash. A plain `{beat}` / `{pause}` is authored
    /// text (a stage direction) and must survive the import.
    private static let positioningPattern = try! NSRegularExpression(pattern: "\\{\\\\[^}]*\\}")

    private static func clean(_ line: String) -> String {
        var text = line
        for regex in [tagPattern, positioningPattern] {
            text = regex.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: ""
            )
        }
        for (entity, replacement) in [
            ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&"),
        ] {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        return text.trimmingCharacters(in: .whitespaces)
    }
}


// StageWizard line breaking, with lens width supplied by the caller.
enum PrompterReflow {
    /// Above this many words in ONE block the split is greedy (still the minimal count), not balanced.
    static let maxBalancedWords = 300

    static func normalizedWords(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init)
    }

    /// Above this many characters in ONE block the cost arithmetic is not used (see `balancedParts`).
    static let maxCostCharacters = 20_000

    static let closingMarks: Set<Character> = ["\"", "\u{201D}", "\u{2019}", "'", ")", "]", "\u{00BB}", "\u{203A}"]
    static let sentenceEnds: Set<Character> = [".", "!", "?", "\u{2026}"]
    static let clauseEnds: Set<Character> = [",", ";", ":", "\u{2014}", "\u{2013}"]
    /// Words a line should not END on (English and German; other languages simply have none): the break belongs before them.
    static let weakWords: Set<String> = [
        "a", "an", "the", "of", "to", "in", "on", "at", "by", "for", "with", "from", "into", "onto", "over", "under",
        "and", "or", "but", "nor", "as", "than", "that", "if", "my", "your", "his", "her", "its", "our", "their",
        "this", "these", "those", "no",
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "eines", "kein", "keine",
        "und", "oder", "aber", "zu", "zum", "zur", "im", "am", "an", "auf", "aus", "bei", "mit", "von", "vom",
        "f\u{00FC}r", "\u{00FC}ber", "unter", "durch", "nach", "vor", "als", "dass", "wenn", "mein", "meine", "dein",
        "deine", "sein", "seine", "ihr", "ihre", "unser", "unsere",
    ]
    static let sentencePenalty = 0
    static let clausePenalty = 8
    static let weakPenalty = 70
    static let plainPenalty = 30

    /// The penalty of breaking a line right AFTER `word`: 0 after a sentence end, 8 after a clause end (trailing closing
    /// marks are looked through), 70 after a weak word, else 30.
    static func breakPenalty(after word: String) -> Int {
        var chars = Substring(word)
        while let last = chars.last, closingMarks.contains(last) { chars = chars.dropLast() }
        if let last = chars.last {
            if sentenceEnds.contains(last) { return sentencePenalty }
            if clauseEnds.contains(last) { return clausePenalty }
        }
        let letters = word.lowercased().drop(while: { !$0.isLetter })
        var core = Substring(letters)
        while let last = core.last, !last.isLetter { core = core.dropLast() }
        return weakWords.contains(String(core)) ? weakPenalty : plainPenalty
    }

    /// The split of `words` into parts that each fit: the MINIMAL number k of parts first (never exceeded for a nicer
    /// break), then among the splits with k parts the one with the smallest integer cost, a tie to the split whose
    /// first differing break is earlier.
    ///
    ///     len_i = characters of part i (spaces inside it counted),  sum = Σ len_i,  dev_i = k·len_i − sum
    ///     cost  = 100 · Σ dev_i²  +  sum² · Σ penalty(word before each break)
    ///
    /// 100·Σdev² ÷ sum² is 100 × the sum of squared relative deviations of the parts from their mean length, so a
    /// penalty is in the same unit (hundredths of that sum). What that means: with two parts a comma is taken instead
    /// of a balanced plain break while the shorter part stays above roughly two thirds of the mean length; a sentence
    /// end a little further; a break after a weak word moves a word earlier or later whenever a plain break is near.
    /// A lone short word as a part costs about 100 or more, which no single better break pays for.
    ///
    /// Integers only, no floating point in the choice. OVERFLOW: with at most `maxCostCharacters` characters and at most
    /// `maxBalancedWords` words, dev_i ≤ k·len_i ≤ 300 × 20 000, so 100·Σdev² ≤ 100·k²·sum² ≤ 100 × 9·10⁴ × 4·10⁸ =
    /// 3.6·10¹⁵ and sum²·Σpenalty ≤ 4·10⁸ × 70 × 300 ≈ 8.4·10¹², far under Int.max (9.2·10¹⁸); a longer block takes the
    /// plain greedy split (still the minimal count, no preference for breaks).
    static func balancedParts(words: [String], fits: (String) -> Bool) -> [String] {
        let n = words.count
        guard n > 1 else { return [words.joined(separator: " ")] }
        // prefix[i] = characters of words[0..<i] joined with spaces plus the trailing separator, so a part's length is O(1).
        var starts = [Int](repeating: 0, count: n + 1)
        for i in 0..<n { starts[i + 1] = starts[i] + words[i].count + 1 }
        func length(_ i: Int, _ j: Int) -> Int { starts[j] - starts[i] - 1 }
        // The balanced split keeps tables of about n² entries and squares lengths; a block of absurd size takes the greedy split.
        if n > maxBalancedWords || starts[n] - 1 > maxCostCharacters {
            var parts: [String] = []
            var current = words[0]
            for word in words.dropFirst() {
                let longer = current + " " + word
                if fits(longer) { current = longer } else { parts.append(current); current = word }
            }
            parts.append(current)
            return parts
        }
        // reach[i]: the largest j such that words[i..<j] is one part (a lone word always is, whether it fits or not).
        // Fitting is taken as monotone: once a longer run does not fit, no longer one does.
        var reach = [Int](repeating: 0, count: n)
        for i in 0..<n {
            var j = i + 1
            var text = words[i]
            while j < n {
                let longer = text + " " + words[j]
                if !fits(longer) { break }
                text = longer
                j += 1
            }
            reach[i] = j
        }
        // The minimal number of parts: fewest[i] = parts needed for words[i...].
        var fewest = [Int](repeating: 0, count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            var low = Int.max
            for j in (i + 1)...reach[i] { low = min(low, fewest[j] + 1) }
            fewest[i] = low
        }
        let k = fewest[0]
        let sum = starts[n] - 1 - (k - 1)
        let sumSquared = sum * sum
        let penalty = words.map { breakPenalty(after: $0) }
        // cost[left][i]: the smallest cost of splitting words[i...] into exactly `left` parts (nil = impossible).
        var cost = [[Int?]](repeating: [Int?](repeating: nil, count: n + 1), count: k + 1)
        cost[0][n] = 0
        if k >= 1 {
            for left in 1...k {
                for i in 0..<n {
                    var value: Int?
                    for j in (i + 1)...reach[i] {
                        guard let rest = cost[left - 1][j] else { continue }
                        let dev = k * length(i, j) - sum
                        let candidate = 100 * dev * dev + (j < n ? sumSquared * penalty[j - 1] : 0) + rest
                        if value == nil || candidate < value! { value = candidate }
                    }
                    cost[left][i] = value
                }
            }
        }
        // Reconstruct, taking the earliest break among equally cheap choices.
        var parts: [String] = []
        var i = 0
        var left = k
        while i < n, left > 0 {
            guard let target = cost[left][i] else { break }
            var chosen = min(n, i + 1)
            for j in (i + 1)...reach[i] {
                guard let rest = cost[left - 1][j] else { continue }
                let dev = k * length(i, j) - sum
                if 100 * dev * dev + (j < n ? sumSquared * penalty[j - 1] : 0) + rest == target { chosen = j; break }
            }
            parts.append(words[i..<chosen].joined(separator: " "))
            i = chosen
            left -= 1
        }
        if i < n { parts.append(words[i...].joined(separator: " ")) }
        return parts
    }
}
