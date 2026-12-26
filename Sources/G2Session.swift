import Foundation

/// Each Bluetooth link needs its own startup exchange. The mic arm
/// never owns the dashboard, text page or speech timing.
struct TempleSetup {
    private var pending: [Packet]
    private var sent: Int?
    private var deadline = 0.0
    private var earliest = 0.0
    private(set) var replies = 0
    var done: Bool { pending.isEmpty && sent == nil }

    init(date: Date = Date()) {
        pending = Packet.handshake(epoch:Int(date.timeIntervalSince1970),
                                   quarterHours:TimeZone.current.secondsFromGMT(for:date)/900)
    }

    mutating func poll(_ t: Double) -> Packet? {
        if sent != nil && t >= deadline { sent = nil }
        guard sent == nil, t >= earliest, !pending.isEmpty else { return nil }
        let p = pending.removeFirst()
        sent = p.magic
        deadline = t + 0.65
        earliest = t + 0.08
        return p
    }

    mutating func receive(_ p: Packet) {
        guard let sent, p.sid == 0x80, p.flag != 1, p.flag != 6, p.magic == sent else { return }
        replies += 1
        self.sent = nil
    }
}

/// One in-flight command. A seek replaces the desired frame, never queues stale speech.
struct G2Session {
    enum Op: String {
        case sync, dashboard, create, clearOldPage, update, rebuild, heartbeat, shutdown
        var timeout: Double {
            switch self {
            case .sync: 0.65
            case .clearOldPage, .shutdown: 0.85
            case .dashboard, .create: 3
            default: 2
            }
        }
        var response: Int? {
            switch self {
            case .create: 1
            case .update: 6
            case .rebuild: 8
            case .heartbeat: 12
            case .clearOldPage, .shutdown: 10
            case .dashboard, .sync: nil
            }
        }
        // The nested EvenHub result enum is global across commands. It is
        // independent from both the top-level response command and the magic.
        var successCode: Int {
            switch self {
            case .create, .sync, .dashboard: 0
            case .rebuild: 6
            case .update: 8
            case .shutdown, .clearOldPage: 10
            case .heartbeat: 12
            }
        }
    }
    struct InFlight {
        var op: Op
        var packet: Packet
        var time: Double
        var frame: LensFrame
        var refreshOnly: Bool
    }
    var desired: LensFrame
    private(set) var acknowledged: LensFrame?
    private(set) var inFlight: InFlight?
    private(set) var closed = false
    private(set) var failure: String?
    private(set) var closing = false
    private(set) var hidden = false
    private(set) var log: [String] = []
    private var initial: [Packet]
    private var stage = Op.sync
    private var magic = 32
    private var retried = false
    private var refreshRequested = false
    private var lastBeat = 0.0
    private var missedBeats = 0
    private var name = "promptA"
    private var lastTransmission = -Double.infinity
    var live: Bool { acknowledged != nil && !closed && !closing }

    init(frame: LensFrame, date: Date = Date()) {
        desired = frame
        initial = Packet.handshake(epoch: Int(date.timeIntervalSince1970),
                                   quarterHours: TimeZone.current.secondsFromGMT(for: date) / 900)
    }

    // This is a link-level keepalive on 80-00. The E0 page heartbeat alone
    // cannot keep the other arm alive. Share the message counter, not the sequence.
    mutating func linkSync() -> Packet {
        let payload = Proto.int(1,14) + Proto.int(2,magic) + Proto.nested(13,[])
        magic = magic == 255 ? 1 : magic + 1
        return Packet(sid:0x80,flag:0,payload:payload)
    }

    // Audio control shares the EvenHub counter. STREAM notifications are
    // independent of page acknowledgements and never enter the frame parser.
    mutating func audioControl(enabled: Bool) -> Packet {
        let packet = Packet.hub(15,magic,18,enabled ? [8,1] : [8,0])
        magic = magic == 255 ? 1 : magic + 1
        return packet
    }

    /// Reissue the latest text and shading, including an intentional blank.
    /// Keep the existing page visible while waiting for its replacement.
    mutating func refreshPage() {
        if live && !hidden { refreshRequested = true }
    }

    mutating func close() {
        closing = true
        if acknowledged == nil && inFlight?.op != .create { closed = true }
    }

