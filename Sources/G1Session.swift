import Foundation

/// G1 uses Nordic UART on each arm. The display is a single UTF-8 page.
/// Pair only the two halves of the same advertised channel.
struct G1Temple {
    let group: String
    let side: String
    init?(_ name: String) {
        let parts = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased().split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count >= 4, ["EVEN G1", "G1"].contains(parts[0]),
              !parts[1].isEmpty, ["L","R"].contains(parts[2]), !parts[3].isEmpty else { return nil }
        group = String(parts[1])
        side = String(parts[2])
    }
}

/// Cache only reports from this connection. A temple identifies the source
/// of a reading, not necessarily an independent battery.
struct G1Battery: Equatable {
    private(set) var left: Int?
    private(set) var right: Int?
    private(set) var chargingCase: Int?

    mutating func receive(_ bytes: Data, fromLeft: Bool) {
        guard bytes.count >= 3, bytes[0] == 0xf5, bytes[2] <= 100 else { return }
        let value = Int(bytes[2])
        switch bytes[1] {
        case 0x0a:
            if fromLeft { left = value } else { right = value }
        case 0x0f: chargingCase = value
        default: break
        }
    }

    var glassesText: String? {
        if let left, let right, left != right { return "L \(left)%  R \(right)%" }
        return (left ?? right).map { "\($0)%" }
    }

    var line: String? {
        var parts = [String]()
        if let glassesText { parts.append("G1 \(glassesText)") }
        if let chargingCase { parts.append("Case \(chargingCase)%") }
        return parts.isEmpty ? nil : parts.joined(separator:"   ")
    }
}

/// A single transaction sends a complete page to the left, then the right.
/// An in-flight page is immutable. The next page is always the latest one.
struct G1Session {
    struct Write {
        let left: Bool
        let data: Data
    }
    // Use an empty full-width page to enter manual mode. Starting with
    // 0x31 can leave the firmware's Even AI listening screen on the left.
    // Sending script text in 0x71 would leave glyphs behind the narrower 0x51.
    private enum Surface {
        case primer, pinned, plain
        var status: UInt8 { self == .pinned ? 0x51 : 0x71 }
    }
    private struct Page {
        let text: String
        let surface: Surface
        let chunks: [Data]
        let leftOnly: Bool
        var left = true
        var index = 0
        var sentAt: Double?
        var chunk: Data { chunks[index] }
    }
    private var page: Page?
    private var setupAfter: Double
    private var setupLeft = true
    private var setupRight = true
    private var settleUntil = 0.0
    private var sequence: UInt8 = 0
    private var beat: UInt8 = 0
    private var nextBeat = 0.0
    private var sendRightBeat = false
    private var shown: String?
    private var surface: Surface?
    private var retries = 0
    private(set) var failure: String?
    private(set) var live = false
    private var ignoreCloseUntil = -Double.infinity
    private var repeatLeftAt = Double.infinity
    private var idleRefreshAt = Double.infinity
    private var tapDue: Double?
    private var lastDouble = -Double.infinity
    var canEnableMic: Bool { live && (page == nil || page?.leftOnly == true) && shown != nil }

    init(readyAt: Double = 0) {
        setupAfter = readyAt
    }

    // Keep the whole page within the 480-byte G1 buffer. Never split a UTF-8
    // scalar at the BLE write limit. Header fields 5 and 6 are position zero.
    static func packets(_ text: String, seq: UInt8, status: UInt8, mtu: Int) -> [Data] {
        let limit = min(176, mtu - 9)
        guard limit >= 4, text.utf8.count <= 480 else { return [] }
        var bodies = [Data()]
        for scalar in (text.isEmpty ? " " : text).unicodeScalars {
            let bytes = scalar.utf8
            if bodies[bodies.count - 1].count + bytes.count > limit { bodies.append(Data()) }
            bodies[bodies.count - 1].append(contentsOf:bytes)
        }
        return bodies.enumerated().map { i, body in
            Data([0x4e, seq, UInt8(bodies.count), UInt8(i), status, 0, 0, 0, 1]) + body
        }
    }

    mutating func refresh() { shown = nil }

    // A G1 double tap can arrive as a single tap followed by a page-close
    // notification. Delay the single so it cannot stop or start the mic first.
    mutating func singleTap(at t: Double) {
        guard live, surface == .pinned, tapDue == nil, t - lastDouble > 0.30 else { return }
        tapDue = t + 0.30
    }

    mutating func takeSingleTap(at t: Double) -> Bool {
        guard let due = tapDue, t >= due else { return false }
        tapDue = nil
        return t - due < 1
    }

    mutating func cancelTap() { tapDue = nil }

    // F5 00 closes the page. The firmware can echo it while transitioning
    // from full-width text to manual mode. Only a new tap changes visibility.
    mutating func doubleTap(at t: Double) -> Bool {
        tapDue = nil
        guard live, surface == .pinned, t - lastDouble > 0.60, t >= ignoreCloseUntil else { return false }
        lastDouble = t
        reopen(at:t)
        return true
    }

