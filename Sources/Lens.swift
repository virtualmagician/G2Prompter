import Foundation

enum Position: String, Codable, CaseIterable { case top, middle, bottom }
enum Gap: String, Codable, CaseIterable { case clear, brief, hold }

struct Reading: Codable, Equatable {
    var enabled = true
    var count = 8
    var focus = 3
    var past = 1
    var future = 3
    var columns = 50
    var valid: Bool {
        (6...8).contains(count) && (2...4).contains(focus) &&
        (0...3).contains(past) && (0...3).contains(future) && (28...54).contains(columns)
    }
}

struct Settings: Equatable, Codable {
    // Older presets have no script layout. Preserve all their cue-mode values.
    var scriptOptions: Reading?
    var useVoice: Bool?
    var speechMode: Bool {
        get { useVoice ?? false }
        set { useVoice = newValue }
    }
    var reading: Reading {
        get { scriptOptions ?? Reading() }
        set { scriptOptions = newValue }
    }
    var columns = 40
    var rows = 2
    var position: Position = .middle
    var preview = true
    var marker = true
    var gap: Gap = .brief
    var lead = 0.0
    var rate = 1.0
    var loop = false
    var valid: Bool {
        (18...44).contains(columns) && (1...3).contains(rows) &&
        (-3...3).contains(lead) && (0.5...2).contains(rate) && reading.valid
    }
}

struct LensRow: Equatable {
    var text: String
    var brightness: Int
}

/// Cue view uses a single multiline region. Script view uses one region per
/// line so each gets its own brightness, independent of system brightness.
struct LensFrame: Equatable {
    static let pitch = 32
    var x: Int
    var y: Int
    var regions: [LensRow]

    init(x: Int, y: Int, text: String) {
        self.x = x
        self.y = y
        regions = [LensRow(text:text, brightness:4)]
    }
    init(scriptRows: [LensRow]) {
        x = 16
        y = (288 - scriptRows.count * Self.pitch) / 2
        regions = scriptRows
    }

    var compact: Bool { regions.count > 1 }
    var width: Int { 576 - x * 2 }
    var height: Int { compact ? Self.pitch : 288 - y }
    var text: String {
        if regions.allSatisfy({ $0.text == " " }) { return " " }
        return regions.map(\.text).joined(separator:"\n")
    }
    func blanked() -> Self {
        var copy = self
        for i in regions.indices { copy.regions[i].text = " " }
        return copy
    }
    func canReplaceText(of old: Self) -> Bool {
        !compact && !old.compact && x == old.x && y == old.y
    }
}

struct Page: Equatable {
    var start: Double
    var rows: [String]
}

struct Display: Equatable {
    var frame: LensFrame
    var current: Int?
    var next: Int?
    var part = 0
    var count = 0
    var held = false
}

/// Keep the media clock independent of the drawing and radio layers.
/// An eventual show host supplies mediaTime instead of the rehearsal clock.
struct Script {
    let lines: [PrompterLine]
    let pages: [[Page]]
    let end: Double
    private let latestEnd: [Double]
    private let x: Int
    private let y: Int
    private let rows: Int
    private let showNext: Bool
    private let marker: Bool
    private let position: Position
    private let reading: Reading
    private let rowStart: [Int]
    private let scriptRows: [String]

    init(lines source: [PrompterLine], settings: Settings, g1: Bool = false) {
        var s = settings
        if g1 {
            // Derived only. The user's G2 layout must survive a model switch.
            s.reading.enabled = true
            s.reading.count = 5
            s.reading.focus = 3
            s.reading.past = 4
            s.reading.future = 4
            s.marker = true
        }
        let usable = source.filter { !$0.text.isEmpty }
        let ordered = s.speechMode ? usable : usable.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        lines = ordered
        var high = 0.0
        latestEnd = ordered.map { high = max(high, $0.end); return high }
        end = high
        x = Self.inset(s.columns)
        let maxHeight = (s.preview ? 2 * s.rows + 1 : s.rows) * 32 + 8
        switch s.position {
        case .top: y = 12
        case .middle: y = (288 - maxHeight) / 2
        case .bottom: y = 288 - maxHeight - 12
        }
        rows = s.rows
        showNext = s.preview
        marker = s.marker
        position = s.position
        reading = s.reading
        let blocks = ordered.map { Self.paginate($0, settings: s, g1:g1) }
        pages = blocks
        if s.reading.enabled {
            var cursor = 0
            rowStart = blocks.map { pages in
                defer { cursor += pages.count }
                return cursor
            }
            scriptRows = blocks.flatMap { $0.map { $0.rows[0] } }
        } else {
            rowStart = []
            scriptRows = []
        }
    }