    mutating func receive(_ reply: Packet, now: Double) {
        if let action = reply.gesture {
            switch action {
            case 4: hidden = false
            case 5: hidden = true
            case 6, 7:
                if !closing && inFlight?.op != .clearOldPage {
                    failure = "Page closed on G2. Connect again to resume."
                    closed = true
                }
            default: break
            }
            return
        }
        guard let sent = inFlight, reply.sid == sent.packet.sid, reply.flag != 1, reply.flag != 6,
              let body = reply.body, body[2] == sent.packet.magic else { return }
        if let expected = sent.op.response, body[1] != expected { return }
        let resultField: Int?
        switch sent.op {
        case .create: resultField = 4
        case .update: resultField = 10
        case .rebuild: resultField = 8
        case .clearOldPage, .shutdown: resultField = 12
        default: resultField = nil
        }
        let result = resultField.flatMap { body.child($0)?[1] } ?? 0
        complete(sent, result: result, now: now)
    }

    private mutating func complete(_ sent: InFlight, result: Int?, now: Double) {
        inFlight = nil
        // Some firmware omits the body on success. Proto3 omits zero scalars.
        let ok = result == 0 || result == sent.op.successCode
        let status = result.map { ok ? "OK (\($0))" : "code \($0)" } ?? "timeout"
        log.append("\(sent.op.rawValue) #\(sent.packet.magic)   \(status)   \(Int((now - sent.time)*1000)) ms")
        if log.count > 40 { log.removeFirst() }
        switch sent.op {
        case .sync: stage = initial.isEmpty ? .dashboard : .sync
        case .dashboard:
            if result == nil { failure = "No G2 session reply. Disconnect the phone app, then retry." }
            else { stage = .create }
        case .create:
            if ok {
                acknowledged = sent.frame
                lastBeat = now
                stage = .update
            } else if !retried {
                retried = true
                stage = .clearOldPage
            } else { failure = "G2 couldn’t open the text page (\(status))." }
        case .clearOldPage: stage = .dashboard
        case .heartbeat:
            missedBeats = result == nil ? missedBeats + 1 : 0
            if missedBeats >= 2 { failure = "G2 stopped answering heartbeats." }
        case .update, .rebuild:
            if ok { acknowledged = sent.frame; stage = .update }
            else if sent.refreshOnly {
                // A best-effort audio recovery redraw must not tear down
                // a healthy display. Rebuild on the next actual text change.
                name = name == "promptA" ? "promptB" : "promptA"
                stage = .update
            }
            else if sent.op == .update { stage = .rebuild }
            else { failure = "G2 didn’t accept the new text (\(status))." }
        case .shutdown: closed = true
        }
        if failure != nil { close() }
    }

    mutating func poll(_ now: Double) -> Packet? {
        if let sent = inFlight, now - sent.time >= sent.op.timeout {
            complete(sent, result: nil, now: now)
        }
        guard inFlight == nil, !closed, now - lastTransmission >= 0.025 else { return nil }
        let op: Op
        if closing {
            op = .shutdown
        } else if let shown = acknowledged {
            if now - lastBeat >= 4 { op = .heartbeat }
            // All rows advance together. A single text update addresses only one region.
            else if stage == .rebuild || refreshRequested { op = .rebuild }
            else if shown != desired { op = desired.canReplaceText(of:shown) ? .update : .rebuild }
            else { return nil }
        } else { op = stage }
        let refreshOnly = op == .rebuild && refreshRequested && stage != .rebuild && desired == acknowledged
        let p: Packet
        switch op {
        case .sync: p = initial.removeFirst()
        case .dashboard: p = .dashboard
        case .create, .rebuild:
            if op == .rebuild { refreshRequested = false; name = name == "promptA" ? "promptB" : "promptA" }
            p = .page(magic,desired,name:name,create:op == .create)
        case .update: p = .update(magic,name:name,text:desired.text)
        case .heartbeat:
            lastBeat = now
            p = .hub(12,magic,14,[])
        case .shutdown, .clearOldPage: p = .hub(9,magic,11,[])
        }
        if p.sid == 0xe0 { magic = magic == 255 ? 1 : magic + 1 }
        inFlight = .init(op:op, packet:p, time:now, frame:desired, refreshOnly:refreshOnly)
        lastTransmission = now
        return p
    }
}
