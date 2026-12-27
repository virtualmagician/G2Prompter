import Foundation
import LC3

/// Driven by decoded packets, including silent audio. Never infer a dropout
/// from volume or from a pause in recognition.
struct MicRecovery {
    enum Action: Equatable { case enable, reset }
    static let gap = 1.25
    private(set) var side: String?
    private(set) var lastPacket: Double?
    private(set) var failures = 0
    private var next = 0.0
    private var resetPending = false

    mutating func received(_ side: String, at now: Double) {
        self.side = side
        lastPacket = now
        next = now + Self.gap
        resetPending = false
        failures = 0
    }

    mutating func expired(at now: Double, lost: String? = nil) -> Bool {
        guard let side, lost == side || now >= next else { return false }
        self.side = nil
        next = now
        return true
    }

    /// An enable sent while the mic arm was missing might never have
    /// reached it. Don't wait for the previous retry interval to expire.
    mutating func armReturned(at now: Double) {
        guard side == nil, resetPending else { return }
        resetPending = false
        next = now
    }

    /// Send an enable first. If no packets arrive, cycle the mic, allow
    /// notifications to settle and retry with capped delays. A busy channel
    /// never consumes a retry. Only valid audio can end recovery.
    mutating func poll(_ now: Double, ready: Bool) -> Action? {
        guard side == nil, ready, now >= next else { return nil }
        if resetPending {
            resetPending = false
            next = now + 0.35
            return .reset
        }
        next = now + [2.0, 3.0, 5.0, 8.0][min(failures,3)]
        failures = min(failures+1,4)
        resetPending = true
        return .enable
    }
}

/// Raw STREAM values carry 10 ms frames at 16 kHz, with optional metadata
/// after the five-frame payload. Retain codec state only for this mic session.
final class G2Audio {
    private let memory: UnsafeMutableRawPointer
    private var last: UInt8?
    private let handle: lc3_decoder_t

    init?() {
        let bytes = Int(lc3_decoder_size(10_000,16_000))
        guard bytes > 0 else { return nil }
        let storage = UnsafeMutableRawPointer.allocate(byteCount:bytes,alignment:16)
        guard let state = lc3_setup_decoder(10_000,16_000,0,storage) else {
            storage.deallocate()
            return nil
        }
        memory = storage
        handle = state
    }
    deinit { memory.deallocate() }

    func decode(_ data: Data) -> [Int16]? {
        let bytes = data.count == 204 || data.count == 205 ? 200 : data.count
        guard (40...480).contains(bytes), bytes % 40 == 0 else { return nil }
        var missing = 0
        if data.count == 205, let n = data.last {
            if let last {
                let delta = n &- last
                guard delta != 0 else { return nil }
                if delta <= 4 { missing = (Int(delta)-1)*5 }
            }
            last = n
        } else { last = nil }
        return decodeFrames(data, bytes:bytes, size:40, missing:missing)
    }

    // G1 UART packets start with F1 and a sequence byte. Each 20-byte
    // frame is 10 ms, twice as many samples per packet as G2 STREAM.
    func decodeG1(_ packet: Data) -> [Int16]? {
        guard packet.count == 202, packet.first == 0xf1 else { return nil }
        let n = packet[packet.startIndex + 1]
        var missing = 0
        if let last {
            let delta = n &- last
            guard delta != 0 else { return nil }
            if delta <= 3 { missing = (Int(delta)-1)*10 }
        }
        last = n
        return decodeFrames(packet.dropFirst(2), bytes:200, size:20, missing:missing)
    }

    private func decodeFrames(_ data: Data, bytes: Int, size: Int, missing: Int) -> [Int16]? {
        let frames = missing + bytes/size
        var pcm = [Int16](repeating:0,count:160*frames)
        let ok = data.withUnsafeBytes { input in
            pcm.withUnsafeMutableBufferPointer { output -> Bool in
                for i in 0..<frames {
                    let packet = i < missing ? nil : input.baseAddress?.advanced(by:(i-missing)*size)
                    let status = lc3_decode(handle, packet, Int32(size), LC3_PCM_FORMAT_S16, output.baseAddress!+i*160, 1)
                    if status < 0 { return false }
                }
                return true
            }
        }
        return ok ? pcm : nil
    }
}