    // Preserve both links, the sequence counter and the user's playback state.
    // An Even AI hold normally ends with F5 18. Bound the wait if it gets lost.
    mutating func reopen(at t: Double, holding: Bool = false) {
        tapDue = nil
        page = nil
        surface = nil
        shown = nil
        retries = 0
        repeatLeftAt = .infinity
        settleUntil = t + (holding ? 2.0 : 0.22)
    }

    private mutating func retry(_ problem: String) {
        let optionalRedraw = page?.leftOnly == true
        page = nil
        // A courtesy redraw must never tear down a working pair.
        if optionalRedraw { return }
        shown = nil
        retries += 1
        if retries > 2 { failure = problem }
    }

    /// G1 1.6.6 sends CB on intermediate chunks and C9 on the final one.
    /// The right final acknowledgement may carry the sequence and chunk.
    @discardableResult mutating func receive(_ bytes: Data, left: Bool) -> Bool {
        guard bytes.count >= 2, bytes.first == 0x4e,
              var p = page, p.sentAt != nil, p.left == left else { return false }
        let b = Array(bytes)
        if b[1] == 0xca { retry("G1 rejected the text page."); return false }
        let last = p.index + 1 == p.chunks.count
        guard b[1] == 0xc9 || (!last && b[1] == 0xcb) else { return false }
        if !left && last && b.count >= 5 && b[3] != 0 &&
           (b[2] != p.chunk[1] || b[3] != p.chunk[2] || b[4] != p.chunk[3]) { return false }
        if last && p.leftOnly {
            page = nil
        } else if last && !left {
            let sent = p.sentAt ?? 0
            if p.surface == .primer {
                // Left ACKs receipt before drawing. Let it finish clearing.
                settleUntil = sent + 0.12
                shown = nil
            } else {
                if surface == .primer && p.surface == .pinned {
                    ignoreCloseUntil = sent + 0.30
                    // Repeat the latest frame once on the left, even during
                    // speech, in case the firmware drew its overlay late.
                    repeatLeftAt = sent + 0.50
                } else {
                    repeatLeftAt = .infinity
                }
                shown = p.text
                idleRefreshAt = sent + 4
                live = true
            }
            surface = p.surface
            retries = 0
            page = nil
        } else {
            if last { p.left = false; p.index = 0 }
            else { p.index += 1 }
            p.sentAt = nil
            page = p
        }
        return true
    }

    mutating func poll(_ t: Double, text: String, gestures: Bool, mtu: Int,
                       leftReady: Bool, rightReady: Bool, micActive: Bool = false) -> Write? {
        guard failure == nil else { return nil }
        if setupLeft || setupRight {
            guard t >= setupAfter, setupLeft ? leftReady : rightReady else { return nil }
            let left = setupLeft
            if left { setupLeft = false } else { setupRight = false }
            settleUntil = t + 0.12
            nextBeat = t + 8
            return Write(left:left,data:Data([0x4d, 1]))
        }
        guard t >= settleUntil else { return nil }
        if let p = page, let sent = p.sentAt {
            // On a close event the right completion can be lost. Don't
            // block the microphone behind a full text timeout on reopen.
            let opening = p.surface == .primer || surface == .primer
            guard t - sent >= (opening && !p.left && retries == 0 ? 0.55 : 1.4) else { return nil }
            if !live && retries == 2 {
                // Retry initial setup until the connection owner's deadline.
                // Keep the sequence advancing so a late right reply from
                // the previous page cannot complete the new one.
                let next = sequence
                self = G1Session(readyAt:t + 2)
                sequence = next
                return nil
            }
            retry("G1 \(p.left ? "left" : "right") lens did not acknowledge text.")
            if failure != nil { return nil }
        }
        if page == nil {
            if sendRightBeat || t >= nextBeat {
                guard sendRightBeat ? rightReady : leftReady else { return nil }
                let data = Data([0x25, 6, 0, beat, 4, beat])
                let left = !sendRightBeat
                sendRightBeat = left
                if !left { beat &+= 1; nextBeat = t + 8 }
                return Write(left:left, data:data)
            }
            let target: Surface = gestures ? .pinned : .plain
            let renew = gestures && !micActive && t >= idleRefreshAt
            let unchanged = text == shown && surface == target
            let leftOnly = unchanged && !renew && t >= repeatLeftAt
            guard !unchanged || renew || leftOnly else { return nil }
            if leftOnly { repeatLeftAt = .infinity }
            // A direct 0x51 from idle draws nothing. Always clear with a
            // space first, then resolve the latest text when the pin is due.
            let needsPrimer = gestures && (surface == nil || surface == .plain)
            let next: Surface = needsPrimer ? .primer : target
            let body = needsPrimer ? " " : text
            let chunks = Self.packets(body,seq:sequence,status:next.status,mtu:mtu)
            guard !chunks.isEmpty else { failure = "G1 text exceeds the Bluetooth or page limit."; return nil }
            sequence &+= 1
            page = Page(text:body,surface:next,chunks:chunks,leftOnly:leftOnly)
        }
        guard let p = page, p.left ? leftReady : rightReady else { return nil }
        page?.sentAt = t
        return Write(left:p.left,data:p.chunk)
    }
}
