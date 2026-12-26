import Foundation
import CoreBluetooth
import AVFoundation
import LC3

// Test-only stand-ins. The Swift declarations in this target shadow the
// framework's classes. No Bluetooth manager, radio or microphone is opened.
protocol CBCentralManagerDelegate: AnyObject {
    func centralManagerDidUpdateState(_ central: CBCentralManager)
}
protocol CBPeripheralDelegate: AnyObject {
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral)
}
@MainActor final class CBCentralManager {
    static var current: CBCentralManager!
    var state: CBManagerState = .poweredOn
    var isScanning = false
    var known: [CBPeripheral] = []
    var requests = [UUID]()
    init(delegate: Glasses, queue: DispatchQueue, options: [String:Any]) { Self.current = self }
    func scanForPeripherals(withServices: [CBUUID]?, options: [String:Any]) { isScanning = true }
    func stopScan() { isScanning = false }
    func connect(_ p: CBPeripheral, options: [String:Any]?) { requests.append(p.identifier) }
    func retrievePeripherals(withIdentifiers ids: [UUID]) -> [CBPeripheral] {
        known.filter { ids.contains($0.identifier) }
    }
    func cancelPeripheralConnection(_ p: CBPeripheral) { p.state = .disconnected }
}
final class CBCharacteristic {
    let uuid: CBUUID
    var value: Data?
    var isNotifying = false
    let properties: CBCharacteristicProperties = [.writeWithoutResponse]
    init(_ suffix: String) { uuid = CBUUID(string:"00002760-08C2-11E1-9073-0E8AC72E"+suffix) }
}
final class CBService {
    let characteristics: [CBCharacteristic]? = ["5401","5402","6402"].map(CBCharacteristic.init)
}
@MainActor final class CBPeripheral {
    let identifier = UUID()
    var name: String?
    weak var delegate: Glasses?
    var state: CBPeripheralState = .connected
    var canSendWriteWithoutResponse = true
    var services: [CBService]? = [CBService()]
    var stream: CBCharacteristic { services![0].characteristics![2] }
    var rx: CBCharacteristic { services![0].characteristics![1] }
    var writes = [Packet]()
    var commands: [Int] { writes.filter { $0.sid == 0xe0 }.map { $0.body![1] } }
    var controls: [Int] { writes.compactMap { $0.sid == 0xe0 ? $0.body?.child(18)?[1] : nil } }
    private var parser = Receiver()
    init(_ side: String) { name = "Even G2_19_" + side + "_fixture" }
    func discoverServices(_ ids: [CBUUID]?) {}
    func discoverCharacteristics(_ ids: [CBUUID], for service: CBService) {}
    func maximumWriteValueLength(for type: CBCharacteristicWriteType) -> Int { 184 }
    func writeValue(_ bytes: Data, for c: CBCharacteristic, type: CBCharacteristicWriteType) {
        guard let p = parser.push(bytes) else { return }
        writes.append(p)
        let cmd = p.body![1]
        if p.sid == 0xe0 && cmd == 15 { return }
        let reply = p.sid == 0xe0 && cmd != 12 ? cmd+1 : cmd
        let packet = Packet(sid:p.sid,flag:0,payload:Proto.int(1,reply)+Proto.int(2,p.magic))
        Task { @MainActor in
            self.rx.value = packet.frames(0,mtu:184)[0]
            self.delegate?.peripheral(self,didUpdateValueFor:self.rx,error:nil)
        }
    }
    func setNotifyValue(_ on: Bool, for c: CBCharacteristic) {
        c.isNotifying = on
        delegate?.peripheral(self,didUpdateNotificationStateFor:c,error:nil)
    }
    func silentAudio() { audio(Data(repeating:0,count:200)) }
    func audio(_ data: Data) {
        precondition(stream.isNotifying && state == .connected)
        stream.value = data
        delegate?.peripheral(self,didUpdateValueFor:stream,error:nil)
    }
}

