import Foundation

// Only the two protobuf wire types used by the G2 text page are emitted.
// Unknown fixed-width fields in replies are skipped.
typealias Bytes = [UInt8]

struct Proto {
    var ints: [Int:Int] = [:]
    var blobs: [Int:Bytes] = [:]
    func child(_ field: Int) -> Proto? { blobs[field].flatMap(Proto.init) }
    subscript(_ key: Int) -> Int { ints[key] ?? 0 }

    static func number(_ n: Int) -> Bytes {
        var value = UInt64(bitPattern: Int64(n)), out: Bytes = []
        while value >= 128 {
            out.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        return out + [UInt8(value)]
    }
    static func int(_ field: Int, _ n: Int) -> Bytes {
        n == 0 ? [] : number(field * 8) + number(n)
    }
    static func nested(_ field: Int, _ contents: Bytes) -> Bytes {
        number(field * 8 + 2) + number(contents.count) + contents
    }
    static func text(_ field: Int, _ string: String) -> Bytes { nested(field, Array(string.utf8)) }

    init?(_ data: Bytes) {
        var index = 0
        func read() -> Int? {
            var n: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard index < data.count else { return nil }
                let b = data[index]
                index += 1
                if shift == 63 && b > 1 { return nil }
                n |= UInt64(b & 127) << shift
                if b < 128 { return Int(truncatingIfNeeded: n) }
            }
            return nil
        }
        while index < data.count {
            guard let tag = read(), tag >= 8 else { return nil }
            let field = tag >> 3
            switch tag & 7 {
            case 0:
                guard let n = read() else { return nil }
                ints[field] = n
            case 2:
                guard let length = read(), length >= 0, length <= data.count - index else { return nil }
                blobs[field] = Bytes(data[index ..< index+length])
                index += length
            case 1: index += 8
            case 5: index += 4
            default: return nil
            }
            if index > data.count { return nil }
        }
    }
}

struct Packet {
    var sid: UInt8
    var flag: UInt8 = 0x20
    var payload: Bytes
    var body: Proto? { Proto(payload) }
    var magic: Int { body?[2] ?? 0 }

    static func checksum(_ bytes: Bytes) -> UInt16 {
        var value: UInt16 = 0xffff
        for b in bytes {
            value ^= UInt16(b) << 8
            for _ in 0..<8 { value = (value << 1) ^ (value & 0x8000 == 0 ? 0 : 0x1021) }
        }
        return value
    }

    func frames(_ seq: UInt8, mtu: Int) -> [Data] {
        let size = min(200, mtu - 10)
        guard size > 0, payload.count <= 255 * size else { return [] }
        let crc = Self.checksum(payload)
        let total = max(1, (payload.count + size - 1) / size)
        return (0..<total).map { i in
            var part = Bytes(payload[i*size ..< min(payload.count, (i+1)*size)])
            if i == total - 1 { part += [UInt8(truncatingIfNeeded: crc), UInt8(crc >> 8)] }
            return Data([0xaa,0x21,seq,UInt8(part.count),UInt8(total),UInt8(i+1),sid,flag] + part)
        }
    }

    static func handshake(epoch: Int, quarterHours: Int) -> [Packet] {
        func message(_ flag: UInt8, _ cmd: Int, _ id: Int, _ key: Int, _ body: Bytes) -> Packet {
            Packet(sid: 0x80, flag: flag, payload: Proto.int(1,cmd) + Proto.int(2,id) + Proto.nested(key,body))
        }
        let ping = Proto.int(1,1) + Proto.int(2,4)
        let clock = Proto.int(1,epoch) + Proto.int(2,quarterHours)
        return [message(0,4,12,3,ping), message(32,5,14,4,Proto.int(1,2)), message(32,128,15,128,clock),
                message(0,4,16,3,ping), message(0,4,17,3,ping), message(32,5,18,4,Proto.int(1,1)),
                message(32,128,19,128,clock)]
    }

    static var dashboard: Packet {
        // The captured dashboard launch has two explicitly-present zero fields.
        let launch = Proto.nested(4, Proto.nested(3, Proto.nested(2, Proto.nested(2, [8,0,16,0]))))
        return Packet(sid: 1, payload: Proto.int(1,2) + Proto.int(2,156) + launch)
    }

    static func hub(_ command: Int, _ magic: Int, _ field: Int, _ contents: Bytes) -> Self {
        Packet(sid: 0xe0, payload: Proto.int(1,command) + Proto.int(2,magic) + Proto.nested(field,contents))
    }

    static func page(_ magic: Int, _ f: LensFrame, name: String, create: Bool) -> Self {
        var list = Proto.int(1,f.regions.count)
        for (index,row) in f.regions.enumerated() {
            let y = f.y + index * f.height
            let key = f.compact ? name + String(index) : name
            var box = Proto.int(1,f.x) + Proto.int(2,y) + Proto.int(3,f.width) + Proto.int(4,f.height)
            box += Proto.int(9,index + 1) + Proto.text(10,key)
            if index == 0 { box += Proto.int(11,1) }
            box += Proto.text(12,row.text)
            // Explicit zero selects the dimmest shade. Omission resets to full.
            if f.compact { box += Proto.number(14 * 8) + Proto.number(row.brightness) }
            list += Proto.nested(3,box)
        }
        if create { list += Proto.int(5,10_000) }
        return hub(create ? 0 : 7, magic, create ? 3 : 7, list)
    }

    static func update(_ magic: Int, name: String, text: String) -> Self {
        // Omit offset and length for a whole-container replacement, even when shrinking.
        hub(5,magic,9,Proto.int(1,1) + Proto.text(2,name) + Proto.text(5,text))
    }

    var gesture: Int? {
        guard sid == 0xe0, (flag == 1 || flag == 6), let b = body, b[1] == 2,
              let event = b.child(13) else { return nil }
        return event.child(3)?[1] ?? event.child(2)?[3]
    }
}

struct Receiver {
    private struct Partial {
        var total: Int
        var next: Int
        var data: Bytes
    }
    private var pending: [Int:Partial] = [:]

    mutating func push(_ frame: Data) -> Packet? {
        let b = Bytes(frame)
        guard b.count >= 8, b[0] == 0xaa, b[1] == 0x12 || b[1] == 0x21,
              b.count == 8 + Int(b[3]), b[5] > 0, b[5] <= b[4] else { return nil }
        let key = (Int(b[6]) << 16) | (Int(b[7]) << 8) | Int(b[2])
        let total = Int(b[4]), index = Int(b[5])
        if pending.count >= 24 && pending[key] == nil { pending.removeAll() }
        if index == 1 { pending[key] = Partial(total: total, next: 1, data: []) }
        guard var item = pending.removeValue(forKey: key), item.total == total, item.next == index else { return nil }
        item.data += b.dropFirst(8)
        if index < total { item.next += 1; pending[key] = item; return nil }
        guard item.data.count >= 2 else { return nil }
        let high = UInt16(item.data.removeLast())
        let low = UInt16(item.data.removeLast())
        guard Packet.checksum(item.data) == (low | (high << 8)) else { return nil }
        return .init(sid:b[6], flag:b[7], payload:item.data)
    }
}

/// Names carry a common group and a distinct side. Never infer a pair from signal strength.
struct TempleID: Equatable {
    let group: String
    let side: String
    init?(_ name: String) {
        let parts = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased().split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count >= 4, ["EVEN G2","G2"].contains(parts[0]),
              !parts[1].isEmpty, ["L","R"].contains(parts[2]), !parts[3].isEmpty else { return nil }
        group = String(parts[1])
        side = String(parts[2])
    }
}