    private static func inset(_ columns: Int) -> Int { 18 + (44 - columns) * 4 }

    // The G2 uses a fixed proportional face. Leave extra room for wide glyphs,
    // the marker and firmware variation. A second budget bounds UTF-8 wire size.
    static func fits(_ row: String, columns: Int) -> Bool {
        guard row.utf8.count <= 136, row.count <= columns else { return false }
        var pixels = 0
        for c in row {
            if " .,'!:;ilI|".contains(c) { pixels += 7 }
            else if "WwMm%@#&".contains(c) { pixels += 21 }
            else if c.isASCII { pixels += c.isUppercase ? 16 : 13 }
            else { pixels += 25 }
        }
        return pixels <= 576 - inset(columns) * 2 - 44
    }

    // Rounded advances in pixels for printable ASCII, measured with
    // @evenrealities/pretext. Reserve 44 px for marker, kerning and padding.
    private static let advances = [
        5,4,6,15,13,14,16,4,7,7,8,10,5,10,5,8,12,8,12,12,13,12,12,13,12,12,4,5,10,10,10,12,
        17,14,12,12,12,11,11,12,12,6,9,12,10,16,12,12,12,12,12,12,12,12,14,16,14,14,13,7,8,7,10,9,
        4,12,11,11,11,11,10,11,11,4,7,10,4,16,11,11,11,11,8,11,8,12,12,16,12,12,10,9,4,9,16
    ]
    static func fitsScript(_ text: String, columns: Int) -> Bool {
        guard text.utf8.count <= 112, text.count <= columns else { return false }
        var pixels = 0
        for scalar in text.unicodeScalars {
            let code = Int(scalar.value)
            pixels += (32...126).contains(code) ? advances[code-32] : 25
        }
        return pixels <= 500
    }