@main struct MicLink {
    // Send a synthetic reading through the real LC3 decoder and the
    // recognizer after recovery. A level meter alone cannot prove timing.
    @MainActor static func readInto(_ arm: CBPeripheral) async throws {
        let input = try AVAudioFile(forReading:URL(fileURLWithPath:CommandLine.arguments[1]),
                                    commonFormat:.pcmFormatInt16,interleaved:false)
        precondition(input.processingFormat.sampleRate == 16_000)
        let buffer = AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:AVAudioFrameCount(input.length))!
        try input.read(into:buffer)
        let storage = UnsafeMutableRawPointer.allocate(byteCount:Int(lc3_encoder_size(10_000,16_000)),alignment:16)
        defer { storage.deallocate() }
        let encoder = lc3_setup_encoder(10_000,16_000,0,storage)!
        let samples = Array(UnsafeBufferPointer(start:buffer.int16ChannelData![0],count:Int(buffer.frameLength))) +
            [Int16](repeating:0,count:32_000)
        for offset in stride(from:0,through:samples.count-800,by:800) {
            var packet = Data()
            for pos in stride(from:offset,to:offset+800,by:160) {
                var encoded = [UInt8](repeating:0,count:40)
                let status = samples.withUnsafeBufferPointer {
                    lc3_encode(encoder,LC3_PCM_FORMAT_S16,$0.baseAddress!+pos,1,40,&encoded)
                }
                precondition(status == 0)
                packet.append(contentsOf:encoded)
            }
            arm.audio(packet)
            try await Task.sleep(for:.milliseconds(45))
        }
    }

    @MainActor static func main() async throws {
        let player = Player()
        player.load(URL(fileURLWithPath:"Resources/Night Sky.srt"))
        player.settings.speechMode = true
        player.voice.language = "en_US"
        player.voice.input = "glasses"
        player.jump(8)
        let g = player.glasses
        g.bothArms = true
        g.automatic = true
        g.scan()
        let manager = CBCentralManager.current!
        let left = CBPeripheral("L"), right = CBPeripheral("R")
        manager.known = [left,right]
        @MainActor func wait(_ seconds: Double = 4, _ ready: () -> Bool) async throws {
            let limit = ProcessInfo.processInfo.systemUptime+seconds
            while !ready() {
                if ProcessInfo.processInfo.systemUptime > limit {
                    fatalError("Timed out • \(g.detail), \(g.micStatus), \(player.voice.status), \(player.voice.failure ?? "") • \(g.diagnostics.suffix(14))")
                }
                try await Task.sleep(for:.milliseconds(40))
            }
        }
        @MainActor func discover(_ p: CBPeripheral) {
            p.state = .connected
            p.services = [CBService()]
            g.peripheral(p,didDiscoverServices:nil)
            g.peripheral(p,didDiscoverCharacteristicsFor:p.services![0],error:nil)
        }
        @MainActor func link() async throws {
            g.centralManagerDidUpdateState(manager)
            for p in manager.known { g.centralManager(manager,didDiscover:p,advertisementData:[:],rssi:-51) }
            if g.state == .scanning { g.connect("19") }
            g.centralManager(manager,didConnect:right)
            g.centralManager(manager,didConnect:left)
            discover(left)
            discover(right)
            try await wait { g.state == .live }
        }
        try await link()
        player.toggle()
        try await wait(12) { right.controls.last == 1 }
        precondition(g.leftSetupReplies == 7)
        precondition(left.writes.prefix(7).map(\.magic) == [12,14,15,16,17,18,19])
        left.silentAudio()
        precondition(player.voice.listening && player.playing)
        let controls = right.controls
        for _ in 0..<34 {
            try await Task.sleep(for:.milliseconds(50))
            left.silentAudio()
        }
        precondition(right.controls == controls)
        let before = player.view.frame
        try await wait { player.voice.status == "Recovering G2 mic…" }
        try await wait { right.controls.suffix(3) == [1,0,1] }
        precondition(right.commands.contains(7) && player.view.frame == before && !player.blank)
        left.silentAudio()
        precondition(player.voice.listening && player.pageIndex == 8)
        print("PASS  Silent packets, stream stall, mic cycle and same-frame recovery")

        left.state = .disconnected
        let count = manager.requests.count
        g.centralManager(manager,didDisconnectPeripheral:left,error:nil)
        try await wait { manager.requests.count > count }
        precondition(manager.requests.last == left.identifier && !manager.isScanning && g.connected)
        g.centralManager(manager,didConnect:left)
        discover(left)
        try await wait(6) { g.leftSetupReplies == 7 }
        precondition(left.writes.filter { $0.body?[1] != 14 }.count == 14)
        print("PASS  Independent left startup on first link and reconnect")
        try await Task.sleep(for:.seconds(14))
        precondition(player.playing && !player.voice.listening && g.connected && player.view.frame == before)
        try await wait { left.stream.isNotifying && right.controls.last == 1 }
        left.silentAudio()
        precondition(player.voice.listening && player.playing && player.pageIndex == 8)
        print("PASS  Remembered left arm, 14-second interruption and automatic listening at the same cue")
        try await readInto(left)
        try await wait { player.pageIndex >= 9 }
        let advanced = player.pageIndex
        print("PASS  Synthetic LC3 speech moved the script from cue 9 to cue \(advanced+1) after recovery")

        g.centralManager(manager,didDisconnectPeripheral:right,error:nil)
        precondition(player.playing && !player.voice.listening)
        try await wait { g.autoScan }
        try await link()
        try await wait { right.controls.last == 1 && left.stream.isNotifying && g.micStatus == "Waiting for audio" }
        left.silentAudio()
        precondition(player.voice.listening && player.pageIndex == advanced)
        g.centralManager(manager,didDisconnectPeripheral:right,error:nil)
        player.toggle()
        try await wait { g.autoScan }
        let sent = right.controls.count
        try await link()
        try await Task.sleep(for:.milliseconds(400))
        precondition(!player.playing && !player.voice.listening && right.controls.count == sent)
        player.toggle()
        try await wait { right.controls.count > sent }
        left.silentAudio()
        g.disconnect()
        precondition(!player.playing && !player.voice.listening && right.controls.last == 0)
        print("PASS  Full Bluetooth reconnect resumes speech, Pause and Disconnect prevent automatic mic restart")
    }
}
