import Foundation
import LC3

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
        let frames = missing + bytes/40
        var pcm = [Int16](repeating:0,count:160*frames)
        let ok = data.withUnsafeBytes { input in
            pcm.withUnsafeMutableBufferPointer { output -> Bool in
                for i in 0..<frames {
                    let packet = i < missing ? nil : input.baseAddress?.advanced(by:(i-missing)*40)
                    let status = lc3_decode(handle, packet, 40, LC3_PCM_FORMAT_S16, output.baseAddress!+i*160, 1)
                    if status < 0 { return false }
                }
                return true
            }
        }
        return ok ? pcm : nil
    }
}