    static func paginate(_ line: PrompterLine, settings s: Settings, g1: Bool = false) -> [Page] {
        let clean = line.text
            .replacingOccurrences(of: "…", with: "...")
            .replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression)
            .replacingOccurrences(of: "[“”]", with: "\"", options: .regularExpression)
            .replacingOccurrences(of: "[—–]", with: "-", options: .regularExpression)
        let mode = s.reading
        let pageSize = mode.enabled ? 1 : s.rows
        func fitsRow(_ str: String) -> Bool {
            if g1 {
                // Reserve the marker and gutter inside the 472px manual view.
                // Limit all five rows including markers and line breaks to <480 bytes.
                guard str.utf8.count <= 88, str.count <= 38 else { return false }
                var width = 0
                for scalar in str.unicodeScalars {
                    let code = Int(scalar.value)
                    width += (32...126).contains(code) ? advances[code-32] + 1 : 25
                }
                return width <= 426
            }
            return mode.enabled ? fitsScript(str, columns: mode.columns) : fits(str, columns: s.columns)
        }
        var output: [String] = []
        var words: [String] = []
        func flush() {
            if !words.isEmpty {
                output += PrompterReflow.balancedParts(words: words, fits: fitsRow)
                words.removeAll(keepingCapacity: true)
            }
        }
        for word in PrompterReflow.normalizedWords(clean) {
            if fitsRow(word) { words.append(word); continue }
            // An unbroken word has to continue on the next line. Never drop a suffix.
            flush()
            var piece = ""
            for ch in word {
                let glyph = ch.utf8.count <= (g1 ? 88 : 136) ? String(ch) : "?"
                if !fitsRow(piece + glyph) && !piece.isEmpty { output.append(piece); piece = "" }
                piece += glyph
            }
            if !piece.isEmpty { output.append(piece) }
        }
        flush()
        guard !output.isEmpty else { return [Page(start: line.start, rows: [" "])] }
        let total = Double(output.joined(separator: " ").count)
        var used = 0
        var pages: [Page] = []
        for base in stride(from: 0, to: output.count, by: pageSize) {
            let part = Array(output[base..<min(base + pageSize, output.count)])
            let time = line.start + (line.end - line.start) * (Double(used) / total)
            pages.append(.init(start: time, rows: part))
            used += part.joined(separator: " ").count + 1
        }
        return pages
    }

    private func readingFrame(active: Int?, next: Int?, part: Int) -> LensFrame {
        let anchor = active.map { rowStart[$0] + part } ?? next.map { rowStart[$0] }
        let start = max(0, (anchor ?? 0) - (reading.focus - 1))
        let rows = (start..<start + reading.count).map { index -> LensRow in
            guard let anchor, scriptRows.indices.contains(index) else {
                return LensRow(text:" ", brightness:reading.future)
            }
            let now = active != nil && index == anchor
            let level = now ? 4 : (index < anchor ? reading.past : reading.future)
            let prefix = marker ? (now ? ">  " : "    ") : ""
            return LensRow(text:prefix + scriptRows[index], brightness:level)
        }
        return LensFrame(scriptRows:rows)
    }

    func display(at t: Double, gap: Gap) -> Display {
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lines[mid].start <= t { lo = mid + 1 } else { hi = mid }
        }
        let next = lo < lines.count ? lo : nil
        var active: Int?
        var held = false
        var i = lo - 1
        while i >= 0 && latestEnd[i] > t {
            if let best = active, lines[best].start > lines[i].start { break }
            if lines[i].end > t { active = i }
            i -= 1
        }
        if active == nil, let next, lo > 0, gap != .clear,
           gap == .hold || lines[next].start - latestEnd[lo - 1] <= 0.350001 {
            let last = latestEnd[lo - 1]
            active = lines[..<lo].lastIndex { $0.end == last }
            held = true
        }
        let part = active.flatMap { pages[$0].lastIndex { $0.start <= t } } ?? 0
        return display(active:active, next:next, part:part, held:held, timed:true)
    }

    // The voice cursor addresses the source and its wrapped parts directly.
    // It does not synthesize a media timestamp or consult the gap policy.
    func display(cue: Int, part: Int) -> Display {
        guard lines.indices.contains(cue) else {
            return display(active:nil,next:nil,part:0,held:false,timed:false)
        }
        return display(active:cue, next:cue+1 < lines.count ? cue+1 : nil,
                       part:min(max(0,part),pages[cue].count-1), held:false, timed:false)
    }

    private func display(active: Int?, next: Int?, part: Int, held: Bool, timed: Bool) -> Display {
        let count = active.map { pages[$0].count } ?? 0
        if reading.enabled {
            let frame = readingFrame(active:active, next:next, part:part)
            return Display(frame:frame, current:active, next:next, part:part, count:count, held:held)
        }
        let currentRows = active.map { pages[$0][part].rows } ?? []
        var upcoming = next.map { pages[$0][0].rows } ?? []
        if let active, part + 1 < count,
           !timed || (next.map({ pages[active][part+1].start < lines[$0].start }) ?? true) {
            upcoming = pages[active][part+1].rows
        }
        let indent = marker ? "    " : ""
        var content = currentRows.enumerated().map { (idx, row) in
            (idx == 0 && marker ? ">  " : indent) + row
        }
        if showNext && !upcoming.isEmpty {
            if content.isEmpty { content = [" "] }
            content += [" "] + upcoming.map { indent + $0 }
        }
        let capacity = showNext ? 2 * rows + 1 : rows
        let spare = max(0, capacity - content.count)
        // Keep the last spoken row on the same baseline as the preview wraps.
        let middle = showNext ? rows - max(1,currentRows.count) : spare / 2
        let leading = position == .middle ? middle : (position == .bottom ? spare : 0)
        let rendered = content.isEmpty ? " " : String(repeating: " \n", count: leading) + content.joined(separator: "\n")
        return Display(frame: LensFrame(x: x, y: y, text: rendered), current: active, next: next,
                       part: part, count: count, held: held)
    }
}

struct RehearsalClock {
    var anchor: Double = 0
    var since: Double?
    var rate: Double = 1
    var playing: Bool { since != nil }

    func time(_ now: Double) -> Double {
        guard let since else { return anchor }
        return anchor + PrompterClock.mediaTime(trimIn: 0, rate: rate, elapsed: now - since)
    }

    mutating func set(_ seconds: Double, running: Bool, now: Double, speed: Double) {
        anchor = seconds
        since = running ? now : nil
        rate = speed
    }
}

func timecode(_ seconds: Double, precision: Bool = true) -> String {
    if seconds < 0 { return "−" + timecode(-seconds, precision: precision) }
    let ticks = Int((seconds * 1000).rounded())
    let base = String(format: "%02d:%02d", ticks / 60_000, ticks / 1000 % 60)
    return precision ? base + String(format: ".%03d", ticks % 1000) : base
}
