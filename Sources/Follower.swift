import Foundation

struct ScriptPosition: Equatable, Codable {
    var cue = 0
    var part = 0
}

/// Follow a bounded neighborhood of the script. There is no clock in this
/// type. Only matching speech or an explicit seek can move the reading line.
struct Follower {
    private var words = [String]()
    private var offsets = [[Int]]()
    private var locations = [ScriptPosition]()
    private(set) var cursor = 0
    private(set) var position = ScriptPosition()
    private var partial = [String]()
    private var tail = [String]()
    private var lastStart: Double?
    private var finalizedThrough = -Double.infinity
    var finished: Bool { !words.isEmpty && cursor >= words.count }

    init(pages: [[Page]] = []) {
        for (cue,parts) in pages.enumerated() {
            var starts = [Int]()
            for (part,page) in parts.enumerated() {
                starts.append(words.count)
                let tokens = Self.tokens(page.rows.joined(separator:" "))
                words.append(contentsOf:tokens)
                locations.append(contentsOf:repeatElement(ScriptPosition(cue:cue,part:part),count:tokens.count))
            }
            offsets.append(starts)
        }
    }

    static func tokens(_ text: String) -> [String] {
        let normalized = text.folding(options:[.diacriticInsensitive,.caseInsensitive,.widthInsensitive],
                                      locale:Locale(identifier:"en_US_POSIX"))
            .replacingOccurrences(of:"’",with:"")
            .replacingOccurrences(of:"'",with:"")
            .replacingOccurrences(of:"&",with:" and ")
        return normalized.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    mutating func seek(_ requested: ScriptPosition) {
        guard offsets.indices.contains(requested.cue), !offsets[requested.cue].isEmpty else { return }
        position = ScriptPosition(cue:requested.cue,part:min(max(requested.part,0),offsets[requested.cue].count-1))
        cursor = offsets[position.cue][position.part]
        resetInput()
    }

    mutating func resetInput() {
        lastStart = nil
        finalizedThrough = -.infinity
        partial = []
        tail = []
    }

    // Progressive results replace the last volatile phrase, so only feed a
    // changed suffix. A final result may instead finalize just its prefix.
    mutating func hear(_ text: String, start: Double, end: Double, isFinal: Bool) {
        guard end > finalizedThrough, !finished, !words.isEmpty else { return }
        let current = Self.tokens(text)
        if let previous = lastStart, abs(previous-start) > 0.015 { partial = [] }
        var common = 0
        while common < partial.count && common < current.count && partial[common] == current[common] {
            common += 1
        }
        if common < partial.count && common < current.count {
            tail.removeLast(min(partial.count-common,tail.count))
        }
        for token in current.dropFirst(common) where !finished { consume(token) }
        if isFinal {
            finalizedThrough = end
            if common == current.count && partial.count > common {
                partial = Array(partial.dropFirst(common))
                lastStart = end
            } else {
                partial = []
                lastStart = nil
            }
        } else {
            lastStart = start
            partial = current
        }
    }

    private mutating func consume(_ word: String) {
        tail.append(word)
        if tail.count > 12 { tail.removeFirst() }
        if words[cursor] == word {
            cursor += 1
        } else {
            // Score local alignments ending on the newly heard word. Recent
            // matches behind the cursor explain repeats without rewinding.
            let low = max(0,cursor-14), high = min(words.count,cursor+46)
            guard tail.count >= 2, words[cursor..<high].contains(word) else { return }
            var row = [Int](repeating:0,count:high-low+1)
            var score = 0, best = cursor
            for (i,heard) in tail.enumerated() {
                var last = 0
                for j in low..<high {
                    let col = j-low+1
                    let above = row[col]
                    let same = words[j] == heard
                    let matched = last + (same ? (heard.count > 3 ? 6 : 4) : -4)
                    row[col] = max(0,matched,above-3,row[col-1]-3)
                    last = above
                    if i == tail.count-1 && same {
                        let distance = j+1-cursor
                        let value = matched - max(0,distance-1)/4
                        if value > score {
                            score = value
                            best = j+1
                        }
                    }
                }
            }
            let gap = best-cursor
            // Never jump away on one stray word, even if it is nearby.
            guard gap > 0, score >= (gap > 12 ? 13 : gap > 5 ? 10 : 7) else { return }
            cursor = best
        }
        // Never give old matched words credit toward a fresh jump. A partial
        // "a" in "augmented" must not skip ahead to the next article.
        tail.removeAll(keepingCapacity:true)
        position = locations[min(cursor,locations.count-1)]
    }
}
